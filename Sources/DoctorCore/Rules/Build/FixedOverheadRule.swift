import Foundation

/// Flags serial wall-clock time spent before the first compile task (package resolution,
/// build graph planning) and missing package-resolution / cache flags in CI workflows.
public struct FixedOverheadRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/fixed-overhead",
        title: "Serial fixed build overhead before compilation starts",
        category: .build,
        defaultSeverity: .error,
        tags: ["dependencies", "spm", "ci", "cold-build", "incremental"],
        needs: [.log],
        scopeSupport: .wholeScheme,
        confidence: .medium,
        scored: true,
        fixKinds: ["skip-package-resolution", "cache-package-resolution"],
        recommendation: "Pass -disableAutomaticPackageResolution (or -onlyUsePackageVersionsFromResolvedFile) behind a Package.resolved checksum and cache SourcePackages across CI runs.",
        explanation: "Time spent resolving Swift packages and planning the build graph runs serially before any compiler core can start. Caching SourcePackages and skipping redundant package resolution removes 1:1 wall-clock seconds from every build."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        guard let log = context.buildLog else {
            return .skipped("requires an xcodebuild text log (--build-log) or swift-doctor measure")
        }

        let pkgResolution = log.wall.packageResolutionSeconds
        let beforeFirstTask = log.wall.beforeFirstTaskSeconds
        guard pkgResolution != nil || beforeFirstTask != nil else {
            return .skipped("build log lacks timestamps needed to measure serial overhead before the first compile task")
        }

        let effectiveBefore = beforeFirstTask ?? pkgResolution ?? 0.0
        let effectivePkg = pkgResolution ?? 0.0
        let planning = log.wall.planningSeconds ?? max(0.0, effectiveBefore - effectivePkg)

        // Check flags seen in either the build log command line or CI workflows.
        let combinedFlags = log.commandLineFlags.union(context.model.ciWorkflows.xcodebuildFlags)
        let hasDisableAutoResolve = combinedFlags.contains("-disableAutomaticPackageResolution")
        let hasOnlyResolved = combinedFlags.contains("-onlyUsePackageVersionsFromResolvedFile")
        let hasClonedDir = combinedFlags.contains("-clonedSourcePackagesDirPath")
        let hasSkipUpdates = combinedFlags.contains("-skipPackageUpdates")

        // Only fire when serial overhead is meaningful (>= 5s before first task, or >= 3s package resolution).
        guard effectiveBefore >= 5.0 || effectivePkg >= 3.0 else {
            return RuleOutput(findings: [])
        }

        var missingFlags = [String]()
        if !hasDisableAutoResolve && !hasSkipUpdates {
            missingFlags.append("-disableAutomaticPackageResolution")
        }
        if !hasOnlyResolved {
            missingFlags.append("-onlyUsePackageVersionsFromResolvedFile")
        }
        if !hasClonedDir {
            missingFlags.append("-clonedSourcePackagesDirPath")
        }

        let serialCold = max(effectivePkg, effectiveBefore)
        let serialIncremental: Double? = {
            if let incBefore = context.incrementalLog?.wall.beforeFirstTaskSeconds, incBefore > 0 {
                return incBefore
            }
            if effectivePkg > 0 && !hasDisableAutoResolve && !hasSkipUpdates {
                return effectivePkg
            }
            return nil
        }()

        let totalCold = log.wall.totalSeconds ?? context.calibration.coldSeconds
        let workShare: Double? = totalCold.flatMap { $0 > 0 ? min(serialCold / $0, 1.0) : nil }

        let title: String
        let message: String
        let fixSummary: String
        if effectivePkg >= 3.0 && !hasDisableAutoResolve && !hasSkipUpdates {
            title = "Package resolution and planning take \(String(format: "%.1f", effectiveBefore)) s serially before compilation (\(String(format: "%.1f", effectivePkg)) s resolving packages)"
            message = "Xcode spent \(String(format: "%.1f", effectiveBefore)) s serially before the first build task (\(String(format: "%.1f", effectivePkg)) s in Resolve Package Graph, \(String(format: "%.1f", planning)) s in build planning), and nothing skips package resolution when Package.resolved is unchanged."
            fixSummary = "Pass -disableAutomaticPackageResolution behind a Package.resolved checksum and cache SourcePackages via -clonedSourcePackagesDirPath."
        } else {
            title = "Serial pre-compile overhead takes \(String(format: "%.1f", effectiveBefore)) s before the first build task"
            message = "Xcode spent \(String(format: "%.1f", effectiveBefore)) s serially before compiling any files (\(String(format: "%.1f", effectivePkg)) s package resolution, \(String(format: "%.1f", planning)) s build planning)."
            fixSummary = "Cache SourcePackages, skip unchanged package resolution, and consolidate small SwiftPM manifests to reduce serial build planning."
        }

        var steps = [String]()
        if !hasClonedDir {
            steps.append("Pass `-clonedSourcePackagesDirPath .spm` and cache `.spm` keyed on `Package.resolved` in CI.")
        }
        if !hasDisableAutoResolve && !hasSkipUpdates {
            steps.append("On cache hit, pass `-disableAutomaticPackageResolution` (and `-onlyUsePackageVersionsFromResolvedFile`) so Xcode skips resolving the package graph.")
        }
        if planning >= 5.0 {
            steps.append("Consolidate tiny local packages or unused targets to shrink `ComputeTargetDependencyGraph` and `CreateBuildDescription` planning time.")
        }
        if steps.isEmpty {
            steps.append("Verify `Package.resolved` is cached and package graph resolution is skipped on warm runs.")
        }

        let xcodebuildWorkflows = context.model.ciWorkflows.xcodebuildFiles
        let evidence: JSONValue = .object([
            ("beforeFirstTaskSeconds", .decimal(effectiveBefore, places: 1)),
            ("packageResolutionSeconds", pkgResolution.map { .decimal($0, places: 1) } ?? .null),
            ("planningSeconds", .decimal(planning, places: 1)),
            ("totalColdSeconds", totalCold.map { .decimal($0, places: 1) } ?? .null),
            ("observedFlags", .strings(combinedFlags.sorted())),
            ("missingFlags", .strings(missingFlags)),
            ("ciWorkflowFiles", .strings(xcodebuildWorkflows)),
        ])

        let finding = Finding(
            id: "\(metadata.id)::pre-compile",
            rule: metadata.id,
            severity: .error,
            category: .build,
            tags: metadata.tags,
            scopeKind: .wholeScheme,
            fileContext: .project,
            title: title,
            message: message,
            help: fixSummary,
            confidence: .medium,
            evidence: evidence,
            cost: FindingCost(
                cold: ColdCost(
                    workShare: workShare,
                    taskSeconds: serialCold,
                    wallSeconds: WallClockRange(low: serialCold * 0.5, high: serialCold),
                    basis: "measured wall-clock timestamps before first compile task",
                    note: "Serial work (counts 1:1 on wall clock; scored at 0.5 confidence)"
                ),
                incremental: serialIncremental.map {
                    IncrementalCost(
                        taskSeconds: $0,
                        note: "Repeats on incremental builds unless package resolution is skipped"
                    )
                }
            ),
            scoringInput: FindingScoringInput(
                coldWorkShare: workShare ?? 0.0,
                coldSeconds: serialCold,
                incrementalSeconds: serialIncremental,
                position: .serial,
                confidenceFactor: Confidence.medium.scoreFactor
            ),
            fix: FindingFix(
                kind: !hasDisableAutoResolve ? "skip-package-resolution" : "cache-package-resolution",
                summary: fixSummary,
                steps: steps
            ),
            docs: metadata.docs,
            locations: xcodebuildWorkflows
        )

        return RuleOutput(findings: [finding])
    }
}
