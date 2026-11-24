import Foundation

/// Flags hand-written first-party modules that represent an outsized share of first-party Swift code.
public struct OversizedModuleRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/oversized-module",
        title: "Oversized first-party Swift module",
        category: .build,
        defaultSeverity: .warn,
        tags: ["architecture", "incremental", "modularization"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: false,
        fixKinds: ["split-module"],
        recommendation: "Split oversized first-party modules along feature or interface/implementation boundaries so edits recompile fewer files and modules compile in parallel.",
        explanation: "A single hand-written module containing a large share of your codebase acts as a compilation bottleneck: every internal change re-emits its module interface and limits Swift compiler parallelism across targets."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        let thresholdShare = context.config.thresholds.oversizedModuleShare
        let minLines = context.config.thresholds.oversizedModuleMinLines

        let firstPartyModules = context.summary.scope.modules
            .compactMap { context.model.modules[$0] }
            .filter { $0.origin.isFirstParty && $0.kind != .tests }
            .sorted { $0.id < $1.id }

        guard !firstPartyModules.isEmpty else {
            return RuleOutput(findings: [])
        }

        // Compute hand-written vs total Swift lines for each first-party module.
        struct ModuleStats {
            let module: Module
            let totalLines: Int
            let handWrittenLines: Int
            let swiftFiles: Int
        }

        var stats = [ModuleStats]()
        var totalHandWritten = 0

        for module in firstPartyModules {
            var total = 0
            var handWritten = 0
            var swiftFiles = 0
            for source in module.sources where source.language == .swift {
                let lineCount = context.summary.swiftLinesByFile[source.path] ?? 0
                total += lineCount
                swiftFiles += 1
                if !GeneratedFileDetector.isGenerated(path: source.path) {
                    handWritten += lineCount
                }
            }
            // Exclude mostly-generated modules (< 20% hand-written) — covered by build/generated-code.
            if total > 0 && Double(handWritten) < 0.2 * Double(total) {
                continue
            }
            totalHandWritten += handWritten
            stats.append(ModuleStats(module: module, totalLines: total, handWrittenLines: handWritten, swiftFiles: swiftFiles))
        }

        guard totalHandWritten > 0 else {
            return RuleOutput(findings: [])
        }

        let chains = FirstPartyGraphHelper.criticalChains(model: context.model, summary: context.summary)
        let heaviestSet = Set(chains.heaviest?.modules ?? [])
        let allModuleNames = Set(context.model.modules.keys.map(\.name))
        let schemeTotalLines = max(context.summary.totals.swiftLines, 1)

        var findings = [Finding]()
        for entry in stats {
            let firstPartyShare = Double(entry.handWrittenLines) / Double(totalHandWritten)
            guard entry.handWrittenLines >= minLines, firstPartyShare >= thresholdShare else { continue }

            let schemeShare = Double(entry.handWrittenLines) / Double(schemeTotalLines)
            let directDeps = entry.module.dependencies.filter {
                context.summary.scope.modules.contains($0.module)
                    && context.summary.scope.applies($0.platforms, to: entry.module.id)
            }.count
            let onHeaviest = heaviestSet.contains(entry.module.id)
            let alreadySplit = FirstPartyGraphHelper.hasCompanionImpl(moduleName: entry.module.id.name, in: allModuleNames)

            let chainNote = onHeaviest ? " Sits on the heaviest first-party dependency chain." : ""
            let fixSummary = alreadySplit
                ? "Extract cohesive feature or domain sub-modules from \(entry.module.id.name)."
                : "Extract cohesive sub-modules or interface/implementation layers from \(entry.module.id.name)."
            let evidence: JSONValue = .object([
                ("module", .string(entry.module.id.description)),
                ("handWrittenLines", .integer(entry.handWrittenLines)),
                ("totalLines", .integer(entry.totalLines)),
                ("swiftFiles", .integer(entry.swiftFiles)),
                ("firstPartyShare", .fraction(firstPartyShare)),
                ("schemeShare", .fraction(schemeShare)),
                ("directDependencies", .integer(directDeps)),
                ("onHeaviestChain", .bool(onHeaviest)),
            ])

            findings.append(Finding(
                id: "\(metadata.id)::\(FindingID.slug(entry.module.id.description))",
                rule: metadata.id,
                severity: .warn,
                category: .build,
                tags: metadata.tags,
                scopeKind: .wholeScheme,
                fileContext: .project,
                target: entry.module.id.name,
                title: "\(entry.module.id.name) holds \(String(format: "%.1f%%", firstPartyShare * 100.0)) of first-party Swift (\(entry.handWrittenLines) lines)",
                message: "Module \(entry.module.id.description) has \(entry.handWrittenLines) hand-written Swift lines across \(entry.swiftFiles) files (\(String(format: "%.1f%%", firstPartyShare * 100.0)) of first-party Swift) and \(directDeps) direct dependencies.\(chainNote)",
                help: "Carve cohesive feature or core sub-modules out of \(entry.module.id.name) so Swift can compile them in parallel and shrink incremental rebuild scope.",
                confidence: .high,
                evidence: evidence,
                cost: FindingCost(
                    cold: ColdCost(workShare: schemeShare, basis: "hand-written-swift-lines", note: "Structural hotspot"),
                    incremental: IncrementalCost(note: "Large compilation unit limits target-level parallelism")
                ),
                notScoredReason: "structural hotspot; splitting a module is an architectural trade-off",
                fix: FindingFix(
                    kind: "split-module",
                    summary: fixSummary,
                    steps: [
                        "Group tightly related features or shared utilities inside \(entry.module.id.name) into standalone local package targets.",
                        "Expose narrow public APIs so downstream targets only rebuild when interfaces change.",
                    ]
                ),
                docs: metadata.docs
            ))
        }

        findings.sort { lhs, rhs in
            let lShare = lhs.cost?.cold?.workShare ?? 0
            let rShare = rhs.cost?.cold?.workShare ?? 0
            if lShare != rShare { return lShare > rShare }
            return lhs.id < rhs.id
        }

        return RuleOutput(findings: findings)
    }
}
