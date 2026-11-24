import Foundation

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

        // Group warnings by repository-relative file path.
        var byFile = [String: [TypeCheckWarning]]()
        for warning in slowWarnings {
            let rel = relativePath(warning.filePath, root: context.model.root)
            byFile[rel, default: []].append(warning)
        }

        let sortedFiles = byFile.map { (file: $0.key, warnings: $0.value.sorted { lhs, rhs in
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

    private func relativePath(_ path: String, root: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return path
    }
}
