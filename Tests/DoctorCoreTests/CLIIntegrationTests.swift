import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct CLIIntegrationTests {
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

    private func runCLI(_ args: [String], env extraEnv: [String: String] = [:]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let binary = try #require(Self.findBinary(), "swift-doctor binary must be built before running CLIIntegrationTests")
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        for (k, v) in extraEnv { env[k] = v }
        let res = try Subprocess.run(binary, args, environment: env, timeout: 60)
        return (
            res.exitCode,
            String(decoding: res.standardOutput, as: UTF8.self),
            String(decoding: res.standardError, as: UTF8.self)
        )
    }

    @Test func jsonOutputIsDeterministicAndMatchesEnvelope() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let fixture = Fixtures.root.appendingPathComponent("projects/build-issues").path

        let first = try runCLI([fixture, "--scheme", "Harbor", "--json", "--blocking", "none"])
        let second = try runCLI([fixture, "--scheme", "Harbor", "--json", "--blocking", "none"])

        #expect(first.exitCode == 0)
        #expect(second.exitCode == 0)

        let normalize: (String) -> String = { text in
            text.replacingOccurrences(
                of: #""elapsedMilliseconds": \d+"#,
                with: #""elapsedMilliseconds": 0"#,
                options: .regularExpression
            )
        }
        #expect(normalize(first.stdout) == normalize(second.stdout))

        let parsed = try JSONC.parseNodeObject(first.stdout)
        #expect(parsed["schemaVersion"] == .integer(1))
        #expect(parsed["ok"] == .bool(true))
        #expect(parsed["error"] == .null)
        guard case let .object(summary) = parsed["summary"],
              case let .integer(scoreValue) = summary["score"]
        else {
            Issue.record("Missing summary.score in JSON report")
            return
        }
        #expect(scoreValue >= 0 && scoreValue <= 100)
    }

    @Test func exitCodesHonorBlockingAndWarningExitCode() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let issuesFixture = Fixtures.root.appendingPathComponent("projects/build-issues").path
        let sampleFixture = Fixtures.root.appendingPathComponent("projects/sample-app").path

        // build-issues has errors -> blocking=error exits 1, blocking=none exits 0
        let blocked = try runCLI([issuesFixture, "--scheme", "Harbor", "--blocking", "error"])
        #expect(blocked.exitCode == 1)

        let unblocked = try runCLI([issuesFixture, "--scheme", "Harbor", "--blocking", "none"])
        #expect(unblocked.exitCode == 0)

        // sample-app has only warnings -> blocking=error exits 0, blocking=warning exits 1, warning-exit-code 3 exits 3
        let sampleDefault = try runCLI([sampleFixture, "--scheme", "Sample", "--blocking", "error"])
        #expect(sampleDefault.exitCode == 0)

        let sampleBlockedOnWarn = try runCLI([sampleFixture, "--scheme", "Sample", "--blocking", "warning"])
        #expect(sampleBlockedOnWarn.exitCode == 1)

        let sampleWarnCode = try runCLI([sampleFixture, "--scheme", "Sample", "--blocking", "error", "--warning-exit-code", "3"])
        #expect(sampleWarnCode.exitCode == 3)
    }

    @Test func scoreFlagAndCategoryFilterAndBasisMismatch() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let issuesFixture = Fixtures.root.appendingPathComponent("projects/build-issues").path

        // --score prints only numeric score and exits 0
        let scoreRes = try runCLI([issuesFixture, "--scheme", "Harbor", "--score"])
        #expect(scoreRes.exitCode == 0)
        let trimmed = scoreRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(Int(trimmed) != nil)

        // --category omits headline score
        let catRes = try runCLI([issuesFixture, "--scheme", "Harbor", "--category", "Build", "--json", "--blocking", "none"])
        #expect(catRes.exitCode == 0)
        let catObj = try JSONC.parseNodeObject(catRes.stdout)
        guard case let .object(catSummary) = catObj["summary"] else {
            Issue.record("Missing summary")
            return
        }
        #expect(catSummary["score"] == .null)

        // --basis measured fails cleanly with exit 1 and ok:false JSON
        let basisRes = try runCLI([issuesFixture, "--scheme", "Harbor", "--basis", "measured", "--json"])
        #expect(basisRes.exitCode == 1)
        let basisObj = try JSONC.parseNodeObject(basisRes.stdout)
        #expect(basisObj["ok"] == .bool(false))
    }

    @Test func rulesAndWhyAndJsonOutSubcommandsWorkEndToEnd() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let issuesFixture = Fixtures.root.appendingPathComponent("projects/build-issues").path

        let listRes = try runCLI(["rules", "list", "--category", "Build", "--no-color", "--json"])
        #expect(listRes.exitCode == 0)
        #expect(listRes.stdout.contains("build/third-party-source"))
        #expect(listRes.stdout.contains("build/dependency-chain"))
        #expect(listRes.stdout.contains("build/slow-type-check"))
        #expect(listRes.stdout.contains("build/fixed-overhead"))

        let explainRes = try runCLI(["rules", "explain", "third-party-source", "--no-color"])
        #expect(explainRes.exitCode == 0)
        #expect(explainRes.stdout.contains("build/third-party-source"))

        let whyRes = try runCLI(["why", "1", issuesFixture, "--scheme", "Harbor", "--no-color"])
        #expect(whyRes.exitCode == 0)
        #expect(whyRes.stdout.contains("build/third-party-source::lottie-ios"))

        // --json-out + --json-compact
        let outFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-out-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: outFile) }
        let outRes = try runCLI([issuesFixture, "--scheme", "Harbor", "--json-out", outFile.path, "--json-compact", "--blocking", "none"])
        #expect(outRes.exitCode == 0)
        let written = try String(contentsOf: outFile, encoding: .utf8)
        #expect(!written.trimmingCharacters(in: .whitespacesAndNewlines).contains("\n"))
        #expect(written.contains(#""schemaVersion":1"#))
    }

    @Test func multiSchemeFlagAndYesFlagWork() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let sampleFixture = Fixtures.root.appendingPathComponent("projects/sample-app").path

        let res = try runCLI([sampleFixture, "--scheme", "Sample,Everything", "--json", "--blocking", "none"])
        #expect(res.exitCode == 0)
        let obj = try JSONC.parseNodeObject(res.stdout)
        guard case let .array(schemes) = obj["schemes"] else {
            Issue.record("Expected schemes array")
            return
        }
        #expect(schemes.count == 2)
    }

    @Test func buildLogAndIncrementalModesAndMeasurePrintWorkEndToEnd() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let issuesFixture = Fixtures.root.appendingPathComponent("projects/build-issues").path
        let coldLog = Fixtures.root.appendingPathComponent("logs/harbor-cold.log").path
        let incLog = Fixtures.root.appendingPathComponent("logs/harbor-incremental.log").path
        let partialLog = Fixtures.root.appendingPathComponent("logs/partial-truncated.log").path

        // --log alias -> buildBasis == "log", fires slow-type-check and fixed-overhead
        let logRes = try runCLI([issuesFixture, "--scheme", "Harbor", "--log", coldLog, "--basis", "log", "--json", "--blocking", "none"])
        #expect(logRes.exitCode == 0)
        let logObj = try JSONC.parseNodeObject(logRes.stdout)
        #expect(logObj["ok"] == .bool(true))
        #expect(logRes.stdout.contains(#""buildBasis": "log""#))
        #expect(logRes.stdout.contains(#""build/slow-type-check""#))
        #expect(logRes.stdout.contains(#""build/fixed-overhead""#))
        #expect(logRes.stdout.contains("Background Queue/SyncQueue.swift"))

        // --build-log + --incremental-log -> buildBasis == "measured"
        let measuredRes = try runCLI([
            issuesFixture, "--scheme", "Harbor",
            "--build-log", coldLog,
            "--incremental-log", incLog,
            "--basis", "measured",
            "--json", "--blocking", "none",
        ])
        #expect(measuredRes.exitCode == 0)
        #expect(measuredRes.stdout.contains(#""buildBasis": "measured""#))
        #expect(measuredRes.stdout.contains(#""incremental":"#))

        // --build-log + --incremental-seconds -> also satisfies --basis measured
        let incSecRes = try runCLI([
            issuesFixture, "--scheme", "Harbor",
            "--build-log", coldLog,
            "--incremental-seconds", "12.5",
            "--basis", "measured",
            "--json", "--blocking", "none",
        ])
        #expect(incSecRes.exitCode == 0)
        #expect(incSecRes.stdout.contains(#""buildBasis": "measured""#))

        // Partial/truncated log -> never crashes, records skippedChecks and complete: false
        let partialRes = try runCLI([
            issuesFixture, "--scheme", "Harbor",
            "--build-log", partialLog,
            "--json", "--blocking", "none",
        ])
        #expect(partialRes.exitCode == 0)
        let partialObj = try JSONC.parseNodeObject(partialRes.stdout)
        #expect(partialObj["ok"] == .bool(true))
        #expect(partialObj["complete"] == .bool(false))
        #expect(partialRes.stdout.contains("build/timing-summary"))
        #expect(partialRes.stdout.contains("build/slow-type-check"))
        #expect(partialRes.stdout.contains("build/fixed-overhead"))

        // `measure --print --json` prints deterministic xcodebuild commands on all platforms
        let printRes = try runCLI(["measure", issuesFixture, "--scheme", "Harbor", "--print", "--json"])
        #expect(printRes.exitCode == 0)
        #expect(printRes.stdout.contains("-showBuildTimingSummary"))
        #expect(printRes.stdout.contains("-warn-long-function-bodies=300"))
        #expect(printRes.stdout.contains("-warn-long-expression-type-checking=300"))

        #if !os(macOS)
        // On Linux, `measure` without `--print` fails cleanly with exit 1 and ok:false JSON
        let linuxMeasure = try runCLI(["measure", issuesFixture, "--scheme", "Harbor", "--json"])
        #expect(linuxMeasure.exitCode == 1)
        let linuxObj = try JSONC.parseNodeObject(linuxMeasure.stdout)
        #expect(linuxObj["ok"] == .bool(false))
        #expect(linuxMeasure.stdout.contains("requires macOS"))
        #endif
    }

    @Test func m4SourceAnalysisScopesStagedInlineDisablesAndWhyFileLineWorkEndToEnd() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-m4-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Create a minimal XcodeGen project with SwiftUI/Concurrency/Security/Accessibility issues.
        let projectYml = """
        name: QualityDemo
        options:
          bundleIdPrefix: com.example
        targets:
          QualityDemo:
            type: application
            platform: iOS
            deploymentTarget: "17.0"
            sources:
              - Sources
        schemes:
          QualityDemo:
            build:
              targets:
                QualityDemo: all
        """
        try projectYml.write(to: dir.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)

        let sourcesDir = dir.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        let viewSwift = """
        import SwiftUI
        import CryptoKit

        struct DemoScreen: View {
            // swift-doctor-disable-next-line correctness/observed-object-inline-init
            @ObservedObject var vm = DemoVM()

            var body: some View {
                VStack {
                    Button {
                        _ = Insecure.MD5.hash(data: Data())
                    } label: {
                        Image(systemName: "star")
                    }
                }
            }
        }
        """
        let viewFile = sourcesDir.appendingPathComponent("DemoScreen.swift")
        try viewSwift.write(to: viewFile, atomically: true, encoding: .utf8)

        // 1. Full 6-pillar scan with --json
        let fullRes = try runCLI([dir.path, "--scheme", "QualityDemo", "--json", "--blocking", "none", "--no-cache"])
        #expect(fullRes.exitCode == 0)
        #expect(fullRes.stdout.contains("security/insecure-crypto"))
        #expect(fullRes.stdout.contains("accessibility/icon-button-missing-label"))
        // Inline-disabled finding should not be in active diagnostics when respectInlineDisables is default true.
        #expect(!fullRes.stdout.contains("correctness/observed-object-inline-init"))

        // 2. --no-respect-inline-disables surfaces the suppressed finding
        let auditRes = try runCLI([dir.path, "--scheme", "QualityDemo", "--json", "--blocking", "none", "--no-respect-inline-disables", "--no-parallel"])
        #expect(auditRes.exitCode == 0)
        #expect(auditRes.stdout.contains("correctness/observed-object-inline-init"))

        // 3. `why <file:line>` prints source code frame
        let whyFileLine = try runCLI(["why", "Sources/DemoScreen.swift:11", dir.path, "--scheme", "QualityDemo"])
        #expect(whyFileLine.exitCode == 0)
        #expect(whyFileLine.stdout.contains("security/insecure-crypto"))
        #expect(whyFileLine.stdout.contains("Sources/DemoScreen.swift:11"))
        #expect(whyFileLine.stdout.contains("Insecure.MD5"))
        #expect(whyFileLine.stdout.contains("^"))

        // 4. Git repo: test --staged and --scope lines
        guard let git = Subprocess.find("git") else { return }
        _ = try Subprocess.run(git, ["init", "-q"], workingDirectory: dir.path)
        _ = try Subprocess.run(git, ["config", "user.email", "test@example.com"], workingDirectory: dir.path)
        _ = try Subprocess.run(git, ["config", "user.name", "Test"], workingDirectory: dir.path)
        _ = try Subprocess.run(git, ["add", "."], workingDirectory: dir.path)
        _ = try Subprocess.run(git, ["-c", "commit.gpgsign=false", "commit", "-q", "-m", "initial"], workingDirectory: dir.path)

        // Append a new line with a force-unwrap and stage it.
        let updated = viewSwift + "\nfunc boom(_ x: String?) -> String { x! }\n"
        try updated.write(to: viewFile, atomically: true, encoding: .utf8)
        _ = try Subprocess.run(git, ["add", "Sources/DemoScreen.swift"], workingDirectory: dir.path)

        let stagedRes = try runCLI([dir.path, "--staged", "--json", "--blocking", "none"])
        #expect(stagedRes.exitCode == 0)
        #expect(stagedRes.stdout.contains("correctness/force-unwrap-production"))
        #expect(stagedRes.stdout.contains("skippedChecks"))

        // Unstage and test --scope lines: only the newly added line's finding should appear!
        _ = try Subprocess.run(git, ["reset", "-q", "HEAD", "Sources/DemoScreen.swift"], workingDirectory: dir.path)
        let linesRes = try runCLI([dir.path, "--scope", "lines", "--json", "--blocking", "none"])
        #expect(linesRes.exitCode == 0)
        #expect(linesRes.stdout.contains("correctness/force-unwrap-production"))
        #expect(!linesRes.stdout.contains("security/insecure-crypto"))
    }
}
