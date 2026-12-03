import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct M5CorpusFixesTests {
    private func makeTempDir(_ tag: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-m5-\(tag)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func runRule(_ rule: any SourceRule, on source: String, displayPath: String = "Sources/App/Sample.swift") -> [Finding] {
        SourceAnalyzer.analyzeSnippet(source, displayPath: displayPath, rules: [rule]).findings
    }

    // MARK: - Fix 1: correctness/observed-object-inline-init

    @Test func observedObjectInlineInitIgnoresSingletonPropertiesAndFlagsFactoryCalls() {
        let safe = """
        import SwiftUI
        struct HomeView: View {
            @ObservedObject var env = AppEnvironment.current
            @ObservedObject var store = SharedStore.shared
            @ObservedObject var injected: FeedViewModel
            var body: some View { Text("Home") }
        }
        """
        let bad = """
        import SwiftUI
        struct HomeView: View {
            @ObservedObject var vm = FeedViewModel()
            @ObservedObject var built = FeedViewModel.makeDefault()
            var body: some View { Text("Home") }
        }
        """
        #expect(runRule(ObservedObjectInlineInitRule(), on: safe).isEmpty)
        #expect(runRule(ObservedObjectInlineInitRule(), on: bad).count == 2)
    }

    // MARK: - Fix 2: security/hardcoded-secret

    @Test func hardcodedSecretSkipsReverseDNSSnakeCaseAndTemplatesWhileCatchingRealKeys() {
        let publicClientSDK = "appl_" + "AbCdEfGhIjKlMnOpQrStUvWx"
        let safe = """
        let keychainPasswordKey = "org.example.app.password"
        let oauthToken = "com.example.AppEnvironment.oauthToken"
        let privateKey = "notifications_private_key"
        let accessToken = "api_access_token"
        let secret = "demo_secret_x_value"
        let sdkKey = "\(publicClientSDK)"
        """
        let templateFileContent = """
        let clientSecret = "x9K2mPq7R4tV8wZ1bN6cJ3fH5gL0dS2q"
        """
        let fakeStripeSecret = "sk_" + "live_51H8x9Kq2mNpQ7rStUvWxYz"
        let fakeAWS = "AKIA" + "IOSFODNN7REALKEY"
        let bad = """
        let stripeKey = "\(fakeStripeSecret)"
        let awsKey = "\(fakeAWS)"
        let clientSecret = "x9K2mPq7R4tV8wZ1bN6cJ3fH5gL0dS2q"
        """

        #expect(runRule(HardcodedSecretRule(), on: safe).isEmpty)
        #expect(runRule(HardcodedSecretRule(), on: templateFileContent, displayPath: "Sources/ConfigTemplates.swift").isEmpty)
        #expect(runRule(HardcodedSecretRule(), on: bad).count == 3)
    }

    // MARK: - Fix 3: correctness/blocking-cooperative-thread

    @Test func blockingCooperativeThreadSkipsSynchronousGCDAndContinuationClosures() {
        let safe = """
        import Foundation
        func loadOffCooperativePool(serialQueue: DispatchQueue) async -> Int {
            serialQueue.async {
                let semaphore = DispatchSemaphore(value: 0)
                semaphore.wait()
            }
            return await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    Thread.sleep(forTimeInterval: 0.01)
                    continuation.resume(returning: 42)
                }
            }
        }
        """
        let bad = """
        import Foundation
        func blockedOnCooperativePool() async {
            let semaphore = DispatchSemaphore(value: 0)
            semaphore.wait()
        }
        """
        #expect(runRule(BlockingCooperativeThreadRule(), on: safe).isEmpty)
        #expect(runRule(BlockingCooperativeThreadRule(), on: bad).count == 1)
    }

    // MARK: - Fix 4: correctness/actor-reentrancy-stale-check

    @Test func actorReentrancyTracksEarlyExitBranchesWithoutFallthroughAwait() {
        let safeEarlyExit = """
        actor RequestCoalescer {
            var waiters: [String: Task<String, Error>] = [:]
            func fetch(_ key: String) async throws -> String {
                if let existing = waiters[key] {
                    return try await existing.value
                }
                let task = Task { try await load(key) }
                waiters[key] = task
                return try await task.value
            }
        }
        """
        let badRealReentrancy = """
        actor BalanceStore {
            var balance = 100
            func withdraw(_ amount: Int) async throws {
                guard balance >= amount else { return }
                try await authorize(amount)
                balance -= amount
            }
        }
        """
        #expect(runRule(ActorReentrancyStaleCheckRule(), on: safeEarlyExit).isEmpty)
        #expect(runRule(ActorReentrancyStaleCheckRule(), on: badRealReentrancy).count == 1)
    }

    // MARK: - Fix 5: Pure Package.swift-only repository support

    @Test func standaloneSwiftPackageRepositoryLoadsAndScoresEndToEnd() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let dir = try makeTempDir("pure-spm")
        defer { try? FileManager.default.removeItem(at: dir) }

        try """
        // swift-tools-version: 5.9
        import PackageDescription

        let package = Package(
            name: "PureLib",
            products: [
                .library(name: "PureLib", targets: ["PureLib"]),
            ],
            targets: [
                .target(name: "PureLib"),
            ]
        )
        """.write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)

        let srcDir = dir.appendingPathComponent("Sources/PureLib")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try """
        import Foundation
        public func parse(_ raw: String?) -> String {
            raw!
        }
        """.write(to: srcDir.appendingPathComponent("PureLib.swift"), atomically: true, encoding: .utf8)

        let loc = try ProjectLocator.locate(root: dir.path, explicit: nil)
        #expect(loc.kind == .swiftPackage)

        let model = try ModelLoader.load(.init(root: dir.path))
        #expect(model.project.kind == .swiftPackage)
        #expect(model.project.name == "PureLib")
        #expect(model.schemeNames == ["PureLib"])

        let report = try AnalysisEngine(registry: .default).analyze(
            model: model,
            schemes: ["PureLib"],
            configuration: "Debug",
            options: AnalysisEngine.Options(noCache: true)
        )
        let scheme = try #require(report.schemes.first)
        let score = try #require(scheme.score)
        #expect(score.pillars[.accessibility]?.applicable == false)
        #expect(report.diagnostics.contains { $0.finding.rule == "correctness/force-unwrap-production" })

        // Verify CLI works with zero flags on a pure SwiftPM directory!
        let binary = try #require(Self.findBinary())
        let cliRes = try Subprocess.run(binary, [dir.path, "--json", "--blocking", "none"], timeout: 60)
        #expect(cliRes.exitCode == 0)
        let stdout = String(decoding: cliRes.standardOutput, as: UTF8.self)
        #expect(stdout.contains(#""ok": true"#))
        #expect(stdout.contains(#""scheme": "PureLib""#))
        #expect(stdout.contains("correctness/force-unwrap-production"))
    }

    // MARK: - Fix 6: Offline UX when SwiftPM checkouts are missing

    @Test func missingRemoteCheckoutsStillScoresAllCodeQualityPillarsAndReturnsNumericScore() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let dir = try makeTempDir("offline-missing-checkouts")
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appendingPathComponent("App/Main.swift")
        try FileManager.default.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "import Foundation\nfunc f(_ x: Int?) -> Int { x! }\n".write(to: src, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let model = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [
                appID: Module(
                    id: appID,
                    origin: .project,
                    kind: .application,
                    sources: [SourceFile(path: src.path, language: .swift)],
                    unresolvedDependencies: [UnresolvedDependency(name: "RemoteSDK", package: "remote-sdk", platforms: nil)]
                ),
            ],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [],
            pins: [PackagePin(identity: "remote-sdk", location: "https://example.com/remote-sdk.git", version: "1.0.0", revision: "abc", branch: nil)],
            missingPackages: ["remote-sdk"],
            diagnostics: []
        )

        let report = try AnalysisEngine(registry: .default).analyze(
            model: model,
            schemes: ["App"],
            configuration: "Debug",
            options: AnalysisEngine.Options(noCache: true)
        )
        let scheme = try #require(report.schemes.first)
        // Must NOT omit score!
        let score = try #require(scheme.score)
        #expect(scheme.scoreOmittedReason == nil)
        #expect(report.summary.score == score.value)
        #expect(score.pillars[.correctness]?.value != nil)
        #expect(score.pillars[.build]?.value != nil)
        #expect(scheme.complete == false)
        #expect(scheme.skippedChecks.contains { $0.rule == "build/third-party-source" })
        #expect(score.warnings.contains { $0.contains("--fetch") || $0.contains("--checkouts") })
    }

    // MARK: - Fix 7: projected.after full-precision accumulation for high-count rules

    @Test func projectedAfterDoesNotDropHighCountRulesDueToPerFindingRounding() {
        // 40 findings of one warning rule on 200 production files ->
        // per-finding headline impact is < 0.05 (would round to 0.0 if rounded prematurely!),
        // yet the rule's total headline impact is substantial and MUST appear in `projected.after`.
        let manyFindings: [Finding] = (1...40).map { i in
            Finding(
                id: "Sources/File\(i).swift::10:1::correctness/force-unwrap-production::\(i)",
                rule: "correctness/force-unwrap-production",
                severity: .warn,
                category: .correctness,
                tags: ["safety"],
                scopeKind: .fileLevel,
                fileContext: .production,
                filePath: "Sources/File\(i).swift",
                line: 10,
                title: "Force unwrap",
                message: "Force unwrap",
                help: "Unwrap safely",
                confidence: .high,
                fix: FindingFix(kind: "safe-unwrap", summary: "Unwrap safely")
            )
        }

        let result = HealthScorer.score(
            findings: manyFindings,
            input: HealthScorer.Input(
                activePillars: Pillar.allCases,
                applicablePillars: Set(Pillar.allCases),
                productionSwiftFiles: 200
            )
        )
        #expect(result.score.value < 100)
        let projected = try? #require(result.score.projected)
        #expect(projected != nil)
        #expect(projected?.after == ["correctness/force-unwrap-production"])
        #expect(projected?.value == 100)
    }

    // MARK: - Fix 8: performance/geometry-reader-overuse secondary trigger

    @Test func geometryReaderUnder20LinesOutsideScrollRowsIsNotFlagged() {
        let smallWithForEach = """
        import SwiftUI
        struct SegmentedBar: View {
            let tabs = ["A", "B", "C"]
            var body: some View {
                GeometryReader { proxy in
                    HStack {
                        ForEach(tabs, id: \\.self) { tab in
                            Text(tab).frame(width: proxy.size.width / 3)
                        }
                    }
                }
                .frame(height: 36)
            }
        }
        """
        #expect(runRule(GeometryReaderOveruseRule(), on: smallWithForEach).isEmpty)
    }

    // MARK: - Fix 9: security/missing-privacy-manifest file timestamp tightening

    @Test func missingPrivacyManifestDoesNotFlagModelCreationDateProperties() {
        let modelSource = """
        import Foundation
        struct Article {
            let creationDate: Date
            let modificationDate: Date
            func describe() -> String { "\\(self.creationDate) \\(self.modificationDate)" }
        }
        """
        let actualFileTimestampAPI = """
        import Foundation
        func modified(_ url: URL) throws -> Date? {
            try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        """
        #expect(!RequiredReasonAPIDetector.detect(in: modelSource, imports: ["Foundation"]).contains(.fileTimestamp))
        #expect(RequiredReasonAPIDetector.detect(in: actualFileTimestampAPI, imports: ["Foundation"]).contains(.fileTimestamp))
    }

    // MARK: - Fix 10: performance/unthinned-loose-assets excludes *.icon/ Icon Composer bundles

    @Test func unthinnedLooseAssetsExcludesIconComposerBundles() throws {
        let dir = try makeTempDir("icon-composer")
        defer { try? FileManager.default.removeItem(at: dir) }

        let iconLayer = dir.appendingPathComponent("AppIcon.icon/Assets/layer.png")
        try FileManager.default.createDirectory(at: iconLayer.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 90_000).write(to: iconLayer)

        let appID = ModuleID.project("App")
        let model = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [appID: Module(id: appID, origin: .project, kind: .application, resources: [iconLayer.path])],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let out = UnthinnedLooseAssetsRule().run(context: RuleContext(
            model: model,
            summary: ScopeSummary(model: model, scope: try model.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(out.findings.isEmpty)
    }

    // MARK: - Fix 11: architecture/exported-import skips #if canImport(...) shims

    @Test func exportedImportSkipsCanImportPlatformShims() {
        let shim = """
        #if canImport(FoundationNetworking)
        @_exported import FoundationNetworking
        #endif
        """
        let direct = """
        @_exported import CoreKit
        """
        #expect(runRule(ExportedImportRule(), on: shim).isEmpty)
        #expect(runRule(ExportedImportRule(), on: direct).count == 1)
    }

    // MARK: - Fix 12: performance/await-in-loop skips collecting already-spawned tasks

    @Test func awaitInLoopSkipsCollectingSpawnedTaskValues() {
        let collecting = """
        func collect(_ tasks: [Task<Int, Error>]) async throws -> [Int] {
            var out = [Int]()
            for task in tasks {
                let value = try await task.value
                out.append(value)
            }
            return out
        }
        """
        let waterfall = """
        func fetchAll(_ ids: [String]) async throws -> [String] {
            var out = [String]()
            for id in ids {
                out.append(try await fetchItem(id))
            }
            return out
        }
        """
        #expect(runRule(AwaitInLoopRule(), on: collecting).isEmpty)
        #expect(runRule(AwaitInLoopRule(), on: waterfall).count == 1)
    }

    private static func findBinary() -> String? {
        let testBinDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let packageRoot = Fixtures.root.deletingLastPathComponent()
        let candidates = [
            testBinDir.appendingPathComponent("swift-doctor").path,
            packageRoot.appendingPathComponent(".build/debug/swift-doctor").path,
            packageRoot.appendingPathComponent(".build/arm64-apple-macosx/debug/swift-doctor").path,
            packageRoot.appendingPathComponent(".build/x86_64-apple-macosx/debug/swift-doctor").path,
            packageRoot.appendingPathComponent(".build/x86_64-unknown-linux-gnu/debug/swift-doctor").path,
            packageRoot.appendingPathComponent(".build/aarch64-unknown-linux-gnu/debug/swift-doctor").path,
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
