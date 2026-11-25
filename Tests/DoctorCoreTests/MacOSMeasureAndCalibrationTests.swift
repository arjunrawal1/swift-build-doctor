import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct MacOSMeasureAndCalibrationTests {
    private func makeTempDir(_ tag: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-macos-fix-\(tag)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Fix 1: MeasurePlan.execute fails on non-zero cold/incremental exit and always restores file

    @Test func measureExecuteFailsFastOnNonZeroColdBuildWithoutRunningIncremental() throws {
        let dir = try makeTempDir("cold-fail")
        defer { try? FileManager.default.removeItem(at: dir) }

        let editFile = dir.appendingPathComponent("App.swift")
        let original = "let v = 1\n"
        try original.write(to: editFile, atomically: true, encoding: .utf8)

        let plan = MeasurePlan(
            scheme: "App",
            configuration: "Debug",
            projectFlag: [],
            derivedDataPath: dir.appendingPathComponent("dd").path,
            destination: nil,
            thresholdMs: 300,
            runIncremental: true,
            editFileRelativePath: "App.swift",
            editFileAbsolutePath: editFile.path
        )

        var invocations = 0
        do {
            _ = try MeasurePlan.execute(plan: plan) { _ in
                invocations += 1
                return MeasureBuildInvocationResult(
                    exitCode: 65,
                    timestampedOutput: "2026-12-03T10:00:00Z error: Signing for \"App\" requires a development team.\n2026-12-03T10:00:01Z ** BUILD FAILED **\n"
                )
            }
            Issue.record("Expected cleanBuildFailed error")
        } catch let error as MeasureExecutionError {
            guard case let .cleanBuildFailed(code, tail) = error else {
                Issue.record("Expected cleanBuildFailed, got \(error)")
                return
            }
            #expect(code == 65)
            #expect(tail.contains("Signing for \"App\""))
            #expect(invocations == 1)
        }

        // File must remain untouched.
        let after = try String(contentsOf: editFile, encoding: .utf8)
        #expect(after == original)
    }

    @Test func measureExecuteFailsOnNonZeroIncrementalAndAlwaysRestoresTouchedFile() throws {
        let dir = try makeTempDir("inc-fail")
        defer { try? FileManager.default.removeItem(at: dir) }

        let editFile = dir.appendingPathComponent("App.swift")
        let original = "struct AppMain {}\n"
        try original.write(to: editFile, atomically: true, encoding: .utf8)

        let plan = MeasurePlan(
            scheme: "App",
            configuration: "Debug",
            projectFlag: [],
            derivedDataPath: dir.appendingPathComponent("dd").path,
            destination: nil,
            thresholdMs: 300,
            runIncremental: true,
            editFileRelativePath: "App.swift",
            editFileAbsolutePath: editFile.path
        )

        var callCount = 0
        var sawTouchDuringIncremental = false
        do {
            _ = try MeasurePlan.execute(plan: plan) { _ in
                callCount += 1
                if callCount == 1 {
                    return MeasureBuildInvocationResult(
                        exitCode: 0,
                        timestampedOutput: "2026-12-03T10:00:00Z ** BUILD SUCCEEDED **\n"
                    )
                }
                let mid = (try? String(contentsOf: editFile, encoding: .utf8)) ?? ""
                sawTouchDuringIncremental = mid.contains("swift-doctor-measure-touch")
                return MeasureBuildInvocationResult(
                    exitCode: 65,
                    timestampedOutput: "2026-12-03T10:00:10Z error: compile error in App.swift\n** BUILD FAILED **\n"
                )
            }
            Issue.record("Expected incrementalBuildFailed error")
        } catch let error as MeasureExecutionError {
            guard case let .incrementalBuildFailed(code, tail) = error else {
                Issue.record("Expected incrementalBuildFailed, got \(error)")
                return
            }
            #expect(code == 65)
            #expect(tail.contains("compile error"))
        }

        #expect(callCount == 2)
        #expect(sawTouchDuringIncremental)
        // Must be restored byte-for-byte even when incremental build failed!
        let restored = try String(contentsOf: editFile, encoding: .utf8)
        #expect(restored == original)
    }

    // MARK: - Fix 2: build/slow-type-check deduplication (dual-arch, dual-target, nested expression)

    @Test func slowTypeCheckDeduplicatesDualArchAndDualTargetWarnings() throws {
        let dir = try makeTempDir("dedupe")
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("Sources/View.swift")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "func render() {}\n".write(to: file, atomically: true, encoding: .utf8)

        // (a) Dual-arch duplicate warnings (arm64 + x86_64) with slightly different durations -> keeps max (540ms), NOT sum.
        // (b) Dual-target duplicate warnings (same file compiled in two targets) -> deduplicated to one entry.
        let warnings = [
            TypeCheckWarning(filePath: file.path, line: 10, column: 5, durationMs: 510, kind: .functionBody, subject: "instance method 'body'"),
            TypeCheckWarning(filePath: file.path, line: 10, column: 5, durationMs: 540, kind: .functionBody, subject: "instance method 'body'"),
            TypeCheckWarning(filePath: file.path, line: 10, column: 5, durationMs: 525, kind: .functionBody, subject: "instance method 'body'"),
        ]

        let collapsed = SlowTypeCheckRule.deduplicateAndCollapse(warnings: warnings, root: dir.path)
        let kept = try #require(collapsed["Sources/View.swift"])
        #expect(kept.count == 1)
        #expect(kept[0].durationMs == 540)
    }

    @Test func slowTypeCheckDoesNotDoubleCountNestedExpressionInsideFunctionBody() throws {
        let dir = try makeTempDir("nested-expr")
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("Sources/Screen.swift")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        import SwiftUI
        struct Screen: View {
            var body: some View {
                VStack {
                    Text("A")
                    Text("B")
                }
            }

            func helper() -> Int {
                1 + 2 + 3
            }
        }
        """.write(to: file, atomically: true, encoding: .utf8)

        // Line 3..8 is `var body: some View`; line 5 is an expression nested INSIDE `body` (must NOT be double-counted).
        // Line 11 is a standalone expression warning inside `helper()` (which has NO function-body warning -> MUST be kept!).
        let warnings = [
            TypeCheckWarning(filePath: file.path, line: 3, column: 9, durationMs: 900, kind: .functionBody, subject: "getter 'body'"),
            TypeCheckWarning(filePath: file.path, line: 5, column: 13, durationMs: 850, kind: .expression, subject: "expression"),
            TypeCheckWarning(filePath: file.path, line: 11, column: 9, durationMs: 420, kind: .expression, subject: "expression"),
        ]

        let collapsed = SlowTypeCheckRule.deduplicateAndCollapse(warnings: warnings, root: dir.path)
        let kept = try #require(collapsed["Sources/Screen.swift"])
        #expect(kept.count == 2)
        let totalMs = kept.reduce(0.0) { $0 + $1.durationMs }
        // 900 (body) + 420 (standalone helper expr) = 1320ms, NOT 900 + 850 + 420 = 2170ms!
        #expect(abs(totalMs - 1320.0) < 0.01)
    }

    // MARK: - Fix 3: Compile-density weighting, TerminalReport "saves up to", and XCFramework caveat

    @Test func compileDensityWeightingNormalizesToOneAndWeightsSwiftUIHigherThanThirdParty() throws {
        let dir = try makeTempDir("weights")
        defer { try? FileManager.default.removeItem(at: dir) }

        let uiFile = dir.appendingPathComponent("App/UI.swift")
        let coreFile = dir.appendingPathComponent("Core/Core.swift")
        let sdkFile = dir.appendingPathComponent("Checkouts/sdk/SDK.swift")
        for f in [uiFile, coreFile, sdkFile] {
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let body = (1...100).map { "let v\($0) = \($0)" }.joined(separator: "\n") + "\n"
        try ("import SwiftUI\n" + body).write(to: uiFile, atomically: true, encoding: .utf8)
        try ("import Foundation\n" + body).write(to: coreFile, atomically: true, encoding: .utf8)
        try ("import Foundation\n" + body).write(to: sdkFile, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let coreID = ModuleID(package: "core", name: "Core")
        let sdkID = ModuleID(package: "lottie-ios", name: "Lottie")
        let model = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [
                appID: Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: uiFile.path, language: .swift)], dependencies: [ModuleDependency(module: coreID), ModuleDependency(module: sdkID)]),
                coreID: Module(id: coreID, origin: .localPackage, kind: .library, sources: [SourceFile(path: coreFile.path, language: .swift)]),
                sdkID: Module(id: sdkID, origin: .remotePackage, kind: .library, sources: [SourceFile(path: sdkFile.path, language: .swift)]),
            ],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [
                PackageRecord(identity: "lottie-ios", name: "Lottie", origin: .remotePackage, directory: dir.appendingPathComponent("Checkouts/sdk").path, pin: nil, isApproximate: false),
            ],
            pins: [], missingPackages: [], diagnostics: []
        )
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: "App"))
        let shares = BuildCostCalibration.normalizedModuleCompileShares(
            model: model,
            summary: summary,
            importsByModule: [
                appID: ["SwiftUI"],
                coreID: ["Foundation"],
                sdkID: ["Foundation"],
            ]
        )

        // All three modules have identical Swift line counts, so weights must satisfy:
        // App (1.9x) > Core (1.0x) > Lottie (0.4x), and total share sums to 1.0!
        let appShare = try #require(shares[appID])
        let coreShare = try #require(shares[coreID])
        let sdkShare = try #require(shares[sdkID])
        #expect(appShare > coreShare)
        #expect(coreShare > sdkShare)
        #expect(abs((appShare + coreShare + sdkShare) - 1.0) < 0.0001)
        #expect(abs((appShare / coreShare) - BuildCostCalibration.firstPartySwiftUIWeight) < 0.01)
        #expect(abs((sdkShare / coreShare) - BuildCostCalibration.thirdPartyNonSwiftUIWeight) < 0.01)

        // ThirdPartySourceRule emits `.swiftinterface` caveat on prebuilt XCFramework guidance.
        let out = ThirdPartySourceRule().run(context: RuleContext(model: model, summary: summary, config: .defaultConfig))
        let lottie = try #require(out.findings.first { $0.id == "build/third-party-source::lottie-ios" })
        #expect(lottie.help.contains(".swiftinterface"))
        #expect(lottie.fix.steps.contains { $0.contains(".swiftinterface") })
    }

    @Test func terminalReportPrintsSavesUpToWhenWallLowIsZero() {
        let parallelFinding = Finding(
            id: "build/third-party-source::demo",
            rule: "build/third-party-source",
            severity: .error,
            category: .build,
            tags: ["spm"],
            scopeKind: .wholeScheme,
            fileContext: .project,
            title: "demo compiles from source",
            message: "demo message",
            help: "switch to binary",
            confidence: .high,
            cost: FindingCost(cold: ColdCost(workShare: 0.1, taskSeconds: 20, wallSeconds: WallClockRange(low: 0.0, high: 4.5))),
            scoreImpact: FindingScoreImpact(pillarPoints: 4.0, headlinePoints: 0.8, coldSeconds: 4.5, position: .parallel, confidenceFactor: 1.0),
            fix: FindingFix(kind: "replace-package-url", summary: "Switch to binary")
        )
        let serialFinding = Finding(
            id: "build/fixed-overhead::pre-compile",
            rule: "build/fixed-overhead",
            severity: .error,
            category: .build,
            tags: ["spm"],
            scopeKind: .wholeScheme,
            fileContext: .project,
            title: "resolution overhead",
            message: "serial message",
            help: "skip resolution",
            confidence: .medium,
            cost: FindingCost(cold: ColdCost(workShare: 0.2, taskSeconds: 20, wallSeconds: WallClockRange(low: 10.0, high: 20.0))),
            scoreImpact: FindingScoreImpact(pillarPoints: 10.0, headlinePoints: 2.0, coldSeconds: 10.0, position: .serial, confidenceFactor: 0.5),
            fix: FindingFix(kind: "skip-package-resolution", summary: "Skip resolution")
        )
        let report = AnalysisReport(
            directory: "/tmp/Demo",
            projectName: "Demo",
            schemes: [],
            diagnostics: [
                AnnotatedFinding(scheme: "Demo", finding: serialFinding),
                AnnotatedFinding(scheme: "Demo", finding: parallelFinding),
            ],
            summary: ReportSummary(
                errorCount: 2, warningCount: 0, affectedFileCount: 0, totalDiagnosticCount: 2,
                scoredCount: 2, notScoredCount: 0, acceptedCount: 0, score: 80, scoreLabel: .fair, byCategory: [:]
            ),
            complete: true,
            skippedChecks: [],
            elapsedMilliseconds: 50
        )

        let rendered = TerminalReport.render(report, options: TerminalReport.Options(verbose: true, color: false, isCodingAgent: false))
        #expect(rendered.contains("saves up to 4.5 s cold"))
        #expect(rendered.contains("saves 10.0 s cold"))
        #expect(!rendered.contains("saves up to 10.0 s cold"))
    }

    // MARK: - Fix 4: Symlink path canonicalization & measure CLI ergonomics

    @Test func pathsRelativePathResolvesSymlinksAndMeasurePlanForwardsFlags() throws {
        let dir = try makeTempDir("symlink")
        defer { try? FileManager.default.removeItem(at: dir) }

        let realRoot = dir.appendingPathComponent("real-repo")
        let linkRoot = dir.appendingPathComponent("link-repo")
        try FileManager.default.createDirectory(at: realRoot.appendingPathComponent("Packages/Core"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)

        let realFile = realRoot.appendingPathComponent("Packages/Core/File.swift")
        try "let x = 1\n".write(to: realFile, atomically: true, encoding: .utf8)

        // Path reported via realRoot when model.root is linkRoot (mirrors `/private/tmp` vs `/tmp` on macOS).
        #expect(Paths.relativePath(realFile.path, to: linkRoot.path) == "Packages/Core/File.swift")
        #expect(Paths.relativePath(linkRoot.appendingPathComponent("Packages/Core/File.swift").path, to: realRoot.path) == "Packages/Core/File.swift")

        // MeasurePlan forwards --cloned-source-packages-dir and repeatable --xcodebuild-arg.
        let plan = MeasurePlan(
            scheme: "App",
            configuration: "Debug",
            projectFlag: ["-project", "App.xcodeproj"],
            derivedDataPath: "/tmp/dd",
            destination: "generic/platform=iOS Simulator",
            clonedSourcePackagesDir: "/tmp/spm",
            extraXcodebuildArguments: ["ONLY_ACTIVE_ARCH=YES", "CODE_SIGNING_ALLOWED=NO"],
            thresholdMs: 300,
            runIncremental: true,
            editFileRelativePath: "App.swift",
            editFileAbsolutePath: "/tmp/App.swift"
        )
        let cleanCmd = MeasurePlan.formatCommand(plan.cleanBuildArguments)
        #expect(cleanCmd.contains("-clonedSourcePackagesDirPath /tmp/spm"))
        #expect(cleanCmd.contains("ONLY_ACTIVE_ARCH=YES"))
        #expect(cleanCmd.contains("CODE_SIGNING_ALLOWED=NO"))
    }
}
