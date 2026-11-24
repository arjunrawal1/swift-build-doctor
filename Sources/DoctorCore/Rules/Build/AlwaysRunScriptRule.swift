import Foundation

/// Flags Xcode Run Script build phases that run on every incremental build because they lack
/// declared outputs or disable dependency analysis.
public struct AlwaysRunScriptRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/always-run-script",
        title: "Run Script build phase runs on every incremental build",
        category: .build,
        defaultSeverity: .error,
        tags: ["xcode", "incremental", "scripts"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["declare-script-io"],
        recommendation: "Declare input and output paths (or .xcfilelist files) and keep 'Based on dependency analysis' enabled on Run Script phases.",
        explanation: "When a Run Script build phase has no declared outputs or disables dependency analysis, Xcode cannot prove its outputs are up to date and re-runs it on every incremental build — often stalling downstream compilation and code signing."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        struct GroupKey: Hashable {
            let name: String
            let reason: String
        }
        var grouped = [GroupKey: (targets: [String], phases: [ScriptPhase])]()

        let modules = context.summary.scope.modules
            .compactMap { context.model.modules[$0] }
            .sorted { $0.id < $1.id }

        for module in modules {
            for phase in module.scriptPhases {
                if phase.runOnlyForDeploymentPostprocessing {
                    continue
                }
                let reason: String?
                if !phase.basedOnDependencyAnalysis && !phase.hasDeclaredOutputs {
                    reason = "dependency analysis disabled and no output paths declared"
                } else if !phase.basedOnDependencyAnalysis {
                    reason = "dependency analysis disabled (alwaysOutOfDate)"
                } else if !phase.hasDeclaredOutputs {
                    reason = "no output paths or output file lists declared"
                } else {
                    reason = nil
                }
                guard let reason else { continue }
                let key = GroupKey(name: phase.name, reason: reason)
                var bucket = grouped[key] ?? ([], [])
                if !bucket.targets.contains(module.id.name) {
                    bucket.targets.append(module.id.name)
                }
                bucket.phases.append(phase)
                grouped[key] = bucket
            }
        }

        let sortedKeys = grouped.keys.sorted { lhs, rhs in
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.reason < rhs.reason
        }

        let findings: [Finding] = sortedKeys.map { key in
            let bucket = grouped[key]!
            let targetList = bucket.targets.sorted()
            let targetLabel = targetList.count == 1
                ? "target \(targetList[0])"
                : "\(targetList.count) targets (\(targetList.prefix(4).joined(separator: ", "))\(targetList.count > 4 ? ", …" : ""))"
            let slug = FindingID.slug("\(key.name)-\(key.reason)")
            let evidence: JSONValue = .object([
                ("scriptName", .string(key.name)),
                ("reason", .string(key.reason)),
                ("targets", .strings(targetList)),
                ("targetCount", .integer(targetList.count)),
            ])
            return Finding(
                id: "\(metadata.id)::\(slug)",
                rule: metadata.id,
                severity: .error,
                category: .build,
                tags: metadata.tags,
                scopeKind: .wholeScheme,
                fileContext: .project,
                target: targetList.count == 1 ? targetList[0] : nil,
                title: "Script '\(key.name)' runs on every build (\(targetLabel))",
                message: "Run Script phase '\(key.name)' on \(targetLabel) runs unconditionally because \(key.reason).",
                help: "Declare explicit outputPaths or outputFileListPaths (even a stamp file) and enable 'Based on dependency analysis' so Xcode skips this phase when inputs have not changed.",
                confidence: .high,
                evidence: evidence,
                cost: FindingCost(
                    incremental: IncrementalCost(note: "Executes on every incremental build; supply a build log to measure exact seconds")
                ),
                notScoredReason: "script execution duration requires a build log; pass a build log or run --measure to score it",
                fix: FindingFix(
                    kind: "declare-script-io",
                    summary: "Declare input/output files and enable dependency analysis for '\(key.name)'.",
                    steps: [
                        "Add `inputPaths` / `inputFileListPaths` covering every file the script reads.",
                        "Add `outputPaths` / `outputFileListPaths` (or a deterministic stamp file written under `$(DERIVED_FILE_DIR)`).",
                        "Set `basedOnDependencyAnalysis = true` (`alwaysOutOfDate = 0` in project.pbxproj).",
                    ]
                ),
                docs: metadata.docs,
                locations: targetList.map { "target:\($0) [\(key.name)]" }
            )
        }

        return RuleOutput(findings: findings)
    }
}
