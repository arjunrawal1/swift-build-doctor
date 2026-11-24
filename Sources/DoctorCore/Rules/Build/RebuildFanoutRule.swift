import Foundation

/// Ranks first-party modules by 6-month git churn multiplied by transitive downstream Swift lines.
public struct RebuildFanoutRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/rebuild-fanout",
        title: "High incremental rebuild fanout module",
        category: .build,
        defaultSeverity: .warn,
        tags: ["incremental", "git", "modularization"],
        needs: [.projectModel, .git],
        scopeSupport: .wholeScheme,
        confidence: .medium,
        scored: false,
        fixKinds: ["extract-interface-module"],
        recommendation: "Split stable protocols/models into a small Interface module so frequent implementation edits do not trigger downstream target rebuilds.",
        explanation: "Frequently modified modules that sit underneath many lines of downstream first-party code repeatedly invalidate Xcode's module graph and force large incremental rebuilds across the team."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        guard let history = context.gitHistory else {
            return .skipped("git history unavailable (not a git repository or git binary not found)")
        }

        let (nodes, _, incoming) = FirstPartyGraphHelper.firstPartyDAG(model: context.model, summary: context.summary)
        guard !nodes.isEmpty else {
            return RuleOutput(findings: [])
        }

        // Map relative file paths to owning first-party modules.
        let rootPrefix = context.model.root.hasSuffix("/") ? context.model.root : context.model.root + "/"
        var modulesByRelPath = [String: Set<ModuleID>]()
        for id in nodes {
            guard let module = context.model.modules[id] else { continue }
            for source in module.sources {
                let rel = source.path.hasPrefix(rootPrefix) ? String(source.path.dropFirst(rootPrefix.count)) : source.path
                modulesByRelPath[rel, default: []].insert(id)
            }
        }

        // Count commits touching each module.
        var commitsByModule = [ModuleID: Int]()
        for commitFiles in history.commits {
            var touched = Set<ModuleID>()
            for file in commitFiles {
                if let owners = modulesByRelPath[file] {
                    touched.formUnion(owners)
                }
            }
            for id in touched {
                commitsByModule[id, default: 0] += 1
            }
        }

        // Compute transitive downstream modules and Swift lines for each first-party module.
        let linesByModule = context.summary.swiftLinesByModule
        let totalFirstPartyLines = max(nodes.reduce(0) { $0 + (linesByModule[$1] ?? 0) }, 1)

        struct FanoutCandidate {
            let id: ModuleID
            let commits: Int
            let downstreamModules: Int
            let downstreamLines: Int
            let fanoutScore: Int
        }

        var candidates = [FanoutCandidate]()
        for id in nodes {
            let commits = commitsByModule[id] ?? 0
            guard commits >= 2 else { continue }

            // BFS over incoming edges (dependents).
            var visited = Set<ModuleID>()
            var queue = incoming[id] ?? []
            var cursor = 0
            while cursor < queue.count {
                let current = queue[cursor]
                cursor += 1
                guard current != id, visited.insert(current).inserted else { continue }
                for next in incoming[current] ?? [] where !visited.contains(next) {
                    queue.append(next)
                }
            }

            let downstreamLines = visited.reduce(0) { $0 + (linesByModule[$1] ?? 0) }
            guard downstreamLines > 0 else { continue }
            candidates.append(FanoutCandidate(
                id: id,
                commits: commits,
                downstreamModules: visited.count,
                downstreamLines: downstreamLines,
                fanoutScore: commits * downstreamLines
            ))
        }

        candidates.sort { lhs, rhs in
            if lhs.fanoutScore != rhs.fanoutScore { return lhs.fanoutScore > rhs.fanoutScore }
            return lhs.id < rhs.id
        }

        let allModuleNames = Set(context.model.modules.keys.map(\.name))
        let top = Array(candidates.prefix(8))
        let findings: [Finding] = top.map { candidate in
            let downstreamShare = Double(candidate.downstreamLines) / Double(totalFirstPartyLines)
            let alreadySplit = FirstPartyGraphHelper.hasCompanionImpl(moduleName: candidate.id.name, in: allModuleNames)
            let helpText: String
            let fix: FindingFix
            if alreadySplit {
                helpText = "\(candidate.id.name) already has a companion implementation target; narrow its public API or split unrelated domain types into smaller modules to curb downstream rebuilds."
                fix = FindingFix(
                    kind: "narrow-interface-module",
                    summary: "Keep \(candidate.id.name)'s public surface narrow and split unrelated domain types into smaller interface modules.",
                    steps: [
                        "Audit recent commits touching \(candidate.id.name) to separate frequently changing types from stable contracts.",
                        "Split unrelated domains currently bundled in \(candidate.id.name) into focused interface modules so edits only invalidate affected consumers.",
                        "Keep implementation details and helper logic inside the companion Impl target.",
                    ]
                )
            } else {
                helpText = "Extract a thin, stable \(candidate.id.name)Interface module (protocols and data types) so downstream modules do not rebuild when implementation details change."
                fix = FindingFix(
                    kind: "extract-interface-module",
                    summary: "Split \(candidate.id.name) into a stable Interface module and an Implementation module.",
                    steps: [
                        "Move public protocols and value types from \(candidate.id.name) into \(candidate.id.name)Interface.",
                        "Update downstream modules to import \(candidate.id.name)Interface instead of the implementation target.",
                        "Wire concrete implementations at the app composition root.",
                    ]
                )
            }
            let evidence: JSONValue = .object([
                ("module", .string(candidate.id.description)),
                ("commitsSixMonths", .integer(candidate.commits)),
                ("downstreamModules", .integer(candidate.downstreamModules)),
                ("downstreamSwiftLines", .integer(candidate.downstreamLines)),
                ("downstreamShare", .fraction(downstreamShare)),
                ("fanoutScore", .integer(candidate.fanoutScore)),
                ("hasCompanionImpl", .bool(alreadySplit)),
            ])
            return Finding(
                id: "\(metadata.id)::\(FindingID.slug(candidate.id.description))",
                rule: metadata.id,
                severity: .warn,
                category: .build,
                tags: metadata.tags,
                scopeKind: .wholeScheme,
                fileContext: .project,
                target: candidate.id.name,
                title: "\(candidate.id.name) changed in \(candidate.commits) commits with \(candidate.downstreamLines) downstream Swift lines",
                message: "Module \(candidate.id.description) was modified in \(candidate.commits) commits over the last 6 months and sits upstream of \(candidate.downstreamModules) \(candidate.downstreamModules == 1 ? "module" : "modules") (\(candidate.downstreamLines) Swift lines, \(String(format: "%.1f%%", downstreamShare * 100.0)) of first-party code).",
                help: helpText,
                confidence: .medium,
                evidence: evidence,
                cost: FindingCost(
                    incremental: IncrementalCost(
                        downstreamShare: downstreamShare,
                        note: "Fanout score \(candidate.fanoutScore) (\(candidate.commits) commits × \(candidate.downstreamLines) downstream lines)"
                    )
                ),
                notScoredReason: "structural hotspot; fanout score ranks incremental rebuild leverage rather than fixed wall-clock waste",
                fix: fix,
                docs: metadata.docs
            )
        }

        return RuleOutput(findings: findings)
    }
}
