import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct RuleEngineAndRulesTests {
    // MARK: - Helpers

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-rules-\(UUID().uuidString)")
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
        packages: [PackageRecord] = [],
        projectBuildSettings: [String: String] = [:],
        ciWorkflows: CIWorkflowInfo = CIWorkflowInfo(),
        schemeTargets: [ModuleID]? = nil
    ) -> BuildModel {
        let map = Dictionary(uniqueKeysWithValues: modules.map { ($0.id, $0) })
        let targets = schemeTargets ?? [modules[0].id]
        let scheme = SchemeDescription(name: "App", targets: targets)
        return BuildModel(
            root: root,
            project: ProjectSource(kind: .xcodegen, path: "\(root)/project.yml", name: "TestApp", files: ["\(root)/project.yml"]),
            modules: map,
            schemes: [scheme],
            packages: packages,
            pins: [],
            missingPackages: [],
            diagnostics: [],
            projectBuildSettings: projectBuildSettings,
            ciWorkflows: ciWorkflows
        )
    }

    // MARK: - RuleRegistry

    @Test func registryRegistersAllFiftyFourRulesAcrossSixPillarsAndResolvesShortIDs() {
        let registry = RuleRegistry.default
        #expect(registry.rules.count == 54)
        #expect(registry.registeredPillars == Pillar.allCases)
        #expect(registry.filtered(category: .build).count == 11)
        #expect(registry.filtered(category: .performance).count == 12)
        #expect(registry.filtered(category: .correctness).count == 11)
        #expect(registry.filtered(category: .architecture).count == 6)
        #expect(registry.filtered(category: .security).count == 8)
        #expect(registry.filtered(category: .accessibility).count == 6)

        #expect(registry.resolveRuleID("third-party-source") == "build/third-party-source")
        #expect(registry.resolveRuleID("build/always-run-script") == "build/always-run-script")
        #expect(registry.resolveRuleID("slow-type-check") == "build/slow-type-check")
        #expect(registry.resolveRuleID("fixed-overhead") == "build/fixed-overhead")
        #expect(registry.resolveRuleID("observed-object-inline-init") == "correctness/observed-object-inline-init")
        #expect(registry.resolveRuleID("hardcoded-secret") == "security/hardcoded-secret")
        #expect(registry.resolveRuleID("icon-button-missing-label") == "accessibility/icon-button-missing-label")
        #expect(registry.resolveRuleID("nonexistent") == nil)

        let spmRules = registry.filtered(category: .build, tag: "spm")
        #expect(spmRules.contains { $0.metadata.id == "build/third-party-source" })
        #expect(spmRules.contains { $0.metadata.id == "build/macro-toolchain" })
        #expect(registry.filtered(category: .security).count == 8)
    }

    // MARK: - build/third-party-source

    @Test func thirdPartySourceFiresForPrebuiltAndGroupsTail() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appFile = try writeSwiftFile(in: dir, relativePath: "App/Main.swift", lines: 500)
        let lottieFile = try writeSwiftFile(in: dir, relativePath: "Checkouts/lottie-ios/Lottie.swift", lines: 200)
        let heavyUnknown = try writeSwiftFile(in: dir, relativePath: "Checkouts/big-sdk/SDK.swift", lines: 200)
        let tinyA = try writeSwiftFile(in: dir, relativePath: "Checkouts/tiny-a/A.swift", lines: 15)
        let tinyB = try writeSwiftFile(in: dir, relativePath: "Checkouts/tiny-b/B.swift", lines: 15)

        let lottieID = ModuleID(package: "lottie-ios", name: "Lottie")
        let bigID = ModuleID(package: "big-sdk", name: "BigSDK")
        let tinyAID = ModuleID(package: "tiny-a", name: "TinyA")
        let tinyBID = ModuleID(package: "tiny-b", name: "TinyB")
        let appID = ModuleID.project("App")

        let model = makeModel(
            root: dir.path,
            modules: [
                Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: appFile, language: .swift)], dependencies: [
                    ModuleDependency(module: lottieID),
                    ModuleDependency(module: bigID),
                    ModuleDependency(module: tinyAID),
                    ModuleDependency(module: tinyBID),
                ]),
                Module(id: lottieID, origin: .remotePackage, kind: .library, sources: [SourceFile(path: lottieFile, language: .swift)]),
                Module(id: bigID, origin: .remotePackage, kind: .library, sources: [SourceFile(path: heavyUnknown, language: .swift)]),
                Module(id: tinyAID, origin: .remotePackage, kind: .library, sources: [SourceFile(path: tinyA, language: .swift)]),
                Module(id: tinyBID, origin: .remotePackage, kind: .library, sources: [SourceFile(path: tinyB, language: .swift)]),
            ],
            packages: [
                PackageRecord(identity: "lottie-ios", name: "Lottie", origin: .remotePackage, directory: dir.appendingPathComponent("Checkouts/lottie-ios").path, pin: PackagePin(identity: "lottie-ios", location: "https://github.com/airbnb/lottie-ios", version: "4.5.0", revision: nil, branch: nil), isApproximate: false),
                PackageRecord(identity: "big-sdk", name: "BigSDK", origin: .remotePackage, directory: dir.appendingPathComponent("Checkouts/big-sdk").path, pin: nil, isApproximate: false),
                PackageRecord(identity: "tiny-a", name: "TinyA", origin: .remotePackage, directory: dir.appendingPathComponent("Checkouts/tiny-a").path, pin: nil, isApproximate: false),
                PackageRecord(identity: "tiny-b", name: "TinyB", origin: .remotePackage, directory: dir.appendingPathComponent("Checkouts/tiny-b").path, pin: nil, isApproximate: false),
            ]
        )

        let scope = try model.scope(scheme: "App")
        let summary = ScopeSummary(model: model, scope: scope)
        let output = ThirdPartySourceRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))

        let lottie = try #require(output.findings.first { $0.id == "build/third-party-source::lottie-ios" })
        #expect(lottie.severity == .error)
        #expect(lottie.scoringInput != nil)
        #expect(lottie.fix.kind == "replace-package-url")

        let big = try #require(output.findings.first { $0.id == "build/third-party-source::big-sdk" })
        #expect(big.severity == .warn)
        #expect(big.scoringInput == nil)
        #expect(big.notScoredReason != nil)

        let grouped = try #require(output.findings.first { $0.id == "build/third-party-source::other" })
        #expect(grouped.severity == .warn)
    }

    @Test func thirdPartySourceSilentWhenOnlyFirstParty() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let appFile = try writeSwiftFile(in: dir, relativePath: "App/Main.swift", lines: 100)
        let model = makeModel(root: dir.path, modules: [
            Module(id: .project("App"), origin: .project, kind: .application, sources: [SourceFile(path: appFile, language: .swift)]),
        ])
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let output = ThirdPartySourceRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))
        #expect(output.findings.isEmpty)
    }

    // MARK: - build/always-run-script

    @Test func alwaysRunScriptGroupsByNameAndSkipsValidOrInstallOnlyScripts() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let f1 = try writeSwiftFile(in: dir, relativePath: "App/A.swift", lines: 20)
        let f2 = try writeSwiftFile(in: dir, relativePath: "Ext/B.swift", lines: 20)

        let badScript = ScriptPhase(name: "Lint", script: "swiftlint", basedOnDependencyAnalysis: false)
        let goodScript = ScriptPhase(name: "Codegen", script: "gen", inputPaths: ["in.txt"], outputPaths: ["out.swift"], basedOnDependencyAnalysis: true)
        let installOnly = ScriptPhase(name: "Upload dSYM", script: "upload", basedOnDependencyAnalysis: false, runOnlyForDeploymentPostprocessing: true)

        let appID = ModuleID.project("App")
        let extID = ModuleID.project("Ext")
        let model = makeModel(
            root: dir.path,
            modules: [
                Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: f1, language: .swift)], dependencies: [ModuleDependency(module: extID)], scriptPhases: [badScript, goodScript, installOnly]),
                Module(id: extID, origin: .project, kind: .appExtension, sources: [SourceFile(path: f2, language: .swift)], scriptPhases: [badScript]),
            ]
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let output = AlwaysRunScriptRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))

        #expect(output.findings.count == 1)
        #expect(output.findings[0].severity == .error)
        #expect(output.findings[0].title.contains("2 targets"))
        #expect(output.findings[0].locations.count == 2)
        #expect(output.findings[0].notScoredReason != nil)
    }

    // MARK: - build/debug-settings

    @Test func debugSettingsFlagsSlowSettingsAndDetectsCICachingParity() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let f1 = try writeSwiftFile(in: dir, relativePath: "App/A.swift", lines: 100)

        let model = makeModel(
            root: dir.path,
            modules: [
                Module(
                    id: .project("App"),
                    origin: .project,
                    kind: .application,
                    sources: [SourceFile(path: f1, language: .swift)],
                    buildSettings: [
                        "SWIFT_COMPILATION_MODE": "wholemodule",
                        "SWIFT_OPTIMIZATION_LEVEL": "-O",
                        "ONLY_ACTIVE_ARCH": "NO",
                        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
                    ]
                ),
            ],
            ciWorkflows: CIWorkflowInfo(
                files: [".github/workflows/ci.yml"],
                commandLineSettings: ["COMPILATION_CACHE_ENABLE_CACHING": "YES"]
            )
        )

        let debugSummary = ScopeSummary(model: model, scope: try model.scope(scheme: "App", configuration: "Debug"))
        let debugOutput = DebugSettingsRule().run(context: RuleContext(model: model, summary: debugSummary, config: .defaultConfig))
        #expect(debugOutput.findings.contains { $0.id == "build/debug-settings::swift-compilation-mode" && $0.severity == .error })
        #expect(debugOutput.findings.contains { $0.id == "build/debug-settings::swift-optimization-level" && $0.severity == .error })
        #expect(debugOutput.findings.contains { $0.id == "build/debug-settings::only-active-arch" && $0.severity == .error })
        #expect(debugOutput.findings.contains { $0.id == "build/debug-settings::debug-information-format" && $0.severity == .error })
        let cacheFinding = try #require(debugOutput.findings.first { $0.id == "build/debug-settings::compilation-cache-enable-caching" })
        #expect(cacheFinding.severity == .warn)
        #expect(cacheFinding.message.contains("CI workflows already pass COMPILATION_CACHE_ENABLE_CACHING=YES"))

        // Release builds must NOT trigger Debug setting errors.
        let releaseSummary = ScopeSummary(model: model, scope: try model.scope(scheme: "App", configuration: "Release"))
        let releaseOutput = DebugSettingsRule().run(context: RuleContext(model: model, summary: releaseSummary, config: .defaultConfig))
        #expect(releaseOutput.findings.isEmpty)
    }

    @Test func debugSettingsCleanWhenFastAndCached() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let f1 = try writeSwiftFile(in: dir, relativePath: "App/A.swift", lines: 100)
        let model = makeModel(
            root: dir.path,
            modules: [
                Module(
                    id: .project("App"),
                    origin: .project,
                    kind: .application,
                    sources: [SourceFile(path: f1, language: .swift)],
                    buildSettings: [
                        "SWIFT_COMPILATION_MODE": "incremental",
                        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
                        "GCC_OPTIMIZATION_LEVEL": "0",
                        "ONLY_ACTIVE_ARCH": "YES",
                        "DEBUG_INFORMATION_FORMAT": "dwarf",
                        "COMPILATION_CACHE_ENABLE_CACHING": "YES",
                    ]
                ),
            ]
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App", configuration: "Debug"))
        let output = DebugSettingsRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))
        #expect(output.findings.isEmpty)
    }

    // MARK: - build/duplicate-compilation

    @Test func duplicateCompilationGroupsByTargetSetAndScoresExtraShare() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shared = try writeSwiftFile(in: dir, relativePath: "Shared/Model.swift", lines: 50)
        let appOnly = try writeSwiftFile(in: dir, relativePath: "App/Main.swift", lines: 100)
        let extOnly = try writeSwiftFile(in: dir, relativePath: "Ext/Widget.swift", lines: 50)

        let appID = ModuleID.project("App")
        let extID = ModuleID.project("Widget")
        let model = makeModel(
            root: dir.path,
            modules: [
                Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: appOnly, language: .swift), SourceFile(path: shared, language: .swift)], dependencies: [ModuleDependency(module: extID)]),
                Module(id: extID, origin: .project, kind: .appExtension, sources: [SourceFile(path: extOnly, language: .swift), SourceFile(path: shared, language: .swift)]),
            ]
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let output = DuplicateCompilationRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))

        #expect(output.findings.count == 1)
        let finding = output.findings[0]
        #expect(finding.id == "build/duplicate-compilation::app-widget")
        #expect(finding.severity == .warn)
        #expect(finding.scoringInput != nil)
        #expect(abs((finding.scoringInput?.coldWorkShare ?? 0) - 0.2) < 0.001) // 50 / 250
    }

    // MARK: - build/macro-toolchain

    @Test func macroToolchainFiresOnlyWhenSwiftSyntaxIsReachable() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let appFile = try writeSwiftFile(in: dir, relativePath: "App/Main.swift", lines: 100)
        let macroFile = try writeSwiftFile(in: dir, relativePath: "MacroPkg/Plugin.swift", lines: 40)
        let syntaxFile = try writeSwiftFile(in: dir, relativePath: "SwiftSyntax/Syntax.swift", lines: 360)

        let appID = ModuleID.project("App")
        let macroID = ModuleID(package: "my-macros", name: "MyMacrosPlugin")
        let syntaxID = ModuleID(package: "swift-syntax", name: "SwiftSyntax")

        let model = makeModel(
            root: dir.path,
            modules: [
                Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: appFile, language: .swift)], dependencies: [ModuleDependency(module: macroID)]),
                Module(id: macroID, origin: .remotePackage, kind: .macro, sources: [SourceFile(path: macroFile, language: .swift)], dependencies: [ModuleDependency(module: syntaxID)]),
                Module(id: syntaxID, origin: .remotePackage, kind: .library, sources: [SourceFile(path: syntaxFile, language: .swift)]),
            ],
            packages: [
                PackageRecord(identity: "swift-syntax", name: "swift-syntax", origin: .remotePackage, directory: dir.path, pin: PackagePin(identity: "swift-syntax", location: nil, version: "600.0.1", revision: nil, branch: nil), isApproximate: false),
            ]
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let output = MacroToolchainRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))

        #expect(output.findings.count == 1)
        #expect(output.findings[0].id == "build/macro-toolchain::swift-syntax")
        #expect(output.findings[0].confidence == .medium)
        #expect(output.findings[0].message.contains("my-macros"))
        #expect(output.findings[0].scoringInput?.confidenceFactor == 0.5)
    }

    // MARK: - build/generated-code

    @Test func generatedCodeDetectsSuffixAndHeaderMarkers() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pbFile = try writeSwiftFile(in: dir, relativePath: "Schema/Models.pb.swift", lines: 3000)
        let headerFile = try writeSwiftFile(in: dir, relativePath: "Schema/Assets.swift", lines: 2500, header: "// Generated by SwiftGen — DO NOT EDIT")
        let handWritten = try writeSwiftFile(in: dir, relativePath: "App/HandWritten.swift", lines: 200)

        let model = makeModel(root: dir.path, modules: [
            Module(id: .project("App"), origin: .project, kind: .application, sources: [
                SourceFile(path: pbFile, language: .swift),
                SourceFile(path: headerFile, language: .swift),
                SourceFile(path: handWritten, language: .swift),
            ]),
        ])
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let output = GeneratedCodeRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))

        #expect(output.findings.count == 1)
        #expect(output.findings[0].fileContext == .generated)
        #expect(output.findings[0].scoringInput == nil)
        #expect(output.findings[0].notScoredReason != nil)
    }

    // MARK: - build/oversized-module

    @Test func oversizedModuleFlagsLargeHandWrittenAndSkipsMostlyGenerated() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let bigHand = try writeSwiftFile(in: dir, relativePath: "Big/Big.swift", lines: 2500)
        let smallHand = try writeSwiftFile(in: dir, relativePath: "Small/Small.swift", lines: 500)
        let genFile = try writeSwiftFile(in: dir, relativePath: "Gen/API.graphql.swift", lines: 6000)

        let bigID = ModuleID.project("BigFeature")
        let smallID = ModuleID(package: "Small", name: "Small")
        let genID = ModuleID(package: "Schema", name: "Schema")

        let model = makeModel(root: dir.path, modules: [
            Module(id: bigID, origin: .project, kind: .application, sources: [SourceFile(path: bigHand, language: .swift)], dependencies: [ModuleDependency(module: smallID), ModuleDependency(module: genID)]),
            Module(id: smallID, origin: .localPackage, kind: .library, sources: [SourceFile(path: smallHand, language: .swift)]),
            Module(id: genID, origin: .localPackage, kind: .library, sources: [SourceFile(path: genFile, language: .swift)]),
        ])
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let output = OversizedModuleRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))

        #expect(output.findings.count == 1)
        #expect(output.findings[0].target == "BigFeature")
        #expect(output.findings[0].notScoredReason != nil)
        #expect(!output.findings.contains { $0.target == "Schema" })
    }

    // MARK: - build/rebuild-fanout

    @Test func rebuildFanoutRanksByChurnTimesDownstreamAndSkipsWithoutGit() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let coreFile = try writeSwiftFile(in: dir, relativePath: "Core/Core.swift", lines: 50)
        let appFile = try writeSwiftFile(in: dir, relativePath: "App/App.swift", lines: 1000)

        let appID = ModuleID.project("App")
        let coreID = ModuleID(package: "Core", name: "Core")
        let model = makeModel(root: dir.path, modules: [
            Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: appFile, language: .swift)], dependencies: [ModuleDependency(module: coreID)]),
            Module(id: coreID, origin: .localPackage, kind: .library, sources: [SourceFile(path: coreFile, language: .swift)]),
        ])
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))

        // Without git history -> skipped cleanly.
        let skipped = RebuildFanoutRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig, gitHistory: nil))
        #expect(skipped.findings.isEmpty)
        #expect(skipped.skippedReason != nil)

        // With git history -> fires for Core (3 commits × 1000 downstream lines).
        let history = GitHistory(commits: [
            ["Core/Core.swift"],
            ["Core/Core.swift", "App/App.swift"],
            ["Core/Core.swift"],
        ])
        let fired = RebuildFanoutRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig, gitHistory: history))
        #expect(fired.skippedReason == nil)
        #expect(fired.findings.count == 1)
        #expect(fired.findings[0].target == "Core")
        #expect(fired.findings[0].message.contains("3 commits"))
    }

    // MARK: - build/dependency-chain

    @Test func dependencyChainDetectsDeepChainAndHandlesCyclesSafely() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fA = try writeSwiftFile(in: dir, relativePath: "A.swift", lines: 100)
        let fB = try writeSwiftFile(in: dir, relativePath: "B.swift", lines: 100)
        let fC = try writeSwiftFile(in: dir, relativePath: "C.swift", lines: 100)
        let fD = try writeSwiftFile(in: dir, relativePath: "D.swift", lines: 100)

        let idA = ModuleID.project("A")
        let idB = ModuleID(package: "P", name: "B")
        let idC = ModuleID(package: "P", name: "C")
        let idD = ModuleID(package: "P", name: "D")

        // Include a cycle D -> B to ensure cycle-safe DFS terminates.
        let model = makeModel(root: dir.path, modules: [
            Module(id: idA, origin: .project, kind: .application, sources: [SourceFile(path: fA, language: .swift)], dependencies: [ModuleDependency(module: idB)]),
            Module(id: idB, origin: .localPackage, kind: .library, sources: [SourceFile(path: fB, language: .swift)], dependencies: [ModuleDependency(module: idC)]),
            Module(id: idC, origin: .localPackage, kind: .library, sources: [SourceFile(path: fC, language: .swift)], dependencies: [ModuleDependency(module: idD)]),
            Module(id: idD, origin: .localPackage, kind: .library, sources: [SourceFile(path: fD, language: .swift)], dependencies: [ModuleDependency(module: idB)]),
        ])
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let output = DependencyChainRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))

        #expect(output.findings.count == 1)
        #expect(output.findings[0].title.contains("depth 4"))
        #expect(output.findings[0].notScoredReason != nil)
    }

    // MARK: - CIWorkflowReader

    @Test func ciWorkflowReaderExtractsFlagsSettingsAndXcodeVersions() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let workflowsDir = dir.appendingPathComponent(".github/workflows")
        try FileManager.default.createDirectory(at: workflowsDir, withIntermediateDirectories: true)
        let yaml = """
        name: CI
        jobs:
          ios:
            runs-on: macos-26
            steps:
              - run: sudo xcode-select -s /Applications/Xcode_26.2.app
              - run: xcodebuild -scheme Harbor -onlyUsePackageVersionsFromResolvedFile -clonedSourcePackagesDirPath .spm COMPILATION_CACHE_ENABLE_CACHING=YES build
        """
        try yaml.write(to: workflowsDir.appendingPathComponent("ios.yml"), atomically: true, encoding: .utf8)

        let info = CIWorkflowReader.read(root: dir.path)
        #expect(info.files == [".github/workflows/ios.yml"])
        #expect(info.xcodebuildFlags.contains("-onlyUsePackageVersionsFromResolvedFile"))
        #expect(info.xcodebuildFlags.contains("-clonedSourcePackagesDirPath"))
        #expect(info.commandLineSettings["COMPILATION_CACHE_ENABLE_CACHING"] == "YES")
        #expect(info.xcodeVersions.contains("26.2"))
    }
}
