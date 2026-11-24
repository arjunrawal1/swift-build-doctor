import Foundation

/// Flags builds that compile `swift-syntax` from source for Swift macros when prebuilt macro support is available.
public struct MacroToolchainRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/macro-toolchain",
        title: "swift-syntax compiled from source for Swift macros",
        category: .build,
        defaultSeverity: .warn,
        tags: ["spm", "macros", "cold-build", "ci"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .medium,
        scored: true,
        fixKinds: ["use-prebuilt-swift-syntax"],
        recommendation: "Switch macro dependencies to prebuilt swift-syntax binaries (SwiftPM `--enable-experimental-prebuilts` on Swift 6.1+ or swift-syntax-xcframeworks).",
        explanation: "Compiling swift-syntax from source to build Swift macro plugins adds tens of thousands of lines of host-side Swift compilation to every clean build and CI run, even though macro plugins only execute at compile time."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        let syntaxModules = context.summary.modules.filter { entry in
            entry.id.package?.lowercased() == "swift-syntax"
                || entry.id.name.hasPrefix("SwiftSyntax")
                || entry.id.name == "SwiftCompilerPlugin"
        }
        let syntaxLines = syntaxModules.reduce(0) { $0 + $1.statistics.swiftLines }
        guard !syntaxModules.isEmpty, syntaxLines > 0 else {
            return RuleOutput(findings: [])
        }

        let syntaxIDs = Set(syntaxModules.map(\.id))
        let totalLines = max(context.summary.totals.swiftLines, 1)
        let share = Double(syntaxLines) / Double(totalLines)

        // Identify macro packages / targets directly depending on swift-syntax.
        var pullingPackages = Set<String>()
        for id in context.summary.scope.modules where !syntaxIDs.contains(id) {
            guard let module = context.model.modules[id] else { continue }
            if module.dependencies.contains(where: { syntaxIDs.contains($0.module) }) {
                pullingPackages.insert(module.id.package ?? module.id.name)
            }
        }
        let sortedPullers = pullingPackages.sorted()

        let syntaxPkg = context.summary.packages.first { $0.identity.lowercased() == "swift-syntax" }
        let (coldCost, coldTaskSeconds) = BuildCostCalibration.coldCost(
            share: share,
            context: context,
            staticBasis: "swift-line-share",
            note: "Host-side macro toolchain compilation"
        )

        let evidence: JSONValue = .object([
            ("swiftSyntaxVersion", .optional(syntaxPkg?.version)),
            ("swiftSyntaxModules", .integer(syntaxModules.count)),
            ("swiftSyntaxLines", .integer(syntaxLines)),
            ("share", .fraction(share)),
            ("pullingPackages", .strings(sortedPullers)),
        ])

        let pullerText = sortedPullers.isEmpty
            ? "macro targets in this scheme"
            : sortedPullers.prefix(5).joined(separator: ", ") + (sortedPullers.count > 5 ? ", …" : "")

        let finding = Finding(
            id: "\(metadata.id)::swift-syntax",
            rule: metadata.id,
            severity: .warn,
            category: .build,
            tags: metadata.tags,
            scopeKind: .wholeScheme,
            fileContext: .project,
            target: "swift-syntax",
            title: "swift-syntax compiles from source (\(String(format: "%.1f%%", share * 100.0)) of Swift lines)",
            message: "Compiling swift-syntax from source adds \(syntaxLines) Swift lines across \(syntaxModules.count) modules (\(String(format: "%.1f%%", share * 100.0)) of compiled Swift), pulled in by \(pullerText).",
            help: "Use Swift 6.1+ prebuilt swift-syntax support or consume a prebuilt swift-syntax XCFramework distribution so clean builds do not compile the macro toolchain from source.",
            confidence: .medium,
            evidence: evidence,
            cost: FindingCost(
                cold: coldCost,
                incremental: IncrementalCost(note: "Built once per clean build or toolchain change")
            ),
            scoringInput: FindingScoringInput(
                coldWorkShare: share,
                coldSeconds: coldTaskSeconds,
                position: .parallel,
                confidenceFactor: Confidence.medium.scoreFactor
            ),
            fix: FindingFix(
                kind: "use-prebuilt-swift-syntax",
                summary: "Enable prebuilt swift-syntax for macro plugins.",
                steps: [
                    "On Swift 6.1+ / Xcode 16.3+, enable prebuilt swift-syntax downloads in SwiftPM / CI.",
                    "If targeting older toolchains, switch macro dependencies to a prebuilt swift-syntax XCFramework mirror or reduce macro-heavy packages.",
                ]
            ),
            docs: metadata.docs
        )

        return RuleOutput(findings: [finding])
    }
}
