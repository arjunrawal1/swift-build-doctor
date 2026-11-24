import Foundation
import Testing
import TestSupport
@testable import DoctorCore

/// Unit tests covering the 7 M2 real-world validation quality fixes.
@Suite struct QualityFixesTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-fixes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeSwiftFile(in dir: URL, relativePath: String, lines: Int, header: String? = nil) throws -> String {
        let url = dir.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var content = [String]()
        if let header { content.append(header) }
        let remaining = max(lines - content.count, 0)
        for i in 0..<remaining {
            content.append("let v\(i) = \(i)")
        }
        try (content.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    private func makeModel(
        root: String,
        modules: [Module],
        ciWorkflows: CIWorkflowInfo = CIWorkflowInfo(),
        schemeTargets: [ModuleID]? = nil
    ) -> BuildModel {
        let map = Dictionary(uniqueKeysWithValues: modules.map { ($0.id, $0) })
        let targets = schemeTargets ?? [modules[0].id]
        return BuildModel(
            root: root,
            project: ProjectSource(kind: .xcodegen, path: "\(root)/project.yml", name: "SynthApp", files: ["\(root)/project.yml"]),
            modules: map,
            schemes: [SchemeDescription(name: "App", targets: targets)],
            packages: [],
            pins: [],
            missingPackages: [],
            diagnostics: [],
            projectBuildSettings: [:],
            ciWorkflows: ciWorkflows
        )
    }

    // Fix 1: build/debug-settings evidence.ciWorkflowFiles only includes matching workflow files.
    @Test func debugSettingsOnlyReportsWorkflowFilesMatchingSetting() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wfDir = dir.appendingPathComponent(".github/workflows")
        try FileManager.default.createDirectory(at: wfDir, withIntermediateDirectories: true)

        try "name: Lint\njobs:\n  lint:\n    steps:\n      - run: echo lint\n"
            .write(to: wfDir.appendingPathComponent("lint.yml"), atomically: true, encoding: .utf8)
        try "name: Build\njobs:\n  ios:\n    steps:\n      - run: xcodebuild -scheme App COMPILATION_CACHE_ENABLE_CACHING=YES build\n"
            .write(to: wfDir.appendingPathComponent("ios.yml"), atomically: true, encoding: .utf8)
        try "name: Release\njobs:\n  rel:\n    steps:\n      - run: xcodebuild -scheme App archive\n"
            .write(to: wfDir.appendingPathComponent("release.yml"), atomically: true, encoding: .utf8)

        let ciInfo = CIWorkflowReader.read(root: dir.path)
        #expect(ciInfo.files.count == 3)
        #expect(ciInfo.settingFiles["COMPILATION_CACHE_ENABLE_CACHING"] == [".github/workflows/ios.yml"])

        let appFile = try writeSwiftFile(in: dir, relativePath: "App/Main.swift", lines: 50)
        let model = makeModel(
            root: dir.path,
            modules: [Module(id: .project("App"), origin: .project, kind: .application, sources: [SourceFile(path: appFile, language: .swift)])],
            ciWorkflows: ciInfo
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App", configuration: "Debug"))
        let out = DebugSettingsRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))
        let finding = try #require(out.findings.first { $0.id == "build/debug-settings::compilation-cache-enable-caching" })
        let serialized = finding.evidence?.serialized() ?? ""
        #expect(serialized.contains(".github/workflows/ios.yml"))
        #expect(!serialized.contains("lint.yml"))
        #expect(!serialized.contains("release.yml"))
    }

    // Fix 2: summary.affectedFileCount counts unique files across both filePath and locations[].
    @Test func affectedFileCountCountsLocationFilePathsAndIgnoresTargetLabels() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let sharedA = try writeSwiftFile(in: dir, relativePath: "Shared/A.swift", lines: 30)
        let sharedB = try writeSwiftFile(in: dir, relativePath: "Shared/B.swift", lines: 30)
        let appOnly = try writeSwiftFile(in: dir, relativePath: "App/Main.swift", lines: 100)

        let appID = ModuleID.project("App")
        let extID = ModuleID.project("Ext")
        let model = makeModel(
            root: dir.path,
            modules: [
                Module(
                    id: appID,
                    origin: .project,
                    kind: .application,
                    sources: [SourceFile(path: appOnly, language: .swift), SourceFile(path: sharedA, language: .swift), SourceFile(path: sharedB, language: .swift)],
                    dependencies: [ModuleDependency(module: extID)],
                    scriptPhases: [ScriptPhase(name: "Lint", script: "lint", basedOnDependencyAnalysis: false)]
                ),
                Module(
                    id: extID,
                    origin: .project,
                    kind: .appExtension,
                    sources: [SourceFile(path: sharedA, language: .swift), SourceFile(path: sharedB, language: .swift)]
                ),
            ]
        )

        let report = try AnalysisEngine(registry: .default).analyze(model: model, schemes: ["App"], configuration: "Debug")
        // Shared/A.swift and Shared/B.swift from duplicate-compilation locations count; target:App [Lint] does NOT.
        #expect(report.summary.affectedFileCount == 2)
        #expect(AnalysisEngine.extractFilePath(from: "target:App [Lint]") == nil)
        #expect(AnalysisEngine.extractFilePath(from: "App/View.swift:48:14 (842ms)") == "App/View.swift")
    }

    // Fix 3: Savings math consistency (score.coldSeconds <= cost.cold.wallSeconds.high, and compile share applies to compile wall time).
    @Test func savingsMathNeverExceedsWallHighAndAppliesShareToCompileWallTime() {
        let finding = Finding(
            id: "build/third-party-source::demo",
            rule: "build/third-party-source",
            severity: .error,
            category: .build,
            tags: [],
            scopeKind: .wholeScheme,
            fileContext: .project,
            title: "Demo",
            message: "Demo",
            help: "Demo",
            confidence: .high,
            cost: FindingCost(
                cold: ColdCost(
                    workShare: 0.40,
                    wallSeconds: WallClockRange(low: 16.0, high: 34.0),
                    basis: "swift-line-share"
                )
            ),
            scoringInput: FindingScoringInput(coldWorkShare: 0.40, position: .parallel, confidenceFactor: 1.0),
            fix: FindingFix(kind: "replace-package-url", summary: "Fix")
        )

        // Static mode with --cold-seconds 100: raw 0.40 * 100 = 40.0, MUST be clamped <= wallSeconds.high (34.0).
        let staticScored = HealthScorer.score(
            findings: [finding],
            input: HealthScorer.Input(
                activePillars: [.build],
                basis: .static,
                calibration: BuildCalibration(coldSeconds: 100.0),
                productionSwiftFiles: 50
            )
        )
        let impactStatic = staticScored.findings[0].scoreImpact
        #expect((impactStatic?.coldSeconds ?? 999) <= 34.0)

        // Log mode with separated startup overhead (coldSeconds = 200, compileWallSeconds = 100):
        // Share 0.40 applies to compileWallSeconds (100 -> 40s), then clamped <= wallSeconds.high (34s).
        let unClampedFinding = Finding(
            id: "build/third-party-source::demo2",
            rule: "build/third-party-source",
            severity: .error,
            category: .build,
            tags: [],
            scopeKind: .wholeScheme,
            fileContext: .project,
            title: "Demo 2",
            message: "Demo 2",
            help: "Demo 2",
            confidence: .high,
            scoringInput: FindingScoringInput(coldWorkShare: 0.40, position: .parallel, confidenceFactor: 1.0),
            fix: FindingFix(kind: "replace-package-url", summary: "Fix")
        )
        let logScored = HealthScorer.score(
            findings: [unClampedFinding],
            input: HealthScorer.Input(
                activePillars: [.build],
                basis: .log,
                calibration: BuildCalibration(coldSeconds: 200.0, compileWallSeconds: 100.0),
                productionSwiftFiles: 50
            )
        )
        #expect(abs((logScored.findings[0].scoreImpact?.coldSeconds ?? 0) - 40.0) < 0.1)
    }

    // Fix 4: --verbose location truncation reports true remaining count (totalLocations - shown).
    @Test func terminalReportVerboseShowsTrueRemainingLocationCount() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mainFile = try writeSwiftFile(in: dir, relativePath: "App/Main.swift", lines: 100)
        let model = makeModel(
            root: dir.path,
            modules: [Module(id: .project("App"), origin: .project, kind: .application, sources: [SourceFile(path: mainFile, language: .swift)])]
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let capped20 = (1...20).map { "Shared/File\($0).swift" }
        let finding = Finding(
            id: "build/duplicate-compilation::app-ext",
            rule: "build/duplicate-compilation",
            severity: .warn,
            category: .build,
            tags: [],
            scopeKind: .wholeScheme,
            fileContext: .project,
            title: "25 files compiled by 2 targets",
            message: "Shared files",
            help: "Move files",
            confidence: .high,
            fix: FindingFix(kind: "move-files-to-package", summary: "Move files"),
            locations: capped20,
            totalLocationCount: 25
        )
        let annotated = AnnotatedFinding(scheme: "App", finding: finding)
        let schemeAnalysis = SchemeAnalysis(
            scheme: "App",
            configuration: "Debug",
            summary: summary,
            buildBasis: .static,
            calibration: BuildCalibration(),
            score: nil,
            scoreOmittedReason: nil,
            complete: true,
            skippedChecks: [],
            findings: [annotated]
        )
        let report = AnalysisReport(
            directory: dir.path,
            projectName: "SynthApp",
            schemes: [schemeAnalysis],
            diagnostics: [annotated],
            summary: ReportSummary(errorCount: 0, warningCount: 1, affectedFileCount: 20, totalDiagnosticCount: 1, scoredCount: 0, notScoredCount: 1, acceptedCount: 0, score: nil, scoreLabel: nil, byCategory: [:]),
            complete: true,
            skippedChecks: [],
            elapsedMilliseconds: 10
        )

        let verboseRendered = TerminalReport.render(report, options: TerminalReport.Options(verbose: true, color: false, isCodingAgent: false))
        #expect(verboseRendered.contains("… and 15 more"))
        #expect(!verboseRendered.contains("… and 10 more"))

        let defaultRendered = TerminalReport.render(report, options: TerminalReport.Options(verbose: false, color: false, isCodingAgent: false))
        #expect(defaultRendered.contains("… and 22 more"))
    }

    // Fix 5: build/duplicate-compilation skips trivial groups under 20 duplicated Swift lines.
    @Test func duplicateCompilationSkipsTrivialGroupsBelowThreshold() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tinyBoilerplate = try writeSwiftFile(in: dir, relativePath: "Shared/Stub.swift", lines: 3)
        let appOnly = try writeSwiftFile(in: dir, relativePath: "App/Main.swift", lines: 200)

        let appID = ModuleID.project("App")
        let extID = ModuleID.project("Ext")
        let model = makeModel(
            root: dir.path,
            modules: [
                Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: appOnly, language: .swift), SourceFile(path: tinyBoilerplate, language: .swift)], dependencies: [ModuleDependency(module: extID)]),
                Module(id: extID, origin: .project, kind: .appExtension, sources: [SourceFile(path: tinyBoilerplate, language: .swift)]),
            ]
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let output = DuplicateCompilationRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))
        #expect(output.findings.isEmpty)
    }

    // Fix 6: build/rebuild-fanout sorts descending by fanoutScore in AnalysisEngine report, NOT alphabetically.
    @Test func rebuildFanoutOrdersDescendingByFanoutScoreNotAlphabetically() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let appFile = try writeSwiftFile(in: dir, relativePath: "App/App.swift", lines: 1000)
        let alphaFile = try writeSwiftFile(in: dir, relativePath: "Alpha/A.swift", lines: 50)
        let zebraFile = try writeSwiftFile(in: dir, relativePath: "Zebra/Z.swift", lines: 50)

        let appID = ModuleID.project("App")
        let alphaID = ModuleID(package: "Alpha", name: "Alpha")
        let zebraID = ModuleID(package: "Zebra", name: "Zebra")
        let model = makeModel(
            root: dir.path,
            modules: [
                Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: appFile, language: .swift)], dependencies: [ModuleDependency(module: alphaID), ModuleDependency(module: zebraID)]),
                Module(id: alphaID, origin: .localPackage, kind: .library, sources: [SourceFile(path: alphaFile, language: .swift)]),
                Module(id: zebraID, origin: .localPackage, kind: .library, sources: [SourceFile(path: zebraFile, language: .swift)]),
            ]
        )
        // Zebra has 6 commits (fanout 6000) vs Alpha has 2 commits (fanout 2000).
        let history = GitHistory(commits: [
            ["Zebra/Z.swift"], ["Zebra/Z.swift"], ["Zebra/Z.swift"],
            ["Zebra/Z.swift"], ["Zebra/Z.swift"], ["Zebra/Z.swift"],
            ["Alpha/A.swift"], ["Alpha/A.swift"],
        ])
        let report = try AnalysisEngine(registry: .default).analyze(
            model: model,
            schemes: ["App"],
            configuration: "Debug",
            options: AnalysisEngine.Options(gitHistory: history)
        )
        let fanoutTargets = report.diagnostics
            .filter { $0.finding.rule == "build/rebuild-fanout" }
            .compactMap(\.finding.target)
        #expect(fanoutTargets == ["Zebra", "Alpha"])
    }

    // Fix 7: Rounding line counts, companion *Impl awareness, and already-isolated generated module messaging.
    @Test func compactLineRoundingAndContextualFixGuidance() throws {
        // Rounding: 804,603 -> 805k (not 804k)
        #expect(TerminalReport.formatCompactLines(804_603) == "805k")
        #expect(TerminalReport.formatCompactLines(804_499) == "804k")
        #expect(TerminalReport.formatCompactLines(999_600) == "1.0M")

        // Companion *Impl awareness in RebuildFanoutRule
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let appFile = try writeSwiftFile(in: dir, relativePath: "App/App.swift", lines: 1000)
        let authFile = try writeSwiftFile(in: dir, relativePath: "Auth/Auth.swift", lines: 100)
        let authImplFile = try writeSwiftFile(in: dir, relativePath: "AuthImpl/AuthImpl.swift", lines: 100)
        let genFile = try writeSwiftFile(in: dir, relativePath: "Schema/API.graphql.swift", lines: 6000)

        let appID = ModuleID.project("App")
        let authID = ModuleID(package: "Auth", name: "Auth")
        let authImplID = ModuleID(package: "Auth", name: "AuthImpl")
        let schemaID = ModuleID(package: "Schema", name: "Schema")

        let model = makeModel(
            root: dir.path,
            modules: [
                Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: appFile, language: .swift)], dependencies: [ModuleDependency(module: authID), ModuleDependency(module: authImplID), ModuleDependency(module: schemaID)]),
                Module(id: authID, origin: .localPackage, kind: .library, sources: [SourceFile(path: authFile, language: .swift)]),
                Module(id: authImplID, origin: .localPackage, kind: .library, sources: [SourceFile(path: authImplFile, language: .swift)], dependencies: [ModuleDependency(module: authID)]),
                Module(id: schemaID, origin: .localPackage, kind: .library, sources: [SourceFile(path: genFile, language: .swift)]),
            ]
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))

        // Auth has companion AuthImpl -> must NOT suggest extracting AuthInterface!
        let history = GitHistory(commits: [["Auth/Auth.swift"], ["Auth/Auth.swift"], ["Auth/Auth.swift"]])
        let fanoutOut = RebuildFanoutRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig, gitHistory: history))
        let authFinding = try #require(fanoutOut.findings.first { $0.target == "Auth" })
        #expect(authFinding.fix.kind == "narrow-interface-module")
        #expect(!authFinding.help.contains("Extract a thin, stable AuthInterface"))

        // Schema is 100% generated -> must NOT suggest moving into a dedicated package!
        let genOut = GeneratedCodeRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))
        let schemaFinding = try #require(genOut.findings.first { $0.target == "Schema" })
        #expect(schemaFinding.fix.kind == "prune-generated-code")
        #expect(!schemaFinding.fix.summary.contains("Isolate generated Swift files"))
        #expect(schemaFinding.fix.summary.contains("Prune unused generated definitions"))
    }
}
