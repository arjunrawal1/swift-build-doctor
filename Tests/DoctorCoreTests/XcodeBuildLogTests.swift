import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct XcodeBuildLogTests {
    // MARK: - Parser

    @Test func parsesColdLogTimingSummaryWallPhasesWarningsAndEscapedPaths() throws {
        let logURL = Fixtures.root.appendingPathComponent("logs/harbor-cold.log")
        let log = try XcodeBuildLogParser.parse(fileAt: logURL.path)

        #expect(log.buildSucceeded == true)
        #expect(log.parseWarnings.isEmpty)
        #expect(log.hasBuildTimingSummary == true)
        #expect(log.sawTypeCheckFlags == true)
        #expect(log.commandLineFlags.contains("-showBuildTimingSummary"))
        #expect(!log.commandLineFlags.contains("-disableAutomaticPackageResolution"))

        // Timing summary
        #expect(log.timingSummary.count == 5)
        #expect(abs((log.swiftCompileTaskSeconds ?? 0) - 280.5) < 0.01)
        #expect(abs((log.totalTaskSeconds ?? 0) - 322.0) < 0.01)
        #expect(log.scriptPhaseSummary?.taskCount == 2)
        #expect(abs((log.scriptPhaseSummary?.seconds ?? 0) - 18.4) < 0.01)

        // Wall-clock phases
        #expect(abs((log.wall.totalSeconds ?? 0) - 120.0) < 0.5)
        #expect(abs((log.wall.packageResolutionSeconds ?? 0) - 28.0) < 0.5)
        #expect(abs((log.wall.beforeFirstTaskSeconds ?? 0) - 36.2) < 0.5)
        #expect(abs((log.wall.planningSeconds ?? 0) - 7.2) < 0.5)

        // Measured parallelism during task phase = 322.0 / 83.8 ~= 3.84x
        let par = try #require(log.measuredParallelism)
        #expect(par > 3.0 && par < 4.5)

        // Calibration separates compile wall time from serial startup overhead
        let cal = log.calibration()
        #expect(abs((cal.coldSeconds ?? 0) - 120.0) < 0.5)
        #expect(abs((cal.compileWallSeconds ?? 0) - 83.8) < 1.0)

        // Type-check warnings + \  path unescaping
        #expect(log.typeCheckWarnings.count == 4)
        let queueWarning = try #require(log.typeCheckWarnings.first { $0.filePath.contains("SyncQueue.swift") })
        #expect(queueWarning.filePath == "/tmp/Harbor/Background Queue/SyncQueue.swift")
        #expect(queueWarning.line == 17)
        #expect(queueWarning.column == 10)
        #expect(queueWarning.durationMs == 520)
        #expect(queueWarning.kind == .functionBody)
        #expect(queueWarning.subject == "function 'drainBatch(_:)'")

        // SwiftCompile path unescaping
        let harborFiles = log.compiledSwiftFilesByTarget["Harbor"] ?? []
        #expect(harborFiles.contains("/tmp/Harbor/Background Queue/SyncQueue.swift"))
        #expect(harborFiles.contains("/tmp/Harbor/App/AppView.swift"))

        // Always-run scripts + execution counts
        #expect(log.alwaysRunScripts.count == 1)
        #expect(log.alwaysRunScripts[0].name == "Lint")
        #expect(log.alwaysRunScripts[0].target == "Harbor")
        #expect(log.scriptExecutionCountsByName["Lint"] == 2)
    }

    @Test func parsesGitHubActionsTabPrefixedLogsAndUnescapesPaths() throws {
        let text = """
        Build iOS\tRun xcodebuild\t2026-12-03T12:00:00.000Z xcodebuild -scheme App -onlyUsePackageVersionsFromResolvedFile -clonedSourcePackagesDirPath .spm -showBuildTimingSummary build
        Build iOS\tRun xcodebuild\t2026-12-03T12:00:05.000Z SwiftCompile normal arm64 Compiling\\ My\\ File.swift /Users/ci/My\\ App/Background\\ Queue/My\\ File.swift (in target 'App' from project 'App')
        Build iOS\tRun xcodebuild\t2026-12-03T12:00:08.500Z /Users/ci/My\\ App/Background\\ Queue/My\\ File.swift:12:5: warning: expression took 410ms to type-check (limit: 300ms)
        Build iOS\tRun xcodebuild\t2026-12-03T12:00:20.000Z Build Timing Summary
        Build iOS\tRun xcodebuild\t2026-12-03T12:00:20.010Z SwiftCompile (4 tasks) | 40.000 seconds
        Build iOS\tRun xcodebuild\t2026-12-03T12:00:20.500Z ** BUILD SUCCEEDED **
        """
        let log = XcodeBuildLogParser.parse(text: text)
        #expect(log.buildSucceeded == true)
        #expect(log.commandLineFlags.contains("-onlyUsePackageVersionsFromResolvedFile"))
        #expect(log.commandLineFlags.contains("-clonedSourcePackagesDirPath"))
        #expect(abs((log.wall.totalSeconds ?? 0) - 20.5) < 0.2)
        #expect(abs((log.wall.beforeFirstTaskSeconds ?? 0) - 5.0) < 0.2)
        #expect(log.typeCheckWarnings.count == 1)
        #expect(log.typeCheckWarnings[0].filePath == "/Users/ci/My App/Background Queue/My File.swift")
        #expect(log.compiledSwiftFilesByTarget["App"]?.contains("/Users/ci/My App/Background Queue/My File.swift") == true)

        #expect(XcodeBuildLogParser.unescapeXcodePath(#"A\ B/C\ D/E.swift"#) == "A B/C D/E.swift")
        #expect(XcodeBuildLogParser.unescapeXcodePath("Plain/Path.swift") == "Plain/Path.swift")
    }

    @Test func handlesTruncatedAndEmptyLogsGracefullyWithoutCrashing() throws {
        let partialURL = Fixtures.root.appendingPathComponent("logs/partial-truncated.log")
        let partial = try XcodeBuildLogParser.parse(fileAt: partialURL.path)
        #expect(partial.buildSucceeded == nil)
        #expect(partial.hasBuildTimingSummary == false)
        #expect(partial.sawTypeCheckFlags == false)
        #expect(partial.wall.totalSeconds == nil)
        #expect(!partial.parseWarnings.isEmpty)

        let empty = XcodeBuildLogParser.parse(text: "   \n  \n")
        #expect(empty.parseWarnings.contains { $0.contains("empty") })
        #expect(empty.timingSummary.isEmpty)
        #expect(empty.typeCheckWarnings.isEmpty)
    }

    // MARK: - M3 Rules

    @Test func slowTypeCheckRuleGroupsFilesRespectsThresholdAndSkipsCleanly() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let projectRoot = Fixtures.root.appendingPathComponent("projects/build-issues").path
        let model = try ModelLoader.load(.init(root: projectRoot))
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "Harbor"))
        let coldLog = try XcodeBuildLogParser.parse(fileAt: Fixtures.root.appendingPathComponent("logs/harbor-cold.log").path)

        // Default threshold 300ms -> 3 warnings across 2 files (AppView.swift: 842+615=1457ms, SyncQueue.swift: 520ms; 180ms excluded).
        let output = SlowTypeCheckRule().run(context: RuleContext(
            model: model,
            summary: summary,
            config: .defaultConfig,
            calibration: coldLog.calibration(),
            buildLog: coldLog
        ))
        #expect(output.skippedReason == nil)
        #expect(output.findings.count == 2)
        #expect(output.findings[0].rule == "build/slow-type-check")
        #expect(output.findings[0].severity == .error)
        #expect(output.findings[0].filePath == "/tmp/Harbor/App/AppView.swift")
        #expect(abs((output.findings[0].scoringInput?.coldSeconds ?? 0) - 1.457) < 0.01)
        #expect(output.findings[1].filePath == "/tmp/Harbor/Background Queue/SyncQueue.swift")
        #expect(abs((output.findings[1].scoringInput?.coldSeconds ?? 0) - 0.520) < 0.01)

        // Custom higher threshold (700ms) -> only AppView.swift (842ms) remains.
        let strictCfg = try DoctorConfig.parse(text: #"{"thresholds":{"slowTypeCheckMs":700}}"#)
        let filtered = SlowTypeCheckRule().run(context: RuleContext(
            model: model,
            summary: summary,
            config: strictCfg,
            calibration: coldLog.calibration(),
            buildLog: coldLog
        ))
        #expect(filtered.findings.count == 1)
        #expect(abs((filtered.findings[0].scoringInput?.coldSeconds ?? 0) - 0.842) < 0.01)

        // Missing log -> skipped cleanly.
        let noLog = SlowTypeCheckRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))
        #expect(noLog.findings.isEmpty)
        #expect(noLog.skippedReason != nil)

        // Partial log without flags -> skipped cleanly.
        let partialLog = try XcodeBuildLogParser.parse(fileAt: Fixtures.root.appendingPathComponent("logs/partial-truncated.log").path)
        let noFlags = SlowTypeCheckRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig, buildLog: partialLog))
        #expect(noFlags.findings.isEmpty)
        #expect(noFlags.skippedReason?.contains("warn-long-function-bodies") == true)
    }

    @Test func fixedOverheadRuleDetectsSerialStartupAndMissingFlags() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let projectRoot = Fixtures.root.appendingPathComponent("projects/build-issues").path
        let model = try ModelLoader.load(.init(root: projectRoot))
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "Harbor"))
        let coldLog = try XcodeBuildLogParser.parse(fileAt: Fixtures.root.appendingPathComponent("logs/harbor-cold.log").path)

        let output = FixedOverheadRule().run(context: RuleContext(
            model: model,
            summary: summary,
            config: .defaultConfig,
            calibration: coldLog.calibration(),
            buildLog: coldLog
        ))
        #expect(output.skippedReason == nil)
        #expect(output.findings.count == 1)
        let finding = output.findings[0]
        #expect(finding.rule == "build/fixed-overhead")
        #expect(finding.severity == .error)
        #expect(finding.confidence == .medium)
        #expect(finding.scoringInput?.position == .serial)
        #expect(finding.scoringInput?.confidenceFactor == 0.5)
        #expect((finding.scoringInput?.coldSeconds ?? 0) > 25.0)
        #expect(finding.help.contains("-disableAutomaticPackageResolution"))

        // Partial log without timestamps -> skipped cleanly.
        let partialLog = try XcodeBuildLogParser.parse(fileAt: Fixtures.root.appendingPathComponent("logs/partial-truncated.log").path)
        let skipped = FixedOverheadRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig, buildLog: partialLog))
        #expect(skipped.findings.isEmpty)
        #expect(skipped.skippedReason != nil)

        // Low-overhead log with resolution & cache flags configured -> silent!
        let fastLogText = """
        2026-12-03T12:00:00.000Z xcodebuild -scheme Harbor -disableAutomaticPackageResolution -clonedSourcePackagesDirPath .spm -showBuildTimingSummary build
        2026-12-03T12:00:03.000Z SwiftCompile normal arm64 Compiling\\ Main.swift /tmp/Main.swift (in target 'Harbor' from project 'Harbor')
        2026-12-03T12:01:00.000Z Build Timing Summary
        2026-12-03T12:01:00.010Z SwiftCompile (10 tasks) | 120.000 seconds
        2026-12-03T12:01:01.000Z ** BUILD SUCCEEDED **
        """
        let fastLog = XcodeBuildLogParser.parse(text: fastLogText)
        let fastOut = FixedOverheadRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig, calibration: fastLog.calibration(), buildLog: fastLog))
        #expect(fastOut.skippedReason == nil)
        #expect(fastOut.findings.isEmpty)
    }

    @Test func logAndMeasuredModesCalibrateStaticFindingsAndScoreScripts() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let projectRoot = Fixtures.root.appendingPathComponent("projects/build-issues").path
        let model = try ModelLoader.load(.init(root: projectRoot))
        let coldLog = try XcodeBuildLogParser.parse(fileAt: Fixtures.root.appendingPathComponent("logs/harbor-cold.log").path)
        let incLog = try XcodeBuildLogParser.parse(fileAt: Fixtures.root.appendingPathComponent("logs/harbor-incremental.log").path)

        let engine = AnalysisEngine(registry: .default)

        // Log mode (cold log only)
        let logReport = try engine.analyze(
            model: model,
            schemes: ["Harbor"],
            configuration: "Debug",
            options: AnalysisEngine.Options(
                basis: .log,
                calibration: coldLog.calibration(),
                buildLog: coldLog
            )
        )
        let logScheme = try #require(logReport.schemes.first)
        #expect(logScheme.buildBasis == .log)
        #expect(logScheme.score?.pillars[.build]?.basis == .log)
        #expect(logScheme.score?.pillars[.build]?.cold != nil)
        #expect(logScheme.score?.pillars[.build]?.incremental == nil)

        // Static finding (lottie-ios) is calibrated to real SwiftCompile taskSeconds & wallSeconds
        let lottie = try #require(logReport.diagnostics.first { $0.finding.id == "build/third-party-source::lottie-ios" }?.finding)
        #expect((lottie.cost?.cold?.taskSeconds ?? 0) > 0)
        #expect(lottie.cost?.cold?.wallSeconds != nil)
        #expect((lottie.scoreImpact?.coldSeconds ?? 0) > 0)
        // Savings math consistency: score.coldSeconds never exceeds cost.cold.wallSeconds.high
        if let impactCold = lottie.scoreImpact?.coldSeconds, let wallHigh = lottie.cost?.cold?.wallSeconds?.high {
            #expect(impactCold <= wallHigh + 0.05)
        }

        // Always-run script upgrades from unscored (static) to scored (log) via PhaseScriptExecution timing
        let scriptFinding = try #require(logReport.diagnostics.first { $0.finding.rule == "build/always-run-script" }?.finding)
        #expect(scriptFinding.isScored == true)
        #expect(scriptFinding.notScoredReason == nil)
        #expect((scriptFinding.cost?.cold?.taskSeconds ?? 0) > 0)

        // Measured mode (cold + incremental logs)
        let measuredReport = try engine.analyze(
            model: model,
            schemes: ["Harbor"],
            configuration: "Debug",
            options: AnalysisEngine.Options(
                basis: .measured,
                calibration: coldLog.calibration(incrementalLog: incLog),
                buildLog: coldLog,
                incrementalLog: incLog
            )
        )
        let measuredScheme = try #require(measuredReport.schemes.first)
        #expect(measuredScheme.buildBasis == .measured)
        #expect(measuredScheme.score?.pillars[.build]?.basis == .measured)
        #expect(measuredScheme.score?.pillars[.build]?.cold != nil)
        #expect(measuredScheme.score?.pillars[.build]?.incremental != nil)
        #expect((measuredScheme.calibration.incrementalSeconds ?? 0) > 10.0)
    }

    @Test func measurePlanSelectsMostActiveFirstPartyFileAndFormatsCommands() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let projectRoot = Fixtures.root.appendingPathComponent("projects/build-issues").path
        let model = try ModelLoader.load(.init(root: projectRoot))
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "Harbor"))

        // Without git history -> deterministic lexicographical first production Swift file.
        let planNoGit = MeasurePlan.make(
            model: model,
            summary: summary,
            derivedDataPath: "/tmp/dd",
            destination: "generic/platform=iOS Simulator",
            thresholdMs: 250,
            runIncremental: true,
            gitHistory: nil
        )
        #expect(planNoGit.editFileRelativePath != nil)
        let cleanCmd = MeasurePlan.formatCommand(planNoGit.cleanBuildArguments)
        #expect(cleanCmd.contains("-showBuildTimingSummary"))
        #expect(cleanCmd.contains("-warn-long-function-bodies=250"))
        #expect(cleanCmd.contains("-warn-long-expression-type-checking=250"))
        #expect(cleanCmd.contains("clean build"))
        #expect(cleanCmd.contains("generic/platform=iOS Simulator"))

        // With git history -> picks the most frequently committed production Swift file.
        let history = GitHistory(commits: [
            ["Sources/Shared/SharedModel.swift"],
            ["Sources/Shared/SharedModel.swift"],
            ["Sources/App/HarborMain.swift"],
        ])
        let planWithGit = MeasurePlan.make(
            model: model,
            summary: summary,
            derivedDataPath: "/tmp/dd",
            thresholdMs: 300,
            runIncremental: true,
            gitHistory: history
        )
        #expect(planWithGit.editFileRelativePath == "Sources/Shared/SharedModel.swift")
    }
}
