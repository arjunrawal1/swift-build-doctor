import Foundation
import Testing
import TestSupport
@testable import DoctorCore

/// The `sample-app` fixture read through its XcodeGen spec.
@Suite struct SampleAppModelTests {
    static let model = try! ModelLoader.load(TestEnvironment.options(fixture: "sample-app"))
    private var model: BuildModel { Self.model }

    private func summary(_ scheme: String) throws -> ScopeSummary {
        ScopeSummary(model: model, scope: try model.scope(scheme: scheme))
    }

    private func sources(_ id: ModuleID) -> [String] {
        (model.modules[id]?.sources ?? []).map { model.displayPath($0.path) }
    }

    @Test func project() {
        #expect(model.project.kind == .xcodegen)
        #expect(model.project.name == "Sample")
        #expect(model.project.files.map(model.displayPath) == ["project.yml", "xcodegen/base.yml"])
        #expect(model.schemes.map(\.name) == ["Everything", "Sample"])
        #expect(model.diagnostics.isEmpty)
        #expect(model.missingPackages.isEmpty)
    }

    @Test func schemeBuildsOnlyWhatRuns() throws {
        // SampleTests is in the scheme for testing only, so a build leaves it out.
        #expect(try model.scheme(named: "Sample").targets == [.project("Sample")])
        #expect(try model.scheme(named: "Everything").targets == [.project("Lint"), .project("Sample"), .project("SampleLite")])
    }

    @Test func targetNameStandsForAScheme() throws {
        let scheme = try model.scheme(named: "SampleKit")
        #expect(scheme.isImplicit)
        #expect(try model.scope(scheme: "SampleKit").modules == [.project("SampleKit"), ModuleID(package: "tiny-log", name: "TinyLog")])
    }

