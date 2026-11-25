import Foundation
import SwiftParser
import SwiftSyntax

/// Flags Swift functions and expressions whose type-checking exceeded the configured threshold
/// (default 300 ms) in a build log captured with `-warn-long-function-bodies` or
/// `-warn-long-expression-type-checking`.
public struct SlowTypeCheckRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/slow-type-check",
        title: "Slow Swift type-checking functions or expressions",
        category: .build,
        defaultSeverity: .error,
        tags: ["type-check", "swift", "incremental", "cold-build"],
        needs: [.log],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["split-expression", "add-explicit-type"],
        recommendation: "Break complex expressions into typed local variables, annotate closure parameter/return types, or split deeply nested SwiftUI view builders into subviews.",
        explanation: "Exponential type-inference hotspots cause individual Swift files to stall incremental builds and dominate the critical path of clean builds. Splitting one slow expression typically eliminates its entire type-checking cost."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        guard let log = context.buildLog else {
            return .skipped("requires an xcodebuild text log (--build-log) or swift-doctor measure")
        }

        guard log.sawTypeCheckFlags || !log.typeCheckWarnings.isEmpty else {
            return .skipped("build log does not include -warn-long-function-bodies or -warn-long-expression-type-checking output")
        }

        let thresholdMs = Double(context.config.thresholds.slowTypeCheckMs)
        let slowWarnings = log.typeCheckWarnings.filter { $0.durationMs >= thresholdMs }
        guard !slowWarnings.isEmpty else {
            return RuleOutput(findings: [])
        }

        let grouped = Self.deduplicateAndCollapse(warnings: slowWarnings, root: context.model.root)
        let sortedFiles = grouped.map { (file: $0.key, warnings: $0.value.sorted { lhs, rhs in
            if lhs.durationMs != rhs.durationMs { return lhs.durationMs > rhs.durationMs }
            if lhs.line != rhs.line { return lhs.line < rhs.line }
            return lhs.column < rhs.column
        }) }
        .sorted { lhs, rhs in
            let lSum = lhs.warnings.reduce(0.0) { $0 + $1.durationMs }
            let rSum = rhs.warnings.reduce(0.0) { $0 + $1.durationMs }
            if lSum != rSum { return lSum > rSum }
            return lhs.file < rhs.file
        }

        let totalTaskSeconds = max(log.totalTaskSeconds ?? log.swiftCompileTaskSeconds ?? 0.0, 0.0)
        let parallelism = max(context.calibration.parallelism ?? 1.0, 1.0)
        let findings: [Finding] = sortedFiles.prefix(10).map { entry in
            let totalMs = entry.warnings.reduce(0.0) { $0 + $1.durationMs }
            let totalSeconds = totalMs / 1000.0
            let worst = entry.warnings[0]
            let share: Double? = totalTaskSeconds > 0 ? min(totalSeconds / totalTaskSeconds, 1.0) : nil
            let wallRange = WallClockRange(low: totalSeconds / parallelism, high: totalSeconds)

            let hottestJSON: [JSONValue] = entry.warnings.prefix(5).map { w in
                .object([
                    ("line", .integer(w.line)),
                    ("column", .integer(w.column)),
                    ("durationMs", .decimal(w.durationMs, places: 1)),
                    ("kind", .string(w.kind.rawValue)),
                    ("subject", .string(w.subject)),
                ])
            }

            let evidence: JSONValue = .object([
                ("file", .string(entry.file)),
                ("thresholdMs", .integer(context.config.thresholds.slowTypeCheckMs)),
                ("warningCount", .integer(entry.warnings.count)),
                ("totalMs", .decimal(totalMs, places: 1)),
                ("maxMs", .decimal(worst.durationMs, places: 1)),
                ("hottest", .array(hottestJSON)),
            ])

            let locations = entry.warnings.prefix(5).map { w in
                "\(entry.file):\(w.line):\(w.column) (\(Int(w.durationMs.rounded()))ms — \(w.subject))"
            }

            let fileName = URL(fileURLWithPath: entry.file).lastPathComponent
            let countLabel = entry.warnings.count == 1
                ? "1 expression/body"
                : "\(entry.warnings.count) expressions/bodies"

            return Finding(
                id: "\(metadata.id)::\(FindingID.slug(entry.file))",
                rule: metadata.id,
                severity: .error,
                category: .build,
                tags: metadata.tags,
                scopeKind: .wholeScheme,
                fileContext: .production,
                filePath: entry.file,
                line: worst.line,
                column: worst.column,
                endLine: worst.line,
                title: "\(fileName) spends \(String(format: "%.2f", totalSeconds)) s type-checking (\(countLabel) ≥ \(context.config.thresholds.slowTypeCheckMs) ms)",
                message: "\(entry.file) triggered \(entry.warnings.count) type-check \(entry.warnings.count == 1 ? "warning" : "warnings") totaling \(Int(totalMs.rounded())) ms (worst: \(worst.subject) at line \(worst.line) took \(Int(worst.durationMs.rounded())) ms).",
                help: "Split the hottest expressions into explicit typed sub-expressions or helper properties so Swift's constraint solver finishes in milliseconds.",
                confidence: .high,
                evidence: evidence,
                cost: FindingCost(
                    cold: ColdCost(
                        workShare: share,
                        taskSeconds: totalSeconds,
                        wallSeconds: wallRange,
                        basis: "measured by Swift compiler type-check warnings",
                        note: "Peak single hotspot: \(Int(worst.durationMs.rounded())) ms"
                    ),
                    incremental: IncrementalCost(
                        taskSeconds: totalSeconds,
                        note: "Repeats on every incremental edit touching \(fileName)"
                    )
                ),
                scoringInput: FindingScoringInput(
                    coldWorkShare: share ?? 0.0,
                    coldSeconds: totalSeconds,
                    incrementalSeconds: totalSeconds,
                    position: .parallel,
                    confidenceFactor: Confidence.high.scoreFactor
                ),
                fix: FindingFix(
                    kind: "split-expression",
                    summary: "Split slow type-checked expressions in \(fileName) and add explicit types.",
                    steps: [
                        "Inspect \(entry.file):\(worst.line):\(worst.column) (\(worst.subject), \(Int(worst.durationMs.rounded())) ms).",
                        "Extract chained operators, dictionary/array literals, or nested SwiftUI builders into typed intermediate constants or helper views.",
                        "Add explicit parameter and return types to multi-statement closures.",
                        "Re-run with `-Xfrontend -warn-long-expression-type-checking=\(context.config.thresholds.slowTypeCheckMs)` to confirm warnings disappear.",
                    ]
                ),
                docs: metadata.docs,
                locations: locations,
                totalLocationCount: entry.warnings.count
            )
        }

        return RuleOutput(findings: findings)
    }

    private struct DedupeKey: Hashable {
        let canonicalFile: String
        let line: Int
        let column: Int
        let kind: TypeCheckWarning.Kind
    }

    /// Canonicalizes warning paths, deduplicates across architectures/targets by
    /// `(canonicalPath, line, column, kind)` keeping the max duration, and drops nested
    /// expression warnings already included inside an enclosing function-body warning.
    public static func deduplicateAndCollapse(
        warnings: [TypeCheckWarning],
        root: String
    ) -> [String: [TypeCheckWarning]] {
        // 1. Canonicalize path and deduplicate by (canonicalRelPath, line, column, kind), keeping max duration.
        var bestByKey = [DedupeKey: (rawPath: String, warning: TypeCheckWarning)]()
        for warning in warnings {
            let rel = Paths.relativePath(warning.filePath, to: root)
            let key = DedupeKey(
                canonicalFile: rel,
                line: warning.line,
                column: warning.column,
                kind: warning.kind
            )
            if let existing = bestByKey[key] {
                if warning.durationMs > existing.warning.durationMs
                    || (warning.durationMs == existing.warning.durationMs && warning.subject < existing.warning.subject)
                {
                    bestByKey[key] = (warning.filePath, warning)
                }
            } else {
                bestByKey[key] = (warning.filePath, warning)
            }
        }

        // Group deduplicated warnings by canonical relative path.
        var byFile = [String: (rawPath: String, warnings: [TypeCheckWarning])]()
        for (key, value) in bestByKey {
            var entry = byFile[key.canonicalFile] ?? (value.rawPath, [])
            entry.warnings.append(value.warning)
            byFile[key.canonicalFile] = entry
        }

        // 2. Remove nested `.expression` warnings already accounted for by an enclosing `.functionBody` warning.
        var collapsed = [String: [TypeCheckWarning]]()
        for (relPath, entry) in byFile {
            let fnWarnings = entry.warnings.filter { $0.kind == .functionBody }
            let exprWarnings = entry.warnings.filter { $0.kind == .expression }

            guard !fnWarnings.isEmpty, !exprWarnings.isEmpty else {
                collapsed[relPath] = entry.warnings
                continue
            }

            let resolvedFile = resolveExistingFile(relPath: relPath, rawPath: entry.rawPath, root: root)
            let keptExpressions: [TypeCheckWarning]
            if let filePath = resolvedFile, let declRanges = parseBodyLineRanges(fileAt: filePath) {
                // Exact AST scope containment: map each function-body warning to its tightest enclosing body range.
                let fnSpans: [ClosedRange<Int>] = fnWarnings.map { fn in
                    let containing = declRanges.filter { $0.contains(fn.line) }
                    if let tightest = containing.min(by: { ($0.upperBound - $0.lowerBound) < ($1.upperBound - $1.lowerBound) }) {
                        return tightest
                    }
                    return fn.line...fn.line
                }
                keptExpressions = exprWarnings.filter { expr in
                    !fnSpans.contains { $0.contains(expr.line) }
                }
            } else {
                // Fallback when source file is unavailable on disk: suppress expression warnings on the
                // same line or immediately inside a reported slow function body (<= 30 lines below and <= fn duration).
                keptExpressions = exprWarnings.filter { expr in
                    !fnWarnings.contains { fn in
                        expr.line >= fn.line && expr.line <= fn.line + 30 && expr.durationMs <= fn.durationMs
                    }
                }
            }

            collapsed[relPath] = fnWarnings + keptExpressions
        }

        return collapsed
    }

    private static func resolveExistingFile(relPath: String, rawPath: String, root: String) -> String? {
        let joined = Paths.join(root, relPath)
        if Paths.isFile(joined) { return joined }
        if Paths.isFile(rawPath) { return rawPath }
        return nil
    }

    /// Parses a Swift source file to return exact `(startLine...endLine)` spans of all
    /// function, initializer, subscript, accessor, and computed-property bodies.
    private static func parseBodyLineRanges(fileAt path: String) -> [ClosedRange<Int>]? {
        guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let tree = Parser.parse(source: source)
        let converter = SourceLocationConverter(fileName: path, tree: tree)

        final class BodyRangeCollector: SyntaxVisitor {
            let converter: SourceLocationConverter
            var ranges = [ClosedRange<Int>]()

            init(converter: SourceLocationConverter) {
                self.converter = converter
                super.init(viewMode: .sourceAccurate)
            }

            override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
                if node.body != nil { record(node) }
                return .visitChildren
            }

            override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
                if node.body != nil { record(node) }
                return .visitChildren
            }

            override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
                if node.accessorBlock != nil { record(node) }
                return .visitChildren
            }

            override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
                if node.bindings.contains(where: { $0.accessorBlock != nil }) {
                    record(node)
                }
                return .visitChildren
            }

            private func record(_ node: some SyntaxProtocol) {
                let start = converter.location(for: node.positionAfterSkippingLeadingTrivia).line
                let end = converter.location(for: node.endPositionBeforeTrailingTrivia).line
                ranges.append(start...max(start, end))
            }
        }

        let collector = BodyRangeCollector(converter: converter)
        collector.walk(tree)
        return collector.ranges
    }
}
