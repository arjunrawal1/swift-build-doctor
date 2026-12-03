import Foundation
import Testing
@testable import DoctorCore

@Suite struct DoctorConfigTests {
    @Test func jsoncStripsCommentsAndTrailingCommasWhilePreservingURLsInStrings() throws {
        let raw = """
        {
          // Line comment with http://example.com
          "$schema": "https://arjunrawal1.github.io/swift-doctor/schemas/doctor.config.schema.json",
          /* Multi-line
             block comment */
          "schemes": [
            "Harbor",
            "HarborWidget",
          ],
          "blocking": "warning",
          "warnings": true,
          "categories": {
            "Build": "error",
          },
          "rules": {
            "build/oversized-module": "off",
            "macro-toolchain": "error",
          },
          "ignore": {
            "files": ["Sources/Generated/**", "*.pb.swift",],
            "targets": ["LegacyKit"],
            "tags": ["codegen"],
            "overrides": [
              {
                "files": ["Sources/Legacy/**"],
                "rules": ["build/duplicate-compilation"],
              },
            ],
            "findings": [
              {
                "id": "build/third-party-source::lottie-ios",
                "reason": "Waiting for vendor xcframework",
                "expires": "2027-01-15",
              },
            ],
          },
          "thresholds": {
            "oversizedModuleShare": 0.12,
            "generatedCodeMinLines": 8000,
          },
        }
        """

        let config = try DoctorConfig.parse(text: raw, sourcePath: "/tmp/doctor.config.jsonc")
        #expect(config.schemaURL == "https://arjunrawal1.github.io/swift-doctor/schemas/doctor.config.schema.json")
        #expect(config.schemes == ["Harbor", "HarborWidget"])
        #expect(config.blocking == .warning)
        #expect(config.warnings == true)
        #expect(config.categories[.build] == .error)
        #expect(config.rules["build/oversized-module"] == .off)
        #expect(config.rules["macro-toolchain"] == .error)
        #expect(config.ignore.files == ["Sources/Generated/**", "*.pb.swift"])
        #expect(config.ignore.targets == ["LegacyKit"])
        #expect(config.ignore.tags == ["codegen"])
        #expect(config.ignore.overrides.count == 1)
        #expect(config.ignore.findings.count == 1)
        #expect(config.thresholds.oversizedModuleShare == 0.12)
        #expect(config.thresholds.generatedCodeMinLines == 8000)

        // Effective settings precedence
        let registry = RuleRegistry.default
        let oversizedMeta = try #require(registry.rule(matching: "oversized-module")?.metadata)
        let generatedMeta = try #require(registry.rule(matching: "generated-code")?.metadata)
        let macroMeta = try #require(registry.rule(matching: "macro-toolchain")?.metadata)

        #expect(config.effectiveSetting(for: oversizedMeta, registry: registry) == .off) // explicit rule override
        #expect(config.effectiveSetting(for: generatedMeta, registry: registry) == .off) // ignored tag 'codegen'
        #expect(config.effectiveSetting(for: macroMeta, registry: registry) == .error) // short-name rule override

        // Expiry check
        let accepted = config.ignore.findings[0]
        #expect(accepted.isExpired(on: "2026-12-03") == false)
        #expect(accepted.isExpired(on: "2027-01-15") == false)
        #expect(accepted.isExpired(on: "2027-01-16") == true)
    }

    @Test func globMatcherHandlesSingleAndDoubleStar() {
        #expect(GlobMatcher.matches(pattern: "Sources/Generated/**", path: "Sources/Generated/API/Schema.swift"))
        #expect(GlobMatcher.matches(pattern: "**/*.pb.swift", path: "Models.pb.swift"))
        #expect(GlobMatcher.matches(pattern: "**/*.pb.swift", path: "Sources/Proto/User.pb.swift"))
        #expect(!GlobMatcher.matches(pattern: "Sources/*.swift", path: "Sources/Nested/A.swift"))
        #expect(GlobMatcher.matches(pattern: "Sources/*.swift", path: "Sources/A.swift"))
    }

    @Test func configDiscoveryWalksUpDirectoriesAndEditorWritesValidJSON() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-cfg-\(UUID().uuidString)")
        let nested = root.appendingPathComponent("Apps/Mobile")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let written = try DoctorConfigEditor.setRule("build/oversized-module", setting: .off, in: root.path)
        _ = try DoctorConfigEditor.setCategory(.build, setting: .warn, in: root.path)
        _ = try DoctorConfigEditor.ignoreTag("macros", in: root.path)

        let discovered = DoctorConfig.discover(startingAt: nested.path)
        #expect(discovered == written)

        let loaded = try DoctorConfig.load(startingAt: nested.path)
        #expect(loaded.rules["build/oversized-module"] == .off)
        #expect(loaded.categories[.build] == .warn)
        #expect(loaded.ignore.tags == ["macros"])

        _ = try DoctorConfigEditor.unignoreTag("macros", in: root.path)
        let afterUnignore = try DoctorConfig.load(startingAt: nested.path)
        #expect(afterUnignore.ignore.tags.isEmpty)
    }

    @Test func invalidConfigThrowsConfigError() {
        #expect(throws: ConfigError.self) {
            _ = try DoctorConfig.parse(text: "{ \"blocking\": \"invalid\" }")
        }
        #expect(throws: ConfigError.self) {
            _ = try DoctorConfig.parse(text: "{ \"categories\": { \"NotAPillar\": \"off\" } }")
        }
        #expect(throws: ConfigError.self) {
            _ = try DoctorConfig.parse(text: "{ \"ignore\": { \"findings\": [{ \"id\": \"x\", \"expires\": \"not-a-date\" }] } }")
        }
        #expect(throws: ConfigError.self) {
            _ = try DoctorConfig.parse(text: "[1, 2, 3]")
        }
    }
}