    @Test func unknownSchemeListsTheChoices() {
        #expect(throws: DoctorError("There is no scheme named \"Nope\". Available: Everything, Sample.")) {
            try model.scope(scheme: "Nope")
        }
    }

    @Test func projectTargets() {
        #expect(sources(.project("Sample")) == [
            "App/SampleApp.swift", "App/Screens/DetailScreen.swift", "App/Screens/HomeScreen.swift",
            "Shared/FullOnly.swift", "Shared/Session.swift",
        ])
        #expect(sources(.project("SampleLite")) == ["Lite/LiteApp.swift", "Shared/Session.swift"])
        #expect(sources(.project("SampleKit")) == ["Kit/Kit.swift", "Kit/Legacy.m"])
        #expect(model.modules[.project("Sample")]?.kind == .application)
        #expect(model.modules[.project("SampleKit")]?.kind == .framework)
        #expect(model.modules[.project("SampleWidgets")]?.kind == .appExtension)
        #expect(model.modules[.project("SampleTests")]?.kind == .tests)
        #expect(model.modules[.project("Lint")]?.kind == .aggregate)
        #expect(model.modules[.project("Sample")]?.platform == "ios")
    }

    @Test func projectTargetDependencies() {
        let dependencies = model.modules[.project("Sample")]?.dependencies.map(\.module.description)
        #expect(dependencies == [
            "project:SampleKit", "project:SampleWidgets", "featurekit:Home", "featurekit:Settings", "orbit-http:OrbitHTTP",
        ])
    }

    @Test func packageTargetsFollowTheManifest() {
        // Excluded directories and declared resources are not compiled.
        #expect(sources(ModuleID(package: "corekit", name: "CoreKit")) == [
            "Packages/CoreKit/Sources/CoreKit/Core.swift", "Packages/CoreKit/Sources/CoreKit/Models/Model.swift",
        ])
        #expect(sources(ModuleID(package: "corekit", name: "CoreKitC")) == ["Packages/CoreKit/Sources/CoreKitC/corekit.c"])
        // `sources:` limits the target to the listed paths.
        #expect(sources(ModuleID(package: "tiny-log", name: "TinyLog")) == [
            "SourcePackages/checkouts/tiny-log/Log/Core/Sink.swift", "SourcePackages/checkouts/tiny-log/Log/Log.swift",
        ])
        #expect(model.modules[ModuleID(package: "orbit-http", name: "OrbitCrypto")]?.kind == .binary)
        #expect(sources(ModuleID(package: "orbit-http", name: "OrbitCrypto")).isEmpty)
        // Test targets of packages are not part of the model.
        #expect(model.modules[ModuleID(package: "corekit", name: "CoreKitTests")] == nil)
    }

    @Test func targetsComputedByTheManifestAreFound() throws {
        try #require(TestEnvironment.swiftPath != nil, "These tests need a Swift toolchain to evaluate manifests.")
        #expect(sources(ModuleID(package: "featurekit", name: "Home")) == [
            "Packages/FeatureKit/Features/Home/Home.swift", "Packages/FeatureKit/Features/Home/HomeModel.swift",
        ])
        #expect(model.packages.allSatisfy { !$0.isApproximate })
    }

    @Test func packages() {
        #expect(model.packages.map(\.identity) == ["corekit", "featurekit", "mac-only", "orbit-http", "tiny-log"])
        #expect(model.packages.map(\.origin) == [.localPackage, .localPackage, .remotePackage, .remotePackage, .remotePackage])
        #expect(model.packages.map { $0.pin?.version } == [nil, nil, "1.2.0", "2.1.3", "1.0.4"])
        #expect(model.pins.map(\.identity) == ["mac-only", "orbit-http", "tiny-log", "unused-package"])
    }

    @Test func scopeFollowsPlatformConditions() throws {
        let scope = try model.scope(scheme: "Sample")
        #expect(scope.modules.map(\.description) == [
            "project:Sample", "project:SampleKit", "project:SampleWidgets",
            "corekit:CoreKit", "corekit:CoreKitC",
            "featurekit:FeatureSupport", "featurekit:Home", "featurekit:Settings",
            "orbit-http:OrbitCore", "orbit-http:OrbitCrypto", "orbit-http:OrbitHTTP",
            "tiny-log:TinyLog",
        ])
        // FeatureKit depends on MacOnly only when building for macOS, and the app is for iOS.
        #expect(!scope.modules.contains(ModuleID(package: "mac-only", name: "MacOnly")))
    }

    @Test func summaryCounts() throws {
        let summary = try summary("Sample")
        #expect(summary.totals == SourceStatistics(swiftFiles: 18, swiftLines: 608, cFamilyFiles: 2))
        #expect(summary.byOrigin[.project] == SourceStatistics(swiftFiles: 7, swiftLines: 119, cFamilyFiles: 1))
        #expect(summary.byOrigin[.localPackage] == SourceStatistics(swiftFiles: 6, swiftLines: 151, cFamilyFiles: 1))
        #expect(summary.byOrigin[.remotePackage] == SourceStatistics(swiftFiles: 5, swiftLines: 338, cFamilyFiles: 0))
        #expect(summary.uniqueSwiftFiles == 18)
        #expect(summary.filesInSeveralModules == 0)
        #expect(summary.unresolvedDependencies.isEmpty)
        #expect(summary.missingPackages.isEmpty)
        #expect(abs(summary.thirdPartyShareOfSwiftLines - 338.0 / 608.0) < 0.000_001)
    }

    @Test func fileInTwoTargetsCountsTwice() throws {
        let summary = try summary("Everything")
        // Shared/Session.swift is compiled by Sample and by SampleLite.
        #expect(summary.totals.swiftFiles == 20)
        #expect(summary.uniqueSwiftFiles == 19)
        #expect(summary.filesInSeveralModules == 1)
        #expect(summary.modules.contains { $0.id == .project("Lint") && $0.kind == .aggregate })
    }

    @Test func loadingTwiceGivesTheSameModel() throws {
        let again = try ModelLoader.load(TestEnvironment.options(fixture: "sample-app"))
        let first = ModelListing.json(model: model, summary: try summary("Everything"), toolVersion: "test").serialized()
        let second = ModelListing.json(model: again, summary: ScopeSummary(model: again, scope: try again.scope(scheme: "Everything")), toolVersion: "test").serialized()
        #expect(first == second)
    }
}

