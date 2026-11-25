import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct M3M4PrecisionFixesTests {
    private func makeTempDir(_ tag: String = "fix") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-\(tag)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func runRule(_ rule: any SourceRule, on source: String) -> [Finding] {
        SourceAnalyzer.analyzeSnippet(source, rules: [rule]).findings
    }

    // MARK: - Fix 1: build/fixed-overhead ciWorkflowFiles filtered to xcodebuild workflows

    @Test func fixedOverheadOnlyReportsXcodebuildWorkflowFiles() throws {
        let dir = try makeTempDir("ci-filter")
        defer { try? FileManager.default.removeItem(at: dir) }

        let workflows = dir.appendingPathComponent(".github/workflows")
        try FileManager.default.createDirectory(at: workflows, withIntermediateDirectories: true)
        try """
        name: Build iOS
        jobs:
          build:
            steps:
              - run: xcodebuild -scheme App -onlyUsePackageVersionsFromResolvedFile build
        """.write(to: workflows.appendingPathComponent("build.yml"), atomically: true, encoding: .utf8)
        try """
        name: Lint Docs
        jobs:
          lint:
            steps:
              - run: echo "checking markdown"
        """.write(to: workflows.appendingPathComponent("docs.yml"), atomically: true, encoding: .utf8)

        let ciInfo = CIWorkflowReader.read(root: dir.path)
        #expect(ciInfo.files == [".github/workflows/build.yml", ".github/workflows/docs.yml"])
        #expect(ciInfo.xcodebuildFiles == [".github/workflows/build.yml"])

        let src = dir.appendingPathComponent("App/Main.swift")
        try FileManager.default.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "let x = 1\n".write(to: src, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let model = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [appID: Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: src.path, language: .swift)])],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: [],
            ciWorkflows: ciInfo
        )
        let log = XcodeBuildLog(
            buildSucceeded: true,
            hasTimestamps: true,
            wall: WallClockPhases(totalSeconds: 100, packageResolutionSeconds: 20, planningSeconds: 8, beforeFirstTaskSeconds: 28, taskPhaseSeconds: 72),
            timingSummary: [TimingSummaryEntry(taskType: "SwiftCompile", taskCount: 5, seconds: 120)]
        )
        let out = FixedOverheadRule().run(context: RuleContext(
            model: model,
            summary: ScopeSummary(model: model, scope: try model.scope(scheme: "App")),
            config: .defaultConfig,
            calibration: log.calibration(),
            buildLog: log
        ))
        let finding = try #require(out.findings.first)
        #expect(finding.locations == [".github/workflows/build.yml"])
        let serializedEvidence = finding.evidence?.serialized() ?? ""
        #expect(serializedEvidence.contains(".github/workflows/build.yml"))
        #expect(!serializedEvidence.contains(".github/workflows/docs.yml"))
    }

    // MARK: - Fix 2: Truncated & empty build logs discard partial spans and fall back to static basis

    @Test func truncatedAndEmptyBuildLogsDiscardPartialSpansAndFallBackToStatic() throws {
        // Truncated timestamped log (40s between timestamps, no completion marker, no timing summary).
        let truncatedText = """
        2026-12-03T12:00:00.000Z xcodebuild -scheme Harbor build
        2026-12-03T12:00:10.000Z Resolve Package Graph
        2026-12-03T12:00:35.000Z Resolved source packages
        2026-12-03T12:00:40.000Z SwiftCompile normal arm64 Compiling Main.swift
        """
        let truncated = XcodeBuildLogParser.parse(text: truncatedText)
        #expect(truncated.isTruncatedOrEmpty == true)
        #expect(truncated.wall.totalSeconds == nil)
        #expect(truncated.wall.beforeFirstTaskSeconds == nil)
        #expect(truncated.wall.packageResolutionSeconds == nil)
        #expect(truncated.calibration().coldSeconds == nil)

        let empty = XcodeBuildLogParser.parse(text: "")
        #expect(empty.isTruncatedOrEmpty == true)
        #expect(empty.wall.totalSeconds == nil)
        #expect(empty.calibration().isEmpty)

        // End-to-end CLI check: 0-byte log and truncated log fall back to buildBasis: "static".
        try #require(TestEnvironment.swiftPath != nil)
        let binary = try #require(Self.findBinary())
        let dir = try makeTempDir("empty-log")
        defer { try? FileManager.default.removeItem(at: dir) }

        let emptyLog = dir.appendingPathComponent("empty.log")
        try Data().write(to: emptyLog)
        let truncLog = dir.appendingPathComponent("truncated.log")
        try truncatedText.write(to: truncLog, atomically: true, encoding: .utf8)

        let fixture = Fixtures.root.appendingPathComponent("projects/build-issues").path
        for logPath in [emptyLog.path, truncLog.path] {
            let res = try Subprocess.run(binary, [fixture, "--scheme", "Harbor", "--build-log", logPath, "--json", "--blocking", "none"], timeout: 60)
            #expect(res.exitCode == 0)
            let out = String(decoding: res.standardOutput, as: UTF8.self)
            let parsed = try JSONC.parseNodeObject(out)
            #expect(parsed["ok"] == .bool(true))
            #expect(parsed["complete"] == .bool(false))
            #expect(out.contains(#""buildBasis": "static""#))
            if case let .array(diags) = parsed["diagnostics"] {
                let hasFixedOverheadDiag = diags.contains { item in
                    if case let .object(obj) = item, case let .string(rule) = obj["rule"] {
                        return rule == "build/fixed-overhead"
                    }
                    return false
                }
                #expect(!hasFixedOverheadDiag)
            }
        }
    }

    // MARK: - Fix 3: correctness/blocking-cooperative-thread awaited / Duration sleep

    @Test func blockingCooperativeThreadAllowsAwaitedAndDurationSleep() {
        let safeAsync = """
        import Foundation
        func retry(sleep: (Duration) async throws -> Void) async {
            try? await sleep(.milliseconds(500))
            try? await sleep(for: .seconds(1))
        }
        """
        let badBlocking = """
        import Foundation
        func blocked() async {
            sleep(2)
            usleep(1000)
            Thread.sleep(forTimeInterval: 1)
            let semaphore = DispatchSemaphore(value: 0)
            semaphore.wait()
        }
        """
        #expect(runRule(BlockingCooperativeThreadRule(), on: safeAsync).isEmpty)
        #expect(runRule(BlockingCooperativeThreadRule(), on: badBlocking).count == 4)
    }

    // MARK: - Fix 4: CodeFrameRenderer secret redaction and line cap

    @Test func codeFrameRendererRedactsSecretsAndCapsLineCount() throws {
        let dir = try makeTempDir("codeframe")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeAWS = "AKIA" + "IOSFODNN7REALKEY"
        let secretFile = dir.appendingPathComponent("Secrets.swift")
        try """
        let header = "ok"
        let awsKey = "\(fakeAWS)"
        let customSecret = "x9K2mPq7R4tV8wZ1bN6cJ3fH5gL0dS2q"
        let footer = "done"
        """.write(to: secretFile, atomically: true, encoding: .utf8)

        let redactedFrame = try #require(CodeFrameRenderer.render(
            filePath: "Secrets.swift",
            line: 2,
            column: 14,
            endLine: 3,
            redactSecrets: true,
            projectRoot: dir.path
        ))
        #expect(!redactedFrame.contains(fakeAWS))
        #expect(!redactedFrame.contains("x9K2mPq7R4tV8wZ1bN6cJ3fH5gL0dS2q"))
        #expect(redactedFrame.contains("[REDACTED]"))

        // Long 40-line declaration capped to 15 lines.
        let longFile = dir.appendingPathComponent("Long.swift")
        let longContent = (1...40).map { "let line\($0) = \($0)" }.joined(separator: "\n")
        try longContent.write(to: longFile, atomically: true, encoding: .utf8)

        let capped = try #require(CodeFrameRenderer.render(
            filePath: "Long.swift",
            line: 3,
            column: 1,
            endLine: 35,
            maxLines: 15,
            projectRoot: dir.path
        ))
        #expect(capped.contains("more lines"))
        #expect(!capped.contains("let line35 = 35"))
    }

    // MARK: - Fix 5: correctness/unchecked-sendable-mutable-state

    @Test func uncheckedSendableSkipsValueTypesMainActorDIAndStaticLocks() {
        let safe = """
        import Foundation
        struct ValueBox: @unchecked Sendable {
            var payload: Any
        }
        final class DIGuarded: @unchecked Sendable {
            @MainActor var uiState: String = ""
            @Dependency(\\.apiClient) var api
        }
        final class StaticLockGuarded: @unchecked Sendable {
            private static let lock = NSLock()
            var count = 0
        }
        """
        let unsafe = """
        final class Unprotected: @unchecked Sendable {
            var count = 0
        }
        """
        #expect(runRule(UncheckedSendableMutableStateRule(), on: safe).isEmpty)
        #expect(runRule(UncheckedSendableMutableStateRule(), on: unsafe).count == 1)
    }

    // MARK: - Fix 6: accessibility/fixed-font-size excludes SF Symbols, iconOnly, and hidden views

    @Test func fixedFontSizeSkipsIconsIconOnlyAndHiddenViews() {
        let safe = """
        import SwiftUI
        struct IconsView: View {
            var body: some View {
                VStack {
                    Image(systemName: "star.fill").font(.system(size: 16))
                    Label("Favorite", systemImage: "star").labelStyle(.iconOnly).font(.system(size: 18))
                    Text("Decorative").font(.system(size: 12)).accessibilityHidden(true)
                }
            }
        }
        """
        let bad = """
        import SwiftUI
        struct TextView: View {
            @State var name = ""
            var body: some View {
                VStack {
                    Text("Title").font(.system(size: 18))
                    TextField("Name", text: $name).font(.system(size: 14))
                }
            }
        }
        """
        #expect(runRule(FixedFontSizeRule(), on: safe).isEmpty)
        #expect(runRule(FixedFontSizeRule(), on: bad).count == 2)
    }

    // MARK: - Fix 7: correctness/task-detached-without-reason context accuracy

    @Test func taskDetachedContextAccuracyAndAwaitedOffload() {
        let safe = """
        @MainActor
        final class Service {
            func computeOffMain() async -> Int {
                await Task.detached(priority: .userInitiated) {
                    heavyWork()
                }.value
            }
            nonisolated func fireInBackground() {
                Task.detached(priority: .utility) {
                    heavyWork()
                }
            }
        }
        """
        let unstoredWithPriority = """
        @MainActor
        final class Service {
            func start() {
                Task.detached(priority: .utility) {
                    heavyWork()
                }
            }
        }
        """
        #expect(runRule(TaskDetachedWithoutReasonRule(), on: safe).isEmpty)
        let findings = runRule(TaskDetachedWithoutReasonRule(), on: unstoredWithPriority)
        #expect(findings.count == 1)
        #expect(findings[0].message.contains("not stored for cancellation"))
        #expect(!findings[0].message.contains("omits an explicit `priority:`"))
    }

    // MARK: - Fix 8: architecture/global-mutable-state excludes protocol metadata statics

    @Test func globalMutableStateExcludesProtocolMetadataStatics() {
        let safe = """
        import SwiftUI
        struct UserRecord: TableRecord {
            static var databaseTableName = "users"
        }
        struct WidthKey: PreferenceKey {
            static var defaultValue: CGFloat = 0
            static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {}
        }
        struct ThemeKey: EnvironmentKey {
            static var defaultValue: String = "light"
        }
        struct ClientKey: DependencyKey {
            static var liveValue: String = "prod"
        }
        """
        let bad = """
        enum GlobalCache {
            static var items: [String] = []
        }
        """
        #expect(runRule(GlobalMutableStateRule(), on: safe).isEmpty)
        #expect(runRule(GlobalMutableStateRule(), on: bad).count == 1)
    }

    // MARK: - Fix 9: architecture/unused-dependency host dynamic frameworks & @_exported import

    @Test func unusedDependencyRespectsHostDynamicFrameworksAndExportedImports() throws {
        let dir = try makeTempDir("unused-dep")
        defer { try? FileManager.default.removeItem(at: dir) }

        let appFile = dir.appendingPathComponent("App/Main.swift")
        let dynFile = dir.appendingPathComponent("DynKit/Dyn.swift")
        let midFile = dir.appendingPathComponent("MidKit/Mid.swift")
        let leafFile = dir.appendingPathComponent("LeafKit/Leaf.swift")
        let unusedFile = dir.appendingPathComponent("UnusedKit/Unused.swift")
        for f in [appFile, dynFile, midFile, leafFile, unusedFile] {
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try "import MidKit\nlet x = 1\n".write(to: appFile, atomically: true, encoding: .utf8)
        try "public let d = 1\n".write(to: dynFile, atomically: true, encoding: .utf8)
        try "@_exported import LeafKit\npublic let m = 1\n".write(to: midFile, atomically: true, encoding: .utf8)
        try "public let l = 1\n".write(to: leafFile, atomically: true, encoding: .utf8)
        try "public let u = 1\n".write(to: unusedFile, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let dynID = ModuleID.project("DynKit")
        let midID = ModuleID.project("MidKit")
        let leafID = ModuleID.project("LeafKit")
        let unusedID = ModuleID.project("UnusedKit")

        let model = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [
                appID: Module(
                    id: appID, origin: .project, kind: .application,
                    sources: [SourceFile(path: appFile.path, language: .swift)],
                    dependencies: [
                        ModuleDependency(module: dynID),
                        ModuleDependency(module: midID),
                        ModuleDependency(module: leafID),
                        ModuleDependency(module: unusedID),
                    ],
                    embeddedFrameworks: ["DynKit"]
                ),
                dynID: Module(id: dynID, origin: .project, kind: .framework, sources: [SourceFile(path: dynFile.path, language: .swift)]),
                midID: Module(id: midID, origin: .project, kind: .framework, sources: [SourceFile(path: midFile.path, language: .swift)], dependencies: [ModuleDependency(module: leafID)]),
                leafID: Module(id: leafID, origin: .project, kind: .framework, sources: [SourceFile(path: leafFile.path, language: .swift)]),
                unusedID: Module(id: unusedID, origin: .project, kind: .framework, sources: [SourceFile(path: unusedFile.path, language: .swift)]),
            ],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: [],
            dynamicModules: [dynID]
        )

        let out = UnusedDependencyRule().run(context: RuleContext(
            model: model,
            summary: ScopeSummary(model: model, scope: try model.scope(scheme: "App")),
            config: .defaultConfig
        ))
        // DynKit (dynamic/embedded host dep) and LeafKit (re-exported by MidKit) are NOT flagged; UnusedKit IS flagged.
        #expect(out.findings.count == 1)
        #expect(out.findings[0].id.contains("unusedkit"))
    }

    // MARK: - Fix 10: correctness/unmanaged-observer-teardown implicit return & self-invalidating timer

    @Test func unmanagedObserverRecognizesImplicitClosureReturnAndSelfInvalidatingTimer() {
        let safe = """
        import Foundation
        func setup(_ names: [Notification.Name]) {
            let tokens = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in }
            }
            _ = tokens
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { timer in
                timer.invalidate()
            }
        }
        """
        let bad = """
        import Foundation
        func leak() {
            NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                print("tick")
            }
        }
        """
        #expect(runRule(UnmanagedObserverTeardownRule(), on: safe).isEmpty)
        #expect(runRule(UnmanagedObserverTeardownRule(), on: bad).count == 2)
    }

    // MARK: - Fix 11: Skip #Preview and PreviewProvider subtrees inside production files

    @Test func previewSubtreesInProductionFilesEmitNoCodeQualityFindings() {
        let source = """
        import SwiftUI
        import CryptoKit

        struct CleanProdView: View {
            var body: some View { Text("Hello") }
        }

        #Preview {
            let x: String? = "hi"
            let _ = Insecure.MD5.hash(data: Data())
            AnyView(Text(x!).font(.system(size: 12)))
        }

        struct CleanProdView_Previews: PreviewProvider {
            static var previews: some View {
                let _ = Insecure.SHA1.hash(data: Data())
                Image("demo")
            }
        }
        """
        let rules: [any SourceRule] = [
            InsecureCryptoRule(),
            AnyViewTypeErasureRule(),
            ForceUnwrapProductionRule(),
            FixedFontSizeRule(),
            ImageMissingAccessibilityRule(),
        ]
        let result = SourceAnalyzer.analyzeSnippet(source, fileContext: .production, rules: rules)
        #expect(result.findings.isEmpty)
    }

    // MARK: - Fix 12 & 13: Accessibility precision polish

    @Test func iconButtonAndImageAccessibilityPrecisionPolish() {
        let safeButton = """
        import SwiftUI
        struct RowButton: View {
            var titleLabel: some View { Text("Settings") }
            var body: some View {
                Button { open() } label: {
                    HStack {
                        titleLabel
                        Image(systemName: "chevron.right")
                    }
                }
            }
        }
        """
        let badButton = """
        import SwiftUI
        struct IconOnlyButton: View {
            var body: some View {
                Button { open() } label: {
                    HStack {
                        Image(systemName: "chevron.right")
                    }
                }
            }
        }
        """
        #expect(runRule(IconButtonMissingLabelRule(), on: safeButton).isEmpty)
        #expect(runRule(IconButtonMissingLabelRule(), on: badButton).count == 1)

        let safeImages = """
        import SwiftUI
        struct BannerRow: View {
            var body: some View {
                VStack {
                    CustomRow(icon: Image(systemName: "star"))
                    HStack {
                        Image(systemName: "bell")
                        Text("Notifications")
                    }
                }
            }
        }
        """
        let badImage = """
        import SwiftUI
        struct StandaloneImage: View {
            var body: some View {
                Image("hero-photo").resizable()
            }
        }
        """
        #expect(runRule(ImageMissingAccessibilityRule(), on: safeImages).isEmpty)
        #expect(runRule(ImageMissingAccessibilityRule(), on: badImage).count == 1)
    }

    // MARK: - Fix 14: Performance threshold tuning

    @Test func performanceThresholdTuningForGeometryReaderScrollViewAndAwaitInLoop() {
        // GeometryReader >= 20 lines triggers; small 6-line probe passes.
        let geoLines = (1...20).map { "            Text(\"L\($0)\")" }.joined(separator: "\n")
        let bigGeo = """
        import SwiftUI
        struct BigGeo: View {
            var body: some View {
                GeometryReader { _ in
                    VStack {
        \(geoLines)
                    }
                }
            }
        }
        """
        let smallGeo = """
        import SwiftUI
        struct SmallGeo: View {
            var body: some View {
                GeometryReader { _ in Color.clear }
            }
        }
        """
        #expect(runRule(GeometryReaderOveruseRule(), on: bigGeo).count == 1)
        #expect(runRule(GeometryReaderOveruseRule(), on: smallGeo).isEmpty)

        // ScrollView eager list skips small constant range `0 ..< 5` (N <= 10), flags `0 ..< 25`.
        let smallRange = """
        import SwiftUI
        struct Stars: View {
            var body: some View {
                ScrollView {
                    HStack {
                        ForEach(0 ..< 5, id: \\.self) { _ in Image(systemName: "star") }
                    }
                }
            }
        }
        """
        let largeRange = """
        import SwiftUI
        struct ManyRows: View {
            var body: some View {
                ScrollView {
                    VStack {
                        ForEach(0 ..< 25, id: \\.self) { Text("\\($0)") }
                    }
                }
            }
        }
        """
        #expect(runRule(ScrollViewEagerListRule(), on: smallRange).isEmpty)
        #expect(runRule(ScrollViewEagerListRule(), on: largeRange).count == 1)

        // await-in-loop skips loops with early return.
        let shortCircuit = """
        func findFirstValid(_ candidates: [String]) async -> String? {
            for candidate in candidates {
                if await isValid(candidate) {
                    return candidate
                }
            }
            return nil
        }
        """
        #expect(runRule(AwaitInLoopRule(), on: shortCircuit).isEmpty)
    }

    // MARK: - Fix 15: Diff-mode header & --no-color on subcommands

    @Test func diffModeHeaderShowsChangedFileCountAndNoColorWorksAcrossSubcommands() throws {
        let report = AnalysisReport(
            directory: "/tmp/Demo",
            projectName: "Demo",
            mode: "files",
            schemes: [],
            diagnostics: [],
            summary: ReportSummary(
                errorCount: 0, warningCount: 0, affectedFileCount: 0,
                totalDiagnosticCount: 0, scoredCount: 0, notScoredCount: 0,
                acceptedCount: 0, score: nil, scoreLabel: nil, byCategory: [:]
            ),
            complete: false,
            skippedChecks: [],
            elapsedMilliseconds: 100,
            scannedSwiftFileCount: 2
        )
        let rendered = TerminalReport.render(report, options: TerminalReport.Options(color: false, isCodingAgent: false))
        #expect(rendered.contains("Scanned 2 changed Swift files (scope: files)"))

        let binary = try #require(Self.findBinary())
        for args in [
            ["rules", "list", "--no-color"],
            ["rules", "explain", "fixed-overhead", "--no-color"],
            ["version", "--no-color"],
        ] {
            let res = try Subprocess.run(binary, args, timeout: 30)
            #expect(res.exitCode == 0, "Command \(args.joined(separator: " ")) failed")
        }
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
