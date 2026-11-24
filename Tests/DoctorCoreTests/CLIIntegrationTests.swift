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

        let listRes = try runCLI(["rules", "list", "--category", "Build", "--json"])
        #expect(listRes.exitCode == 0)
        #expect(listRes.stdout.contains("build/third-party-source"))
        #expect(listRes.stdout.contains("build/dependency-chain"))

        let explainRes = try runCLI(["rules", "explain", "third-party-source"])
        #expect(explainRes.exitCode == 0)
        #expect(explainRes.stdout.contains("build/third-party-source"))

        let whyRes = try runCLI(["why", "1", issuesFixture, "--scheme", "Harbor"])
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
}
