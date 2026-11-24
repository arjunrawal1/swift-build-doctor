import Foundation

/// Reports deep or heavy first-party serial dependency chains that constrain parallel compilation.
public struct DependencyChainRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/dependency-chain",
        title: "Deep or heavy first-party dependency chain",
        category: .build,
        defaultSeverity: .warn,
        tags: ["architecture", "cold-build", "modularization"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: false,
        fixKinds: ["flatten-dependency-chain"],
        recommendation: "Break unnecessary transitive links along the critical first-party chain using interface modules so Swift targets compile in parallel.",
        explanation: "Each module in a dependency chain must emit its swiftmodule interface before downstream modules can begin compiling. Deep or line-heavy serial chains cap multi-core utilization during clean builds."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        let chains = FirstPartyGraphHelper.criticalChains(model: context.model, summary: context.summary)
        guard let deepest = chains.deepest, let heaviest = chains.heaviest else {
            return RuleOutput(findings: [])
        }

        let firstPartyLines = max(
            context.summary.modules
                .filter { $0.origin.isFirstParty }
                .reduce(0) { $0 + $1.statistics.swiftLines },
            1
        )
        let heaviestShare = Double(heaviest.totalSwiftLines) / Double(firstPartyLines)

        // Fire when there is a meaningful serial chain (depth >= 4, or >= 3 modules holding >= 25% of first-party Swift).
        guard deepest.depth >= 4 || (heaviest.depth >= 3 && heaviestShare >= 0.25) else {
            return RuleOutput(findings: [])
        }

        let deepestNames = deepest.modules.map(\.name)
        let heaviestNames = heaviest.modules.map(\.name)
        let sameChain = deepest.modules == heaviest.modules

        let evidence: JSONValue = .object([
            ("deepestChain", .strings(deepestNames)),
            ("deepestDepth", .integer(deepest.depth)),
            ("deepestSwiftLines", .integer(deepest.totalSwiftLines)),
            ("heaviestChain", .strings(heaviestNames)),
            ("heaviestDepth", .integer(heaviest.depth)),
            ("heaviestSwiftLines", .integer(heaviest.totalSwiftLines)),
            ("heaviestFirstPartyShare", .fraction(heaviestShare)),
        ])

        let message: String
        if sameChain {
            message = "The critical first-party chain spans \(deepest.depth) modules (\(deepestNames.joined(separator: " -> "))) totaling \(deepest.totalSwiftLines) Swift lines (\(String(format: "%.1f%%", heaviestShare * 100.0)) of first-party code)."
        } else {
            message = "Deepest first-party chain has \(deepest.depth) modules (\(deepestNames.joined(separator: " -> "))); heaviest chain spans \(heaviest.depth) modules (\(heaviestNames.joined(separator: " -> "))) totaling \(heaviest.totalSwiftLines) Swift lines (\(String(format: "%.1f%%", heaviestShare * 100.0)) of first-party code)."
        }

        let finding = Finding(
            id: "\(metadata.id)::\(FindingID.slug(heaviestNames.first ?? "root"))",
            rule: metadata.id,
            severity: .warn,
            category: .build,
            tags: metadata.tags,
            scopeKind: .wholeScheme,
            fileContext: .project,
            target: heaviestNames.first,
            title: "First-party critical chain has depth \(deepest.depth) (\(String(format: "%.1f%%", heaviestShare * 100.0)) of first-party Swift)",
            message: message,
            help: "Flatten the critical chain by extracting narrow interface modules or removing transitive dependencies between feature modules.",
            confidence: .high,
            evidence: evidence,
            cost: FindingCost(
                cold: ColdCost(workShare: heaviestShare, basis: "serial-chain-swift-lines", note: "Informational critical-path map")
            ),
            notScoredReason: "informational structural map of critical first-party dependency paths",
            fix: FindingFix(
                kind: "flatten-dependency-chain",
                summary: "Flatten the \(deepest.depth)-module serial dependency chain to increase build parallelism.",
                steps: [
                    "Inspect middle modules in \(heaviestNames.joined(separator: " -> ")) for unnecessary transitive imports.",
                    "Introduce lightweight Interface modules so sibling features depend only on thin protocols instead of concrete implementations.",
                ]
            ),
            docs: metadata.docs
        )

        return RuleOutput(findings: [finding])
    }
}