/// The same fixture read through the `.xcodeproj` that XcodeGen writes for the spec.
@Suite struct SampleAppXcodeProjectTests {
    static let fromSpec = try! ModelLoader.load(TestEnvironment.options(fixture: "sample-app"))
    static let fromProject = try! ModelLoader.load(TestEnvironment.options(fixture: "sample-app", project: "Sample.xcodeproj"))
    private var fromSpec: BuildModel { Self.fromSpec }
    private var fromProject: BuildModel { Self.fromProject }

    @Test func project() {
        #expect(fromProject.project.kind == .xcodeproj)
        #expect(fromProject.project.name == "Sample")
        #expect(fromProject.project.files.map(fromProject.displayPath) == ["Sample.xcodeproj/project.pbxproj"])
    }

    @Test func bothLoadersAgree() throws {
        #expect(fromProject.schemes.map(\.name) == fromSpec.schemes.map(\.name))
        #expect(fromProject.modules.keys.sorted() == fromSpec.modules.keys.sorted())
        for (id, module) in fromSpec.modules {
            let other = try #require(fromProject.modules[id])
            #expect(other.sources == module.sources, "sources of \(id)")
            #expect(other.dependencies == module.dependencies, "dependencies of \(id)")
            #expect(other.kind == module.kind, "kind of \(id)")
            #expect(other.platform == module.platform, "platform of \(id)")
        }
        for scheme in fromSpec.schemes {
            #expect(try fromProject.scope(scheme: scheme.name).modules == fromSpec.scope(scheme: scheme.name).modules)
        }
    }
}

@Suite struct SynchronizedFoldersTests {
    static let model = try! ModelLoader.load(TestEnvironment.options(fixture: "synchronized-folders"))
    private var model: BuildModel { Self.model }

    private func sources(_ name: String) -> [String] {
        (model.modules[.project(name)]?.sources ?? []).map { model.displayPath($0.path) }
    }

    @Test func ownerCompilesTheFolderExceptItsExceptions() {
        #expect(sources("Notes") == ["Notes/Editor/EditorView.swift", "Notes/NotesApp.swift", "Notes/Shared/Model.swift"])
    }

    @Test func otherTargetCompilesOnlyItsExceptions() {
        #expect(sources("NotesWidget") == ["Notes/Shared/Model.swift", "Widget/NotesWidget.swift"])
    }

    @Test func packageInsideASynchronizedFolderIsFound() throws {
        #expect(model.packages.map(\.identity) == ["noteskit"])
        #expect(model.packages.first?.origin == .localPackage)
        #expect(try model.scope(scheme: "Notes").modules == [.project("Notes"), .project("NotesWidget"), ModuleID(package: "noteskit", name: "NotesKit")])
    }

    @Test func targetsStandInForSchemes() {
        #expect(model.schemes.isEmpty)
        #expect(model.schemeNames == ["Notes", "NotesWidget"])
    }
}

/// Situations built in a temporary directory.
@Suite struct ModelLoaderEdgeCaseTests {
    /// A copy of `sample-app` that can be changed.
    private func copyOfSampleApp() throws -> TemporaryDirectory {
        let directory = try TemporaryDirectory()
        let destination = directory.url.appendingPathComponent("repo")
        try FileManager.default.copyItem(at: Fixtures.project("sample-app"), to: destination)
        return directory
    }

