import Foundation

/// Flags Xcode Run Script build phases that run on every incremental build because they lack
/// declared outputs or disable dependency analysis. When a build log is supplied, merges
/// `xcodebuild` always-run script notes and scores script cost from `PhaseScriptExecution` timing.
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
        var grouped = [GroupKey: (targets: [String], runCount: Int)]()
        var knownNames = Set<String>()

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
                knownNames.insert(phase.name)
                let key = GroupKey(name: phase.name, reason: reason)
                var bucket = grouped[key] ?? ([], 0)
                if !bucket.targets.contains(module.id.name) {
                    bucket.targets.append(module.id.name)
                }
                bucket.runCount += 1
                grouped[key] = bucket
            }
        }

        // Merge any additional always-run script warnings observed in the build log that weren't in the static model.
        if let log = context.buildLog {
            for entry in log.alwaysRunScripts where !knownNames.contains(entry.name) {
                let normalizedReason = entry.reason.lowercased().contains("output")
                    ? "no output paths or output file lists declared"
                    : "dependency analysis disabled (alwaysOutOfDate)"
                let key = GroupKey(name: entry.name, reason: normalizedReason)
                var bucket = grouped[key] ?? ([], 0)
                if let target = entry.target, !bucket.targets.contains(target) {
                    bucket.targets.append(target)
                }
                bucket.runCount = max(bucket.runCount, log.scriptExecutionCountsByName[entry.name] ?? 1)
                grouped[key] = bucket
            }
        }

        let sortedKeys = grouped.keys.sorted { lhs, rhs in
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.reason < rhs.reason
        }

        guard !sortedKeys.isEmpty else {
            return RuleOutput(findings: [])
        }

        // When a build log has PhaseScriptExecution timing summary, allocate measured script time
        // proportionally by execution count across always-run script groups.
        let scriptSummary = context.buildLog?.scriptPhaseSummary
        let incScriptSummary = context.incrementalLog?.scriptPhaseSummary
        let totalFlaggedRuns = sortedKeys.reduce(0) { $0 + max(grouped[$1]?.runCount ?? 1, 1) }

        let findings: [Finding] = sortedKeys.map { key in
            let bucket = grouped[key]!
            let targetList = bucket.targets.sorted()
            let runs = max(bucket.runCount, 1)
            let targetLabel: String
            if targetList.isEmpty {
                targetLabel = "\(runs) \(runs == 1 ? "run" : "runs") in build log"
            } else if targetList.count == 1 {
                targetLabel = "target \(targetList[0])"
            } else {
                targetLabel = "\(targetList.count) targets (\(targetList.prefix(4).joined(separator: ", "))\(targetList.count > 4 ? ", …" : ""))"
            }
            let slug = FindingID.slug("\(key.name)-\(key.reason)")

            // Estimate measured script seconds when PhaseScriptExecution appears in Build Timing Summary.
            let measuredColdSec: Double? = scriptSummary.flatMap { summary in
                guard summary.seconds > 0 else { return nil }
                let denom = Double(max(summary.taskCount, totalFlaggedRuns))
                return summary.seconds * (Double(runs) / denom)
            }
            let measuredIncSec: Double? = {
                if let inc = incScriptSummary, inc.seconds > 0 {
                    let denom = Double(max(inc.taskCount, totalFlaggedRuns))
                    return inc.seconds * (Double(runs) / denom)
                }
                // On incremental builds, always-run scripts repeat every time; use the cold script cost if incremental seconds are known.
                if context.calibration.incrementalSeconds != nil {
                    return measuredColdSec
                }
                return nil
            }()

            let totalTaskSec = context.buildLog?.totalTaskSeconds ?? 0
            let coldShare: Double = (measuredColdSec != nil && totalTaskSec > 0)
                ? min((measuredColdSec ?? 0) / totalTaskSec, 1.0)
                : 0.0

            let scoringInput: FindingScoringInput?
            let notScoredReason: String?
            let cost: FindingCost
            if let coldSec = measuredColdSec, coldSec > 0 {
                let parallelism = max(context.calibration.parallelism ?? 1.0, 1.0)
                scoringInput = FindingScoringInput(
                    coldWorkShare: coldShare,
                    coldSeconds: coldSec,
                    incrementalSeconds: measuredIncSec ?? coldSec,
                    position: .parallel,
                    confidenceFactor: Confidence.high.scoreFactor
                )
                notScoredReason = nil
                cost = FindingCost(
                    cold: ColdCost(
                        workShare: coldShare > 0 ? coldShare : nil,
                        taskSeconds: coldSec,
                        wallSeconds: WallClockRange(low: coldSec / parallelism, high: coldSec),
                        basis: "PhaseScriptExecution in Build Timing Summary",
                        note: "\(runs) \(runs == 1 ? "execution" : "executions") across \(targetLabel)"
                    ),
                    incremental: IncrementalCost(
                        taskSeconds: measuredIncSec ?? coldSec,
                        note: "Repeats on every incremental build"
                    )
                )
            } else {
                scoringInput = nil
                notScoredReason = "script execution duration requires a build log; pass --build-log or run `swift-doctor measure` to score it"
                cost = FindingCost(
                    incremental: IncrementalCost(note: "Executes on every incremental build; supply --build-log to measure exact seconds")
                )
            }

            let evidence: JSONValue = .object([
                ("scriptName", .string(key.name)),
                ("reason", .string(key.reason)),
                ("targets", .strings(targetList)),
                ("targetCount", .integer(targetList.count)),
                ("executionCount", .integer(runs)),
                ("measuredTaskSeconds", measuredColdSec.map { .decimal($0, places: 1) } ?? .null),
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
                cost: cost,
                scoringInput: scoringInput,
                notScoredReason: notScoredReason,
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