    @Test func remotePackageWithoutSourcesIsReported() throws {
        let directory = try copyOfSampleApp()
        let root = directory.url.path + "/repo"
        try FileManager.default.removeItem(atPath: "\(root)/SourcePackages/checkouts/tiny-log")

        let model = try ModelLoader.load(TestEnvironment.options(root: root))
        #expect(model.missingPackages == ["tiny-log"])
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "Sample"))
        #expect(summary.missingPackages == ["tiny-log"])
        #expect(Set(summary.unresolvedDependencies.map(\.module.description)) == ["project:SampleKit", "corekit:CoreKit", "orbit-http:OrbitHTTP"])
        #expect(summary.unresolvedDependencies.allSatisfy { $0.dependency == UnresolvedDependency(name: "TinyLog", package: "tiny-log") })
        #expect(ScopeReport.notes(model: model, summary: summary) == [
            "1 package this scheme uses has no sources on disk and is not counted: tiny-log. Pass --checkouts or --fetch.",
        ])
    }

    @Test func explicitCheckoutsDirectory() throws {
        let directory = try copyOfSampleApp()
        let root = directory.url.path + "/repo"
        try FileManager.default.moveItem(atPath: "\(root)/SourcePackages/checkouts", toPath: directory.url.path + "/elsewhere")

        let without = try ModelLoader.load(TestEnvironment.options(root: root))
        // mac-only is needed only for macOS, so it is missing from the model but not from
        // the build of an iOS scheme.
        #expect(without.missingPackages == ["mac-only", "orbit-http", "tiny-log"])
        #expect(ScopeSummary(model: without, scope: try without.scope(scheme: "Sample")).missingPackages == ["orbit-http", "tiny-log"])

        var options = TestEnvironment.options(root: root)
        options.checkouts = directory.url.path + "/elsewhere"
        let with = try ModelLoader.load(options)
        #expect(with.missingPackages.isEmpty)
        #expect(with.packages.filter { $0.origin == .remotePackage }.map(\.identity) == ["mac-only", "orbit-http", "tiny-log"])

        options.checkouts = directory.url.path + "/nowhere"
        #expect(throws: DoctorError.self) { try ModelLoader.load(options) }
    }

    @Test func packageThatIsNotPinnedIsNotExpected() throws {
        let directory = try copyOfSampleApp()
        let root = directory.url.path + "/repo"
        // mac-only is used on macOS only. If the resolved file does not pin it, it was never
        // resolved, and its absence is not a problem.
        try FileManager.default.removeItem(atPath: "\(root)/SourcePackages/checkouts/mac-only")
        let resolved = "\(root)/Sample.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        var text = try String(contentsOfFile: resolved, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"identity\" : \"mac-only\"", with: "\"identity\" : \"renamed-away\"")
        try text.write(toFile: resolved, atomically: true, encoding: .utf8)

        let model = try ModelLoader.load(TestEnvironment.options(root: root))
        #expect(model.missingPackages.isEmpty)
        #expect(model.modules[ModuleID(package: "featurekit", name: "Home")]?.unresolvedDependencies == [])
    }

    @Test func withoutAToolchainManifestsAreApproximate() throws {
        var options = TestEnvironment.options(fixture: "sample-app")
        options.withoutToolchain = true
        let model = try ModelLoader.load(options)
        #expect(model.packages.allSatisfy { $0.isApproximate })
        // CoreKit's manifest is a literal and is read in full; FeatureKit computes its targets.
        #expect(model.modules[ModuleID(package: "corekit", name: "CoreKit")]?.sources.count == 2)
        #expect(model.modules[ModuleID(package: "featurekit", name: "Home")] == nil)
        #expect(model.diagnostics.contains { $0.message.hasPrefix("No Swift toolchain was found") })
    }

    @Test func missingSourcePathIsLeftOut() throws {
        let directory = try TemporaryDirectory()
        try directory.write("let a = 1\n", to: "App/A.swift")
        try directory.write("""
        name: Partial
        targets:
          App:
            type: application
            platform: iOS
            sources:
              - path: App
              - path: Generated
        """, to: "project.yml")
        let model = try ModelLoader.load(TestEnvironment.options(root: directory.url.path))
        #expect(model.modules[.project("App")]?.sources.map { model.displayPath($0.path) } == ["App/A.swift"])
        #expect(model.diagnostics == [Diagnostic("Target App lists the source path Generated, which does not exist. It is left out.")])
    }

    @Test func missingScriptFileAndTestPlanDoNotStopTheAnalysis() throws {
        let directory = try TemporaryDirectory()
        try directory.write("let a = 1\n", to: "App/A.swift")
        try directory.write("""
        name: Partial
        targets:
          App:
            type: application
            platform: iOS
            sources: [App]
            preBuildScripts:
              - path: scripts/generate.sh
                name: Generate
        aggregateTargets:
          Lint:
            buildScripts:
              - path: scripts/lint.sh
        schemes:
          All:
            build:
              targets:
                App: all
                Lint: all
            test:
              testPlans:
                - path: Missing.xctestplan
        """, to: "project.yml")
        let model = try ModelLoader.load(TestEnvironment.options(root: directory.url.path))
        #expect(try model.scope(scheme: "All").modules == [.project("App"), .project("Lint")])
        #expect(model.diagnostics.map(\.message) == [
            "Target App runs the script file scripts/generate.sh, which does not exist.",
            "Target Lint runs the script file scripts/lint.sh, which does not exist.",
        ])
    }

    @Test func invalidSpecIsAnErrorNotACrash() throws {
        let directory = try TemporaryDirectory()
        try directory.write("""
        name: Broken
        targets:
          App:
            type: application
            platform: iOS
            dependencies:
              - target: Nowhere
        """, to: "project.yml")
        #expect(throws: DoctorError.self) {
            try ModelLoader.load(TestEnvironment.options(root: directory.url.path))
        }
    }

    @Test func traitConditionsFollowTheDefaults() throws {
        try #require(TestEnvironment.swiftPath != nil, "This test needs a Swift toolchain to evaluate manifests.")
        let directory = try TemporaryDirectory()
        try directory.write("""
        name: Traits
        packages:
          Lib:
            path: Lib
        targets:
          App:
            type: application
            platform: iOS
            dependencies:
              - package: Lib
        """, to: "project.yml")
        try directory.write("""
        // swift-tools-version:6.1
        import PackageDescription

        let package = Package(
            name: "Lib",
            products: [.library(name: "Lib", targets: ["Lib"])],
            traits: [
                .default(enabledTraits: ["On"]),
                "On",
                "Off",
            ],
            targets: [
                .target(name: "Lib", dependencies: [
                    .target(name: "WhenOn", condition: .when(traits: ["On"])),
                    .target(name: "WhenOff", condition: .when(traits: ["Off"])),
                ]),
                .target(name: "WhenOn"),
                .target(name: "WhenOff"),
            ]
        )
        """, to: "Lib/Package.swift")
        for name in ["Lib", "WhenOn", "WhenOff"] {
            try directory.write("let value = 1\n", to: "Lib/Sources/\(name)/File.swift")
        }
        let model = try ModelLoader.load(TestEnvironment.options(root: directory.url.path))
        #expect(try model.scope(scheme: "App").modules.map(\.description) == ["project:App", "lib:Lib", "lib:WhenOn"])
    }

    @Test func manifestThatDoesNotEvaluateIsReported() throws {
        try #require(TestEnvironment.swiftPath != nil, "This test needs a Swift toolchain to evaluate manifests.")
        let directory = try TemporaryDirectory()
        try directory.write("""
        name: Bad
        packages:
          Lib:
            path: Lib
        targets:
          App:
            type: application
            platform: iOS
            dependencies:
              - package: Lib
        """, to: "project.yml")
        try directory.write("// swift-tools-version:5.9\nthis is not Swift\n", to: "Lib/Package.swift")
        let model = try ModelLoader.load(TestEnvironment.options(root: directory.url.path))
        #expect(model.packages.isEmpty)
        #expect(model.diagnostics.count == 1)
        #expect(model.diagnostics.first?.message.hasPrefix("Could not evaluate") == true)
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        #expect(summary.unresolvedDependencies.map(\.dependency) == [UnresolvedDependency(name: "Lib", package: "lib")])
    }

    @Test func nestedPathPackagesInsideARemoteCheckoutAreRemote() throws {
        let model = try ModelLoader.load(TestEnvironment.options(fixture: "nested-checkout-package"))
        #expect(model.diagnostics.isEmpty)
        #expect(model.packages.map(\.identity) == ["metric-kit", "metricsupport", "metrictestsupport"])
        #expect(model.packages.allSatisfy { $0.origin == .remotePackage })

        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        #expect(summary.modules.map(\.id.description) == [
            "project:App", "metric-kit:MetricKit", "metricsupport:MetricSupport",
        ])
        #expect(summary.modules.first { $0.id == ModuleID(package: "metricsupport", name: "MetricSupport") }?.origin == .remotePackage)
        #expect(summary.byOrigin[.localPackage] == nil)
        #expect(summary.byOrigin[.remotePackage] == SourceStatistics(swiftFiles: 2, swiftLines: 12, cFamilyFiles: 0))
        #expect(summary.packages.map(\.identity) == ["metric-kit", "metricsupport"])
        #expect(summary.packages.allSatisfy { $0.origin == .remotePackage })
    }

    @Test func evaluatingAManifestLeavesThePackageUntouched() throws {
        try #require(TestEnvironment.swiftPath != nil, "This test needs a Swift toolchain to evaluate manifests.")
        let directory = try TemporaryDirectory()
        try directory.write("""
        // swift-tools-version:5.9
        import PackageDescription
        let package = Package(name: "Clean", targets: [.target(name: "Clean")])
        """, to: "Package.swift")
        // No cache, so that the manifest is evaluated here.
        let loader = ManifestLoader(swiftPath: TestEnvironment.swiftPath, cacheDirectory: nil)
        #expect(try loader.load(packageDirectory: directory.url.path).name == "Clean")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.url.path) == ["Package.swift"])
    }

    @Test func evaluatingAManifestLeavesGitIndexUntouched() throws {
        let swiftPath = try #require(TestEnvironment.swiftPath, "This test needs a Swift toolchain to evaluate manifests.")
        let gitPath = try #require(Subprocess.find("git"), "This test needs git.")
        let directory = try TemporaryDirectory()
        try directory.write("""
        // swift-tools-version:5.9
        import PackageDescription
        let package = Package(name: "CleanGit", targets: [.target(name: "CleanGit")])
        """, to: "Package.swift")
        try directory.write("let value = 1\n", to: "Sources/CleanGit/Value.swift")

        let root = directory.url.path
        #expect(try Subprocess.run(gitPath, ["init", "-q"], workingDirectory: root).succeeded)
        #expect(try Subprocess.run(gitPath, ["add", "."], workingDirectory: root).succeeded)
        #expect(try Subprocess.run(
            gitPath,
            ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "init"],
            workingDirectory: root
        ).succeeded)

        // Advance Package.swift's mtime so a normal git status would want to refresh .git/index.
        let future = Date().addingTimeInterval(2)
        try FileManager.default.setAttributes([.modificationDate: future], ofItemAtPath: "\(root)/Package.swift")

        let indexPath = "\(root)/.git/index"
        let before = try FileManager.default.attributesOfItem(atPath: indexPath)

        let loader = ManifestLoader(swiftPath: swiftPath, cacheDirectory: nil)
        #expect(try loader.load(packageDirectory: root).name == "CleanGit")

        let after = try FileManager.default.attributesOfItem(atPath: indexPath)
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
        #expect(after[.systemFileNumber] as? NSNumber == before[.systemFileNumber] as? NSNumber)
    }
}
