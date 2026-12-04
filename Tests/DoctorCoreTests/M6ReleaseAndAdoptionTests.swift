import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct M6ReleaseAndAdoptionTests {
    private func makeTempDir(_ tag: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-m6-\(tag)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. install / setup

    @Test func installManagerWritesSelfContainedSkillsHooksAndCIInTempDir() throws {
        let dir = try makeTempDir("install")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Initialize a git directory so --staged-hook can install .git/hooks/pre-commit.
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git/hooks"), withIntermediateDirectories: true)

        // Dry run creates nothing on disk.
        let dry = try InstallManager.run(InstallManager.Options(
            directory: dir.path,
            dryRun: true,
            agentHooks: true,
            preCommitHook: true,
            installCI: true
        ))
        #expect(dry.dryRun == true)
        #expect(dry.actions.count == 9)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(".cursor/skills/swift-doctor/SKILL.md").path))

        // Real run writes all artifacts cleanly and idempotently.
        let result = try InstallManager.run(InstallManager.Options(
            directory: dir.path,
            dryRun: false,
            agentHooks: true,
            preCommitHook: true,
            installCI: true
        ))
        #expect(result.actions.count == 9)

        let cursorSkill = try String(contentsOf: dir.appendingPathComponent(".cursor/skills/swift-doctor/SKILL.md"), encoding: .utf8)
        let claudeSkill = try String(contentsOf: dir.appendingPathComponent(".claude/skills/swift-doctor/SKILL.md"), encoding: .utf8)
        let agentsSkill = try String(contentsOf: dir.appendingPathComponent(".agents/skills/swift-doctor/SKILL.md"), encoding: .utf8)
        #expect(cursorSkill == claudeSkill)
        #expect(cursorSkill == agentsSkill)
        #expect(cursorSkill.contains("swift-doctor --json"))
        #expect(cursorSkill.contains("swift-doctor why"))

        let cursorHooksJSON = try String(contentsOf: dir.appendingPathComponent(".cursor/hooks.json"), encoding: .utf8)
        let cursorHooksObj = try JSONC.parseNodeObject(cursorHooksJSON)
        #expect(cursorHooksObj["version"] == .integer(1))
        #expect(cursorHooksJSON.contains(".cursor/hooks/swift-doctor-check.sh"))

        let claudeSettingsJSON = try String(contentsOf: dir.appendingPathComponent(".claude/settings.json"), encoding: .utf8)
        _ = try JSONC.parseNodeObject(claudeSettingsJSON)
        #expect(claudeSettingsJSON.contains(".claude/hooks/swift-doctor-check.sh"))
        #expect(claudeSettingsJSON.contains("PostToolUse"))

        let preCommit = try String(contentsOf: dir.appendingPathComponent(".git/hooks/pre-commit"), encoding: .utf8)
        #expect(preCommit.contains("swift-doctor --staged"))

        let workflow = try String(contentsOf: dir.appendingPathComponent(".github/workflows/swift-doctor.yml"), encoding: .utf8)
        #expect(workflow.contains("arjunrawal1/swift-doctor@v0"))
        #expect(workflow.contains("blocking: none"))

        // Second run is idempotent on pre-commit hook and agent hook configs.
        let second = try InstallManager.run(InstallManager.Options(directory: dir.path, agentHooks: true, preCommitHook: true))
        #expect(second.actions.contains { $0.kind == "git-hook:pre-commit" && $0.status == "unchanged" })
        #expect(second.actions.contains { $0.kind == "agent-hook-config:cursor" && $0.status == "unchanged" })
        #expect(second.actions.contains { $0.kind == "agent-hook-config:claude" && $0.status == "unchanged" })
    }

    // MARK: - 2. ci install | config | upgrade

    @Test func ciWorkflowManagerInstallConfigAndUpgradeWorkEndToEnd() throws {
        let dir = try makeTempDir("ci")
        defer { try? FileManager.default.removeItem(at: dir) }

        let installed = try CIWorkflowManager.install(in: dir.path)
        #expect(installed.action == "created")
        #expect(installed.config.blocking == .none)
        #expect(installed.config.scope == "lines")
        #expect(installed.config.comment == true)
        #expect(installed.config.reviewComments == true)
        #expect(installed.config.commitStatus == true)

        let configured = try CIWorkflowManager.updateConfig(
            in: dir.path,
            blocking: .error,
            scope: "files",
            comment: true,
            reviewComments: false,
            commitStatus: true
        )
        #expect(configured.action == "updated")
        #expect(configured.config.blocking == .error)
        #expect(configured.config.scope == "files")
        #expect(configured.config.reviewComments == false)

        let upgraded = try CIWorkflowManager.upgrade(in: dir.path, toVersion: "v2")
        #expect(upgraded.config.actionVersion == "v2")
        #expect(upgraded.config.blocking == .error) // preserves existing config!
        #expect(upgraded.content.contains("arjunrawal1/swift-doctor@v2"))
    }

    // MARK: - 3. Static docs generator (all 54 rule pages + llms.txt + schemas)

    @Test func docsGeneratorEmitsAllFiftyFourRulePagesSchemasAndLLMsTxt() throws {
        let dir = try makeTempDir("docs")
        defer { try? FileManager.default.removeItem(at: dir) }

        let packageRoot = Fixtures.root.deletingLastPathComponent()
        let schemasDir = packageRoot.appendingPathComponent("Schemas").path
        let out = try DocsGenerator.generate(into: dir.path, registry: .default, schemasDirectory: schemasDir)

        #expect(out.rulePageCount == 54)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("index.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("quick-start.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("cli.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("configuration.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("ci.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("compare.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("faq.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("corpus.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("guides/slow-xcode-builds.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("guides/swiftui-concurrency-ci.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("guides/coding-agents.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("rules/index.html").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("robots.txt").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("sitemap.xml").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("llms.txt").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("llms-full.txt").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("schemas/doctor.config.schema.json").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("schemas/report.schema.json").path))

        let llmsTxt = try String(contentsOf: dir.appendingPathComponent("llms.txt"), encoding: .utf8)
        let llmsFullTxt = try String(contentsOf: dir.appendingPathComponent("llms-full.txt"), encoding: .utf8)
        #expect(llmsTxt.contains("compare.html"))
        #expect(llmsTxt.contains("faq.html"))
        #expect(llmsTxt.contains("llms-full.txt"))
        #expect(llmsFullTxt.contains("schemaVersion: 1"))

        for rule in RuleRegistry.default.rules {
            let pagePath = dir.appendingPathComponent("rules/\(rule.metadata.id).html").path
            #expect(FileManager.default.fileExists(atPath: pagePath), "Missing rule doc page for \(rule.metadata.id)")
            #expect(rule.metadata.docs == "https://arjunrawal1.github.io/swift-doctor/rules/\(rule.metadata.id).html")
            #expect(llmsTxt.contains(rule.metadata.id), "llms.txt missing \(rule.metadata.id)")
            #expect(llmsFullTxt.contains(rule.metadata.id), "llms-full.txt missing \(rule.metadata.id)")
        }

        let robotsTxt = try String(contentsOf: dir.appendingPathComponent("robots.txt"), encoding: .utf8)
        for token in ["OAI-SearchBot", "ChatGPT-User", "GPTBot", "ClaudeBot", "Claude-SearchBot", "PerplexityBot", "Google-Extended", "Applebot-Extended"] {
            #expect(robotsTxt.contains("User-agent: \(token)"))
        }
        #expect(robotsTxt.contains("Sitemap: \(DocsGenerator.siteBaseURL)/sitemap.xml"))

        let sitemap = try String(contentsOf: dir.appendingPathComponent("sitemap.xml"), encoding: .utf8)
        #expect(sitemap.contains("<loc>\(DocsGenerator.siteBaseURL)/</loc>"))
        #expect(sitemap.contains("<loc>\(DocsGenerator.siteBaseURL)/compare.html</loc>"))
        #expect(sitemap.contains("<loc>\(DocsGenerator.siteBaseURL)/faq.html</loc>"))
        #expect(sitemap.contains("<loc>\(DocsGenerator.siteBaseURL)/guides/slow-xcode-builds.html</loc>"))
        #expect(sitemap.contains("<lastmod>2026-11-25</lastmod>"))
        #expect(sitemap.contains("<lastmod>2026-12-03</lastmod>"))
        #expect(sitemap.contains("<lastmod>2026-12-04</lastmod>"))

        let indexHTML = try String(contentsOf: dir.appendingPathComponent("index.html"), encoding: .utf8)
        #expect(indexHTML.contains(#"<link rel="canonical" href="\#(DocsGenerator.siteBaseURL)/">"#))
        #expect(indexHTML.contains("$0 USD"))
        #expect(indexHTML.contains(#""@type": "SoftwareApplication""#))
        #expect(indexHTML.contains(#""price": "0""#))

        let faqHTML = try String(contentsOf: dir.appendingPathComponent("faq.html"), encoding: .utf8)
        #expect(faqHTML.contains(#"<link rel="canonical" href="\#(DocsGenerator.siteBaseURL)/faq.html">"#))
        #expect(faqHTML.contains(#""@type": "FAQPage""#))

        let compareHTML = try String(contentsOf: dir.appendingPathComponent("compare.html"), encoding: .utf8)
        #expect(compareHTML.contains(#"<link rel="canonical" href="\#(DocsGenerator.siteBaseURL)/compare.html">"#))
        #expect(compareHTML.contains("SwiftLint"))
        #expect(compareHTML.contains("Periphery"))
        #expect(compareHTML.contains(#""@type": "TechArticle""#))

        for rel in ["index.html", "compare.html", "faq.html", "guides/slow-xcode-builds.html", "guides/swiftui-concurrency-ci.html", "guides/coding-agents.html", "rules/build/third-party-source.html"] {
            let html = try String(contentsOf: dir.appendingPathComponent(rel), encoding: .utf8)
            let blocks = Self.extractJSONLDBlocks(from: html)
            #expect(!blocks.isEmpty, "Expected JSON-LD on \(rel)")
            for block in blocks {
                let data = try #require(block.data(using: .utf8))
                _ = try JSONSerialization.jsonObject(with: data)
            }
        }

        let corpusHTML = try String(contentsOf: dir.appendingPathComponent("corpus.html"), encoding: .utf8)
        #expect(corpusHTML.contains("apple/swift-argument-parser"))
        #expect(corpusHTML.contains("Alamofire/Alamofire"))
        #expect(corpusHTML.contains("kickstarter/ios-oss"))
        #expect(corpusHTML.contains("wikimedia/wikipedia-ios"))
        #expect(corpusHTML.contains("Dimillian/IceCubesApp"))
        #expect(corpusHTML.contains("class=\"table-wrap\""))
        #expect(corpusHTML.contains("https://github.com/arjunrawal1/swift-doctor"))
    }

    // MARK: - 3b. Terminal Next footer and project name resolution

    @Test func terminalReportUsesConciseWhyRankAndProjectName() throws {
        try #require(TestEnvironment.swiftPath != nil)
        let model = try ModelLoader.load(TestEnvironment.options(fixture: "build-issues"))
        let engine = AnalysisEngine(registry: .default)
        let report = try engine.analyze(model: model, schemes: ["Harbor"], configuration: "Debug")
        #expect(report.projectName == model.project.name)

        let rendered = TerminalReport.render(report, options: TerminalReport.Options(color: false))
        #expect(rendered.contains("Next: "))
        #expect(rendered.contains("swift-doctor why 1"))
        #expect(!rendered.contains("swift-doctor why build/third-party-source::"))

        let colorRendered = TerminalReport.render(report, options: TerminalReport.Options(color: true, isCodingAgent: false))
        #expect(colorRendered.contains("┌─────┐"))
        #expect(colorRendered.contains("█"))
        #expect(colorRendered.contains("swift-doctor why 1"))
    }

    @Test func multiSchemeSummaryDeduplicatesSharedFileFindings() throws {
        let dir = try makeTempDir("multischeme-dedup")
        defer { try? FileManager.default.removeItem(at: dir) }

        let sharedFile = dir.appendingPathComponent("Sources/SharedUI/CryptoHelper.swift")
        try FileManager.default.createDirectory(at: sharedFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        import CryptoKit
        import Foundation

        func sharedHash(_ input: Data?) -> String {
            let data = input!
            return Insecure.MD5.hash(data: data).description
        }
        """.write(to: sharedFile, atomically: true, encoding: .utf8)

        let sharedID = ModuleID.project("SharedUI")
        let appID = ModuleID.project("MainApp")
        let widgetID = ModuleID.project("StatusWidget")

        let sharedMod = Module(
            id: sharedID,
            origin: .project,
            kind: .framework,
            platform: "ios",
            sources: [SourceFile(path: sharedFile.path, language: .swift)]
        )
        let appMod = Module(
            id: appID,
            origin: .project,
            kind: .application,
            platform: "ios",
            dependencies: [ModuleDependency(module: sharedID)]
        )
        let widgetMod = Module(
            id: widgetID,
            origin: .project,
            kind: .appExtension,
            platform: "ios",
            dependencies: [ModuleDependency(module: sharedID)]
        )

        let model = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "MultiApp", files: []),
            modules: [sharedID: sharedMod, appID: appMod, widgetID: widgetMod],
            schemes: [
                SchemeDescription(name: "MainApp", targets: [appID]),
                SchemeDescription(name: "StatusWidget", targets: [widgetID]),
            ],
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )

        let engine = AnalysisEngine(registry: .default)
        let report = try engine.analyze(
            model: model,
            schemes: ["MainApp", "StatusWidget"],
            configuration: "Debug",
            options: AnalysisEngine.Options(categories: [.security, .correctness], noCache: true, noParallel: true)
        )

        // Per-scheme breakdowns keep their full findings intact.
        #expect(report.schemes.count == 2)
        #expect(report.schemes[0].activeFindings.count == 2)
        #expect(report.schemes[1].activeFindings.count == 2)

        // Aggregate summary deduplicates shared (filePath, line, rule) findings across both schemes.
        #expect(report.summary.errorCount == 1)
        #expect(report.summary.warningCount == 1)
        #expect(report.summary.totalDiagnosticCount == 2)
        #expect(report.summary.byCategory[.security]?.errors == 1)
        #expect(report.summary.byCategory[.correctness]?.warnings == 1)

        // Terminal output reflects deduplicated headline counts.
        let terminal = TerminalReport.render(report, options: TerminalReport.Options(color: false))
        #expect(terminal.contains("2 issues"))
        #expect(terminal.contains("Security: 1 error"))
        #expect(terminal.contains("Correctness: 1 warning"))

        // JSON report keeps backwards-compatible summary & per-scheme arrays.
        let jsonText = JSONReport.render(report)
        let jsonObj = try JSONC.parseNodeObject(jsonText)
        guard case let .object(summaryObj) = jsonObj["summary"],
              case let .array(schemesArr) = jsonObj["schemes"],
              case let .array(diagsArr) = jsonObj["diagnostics"]
        else {
            Issue.record("Unexpected JSON structure")
            return
        }
        #expect(summaryObj["errorCount"] == .integer(1))
        #expect(summaryObj["warningCount"] == .integer(1))
        #expect(summaryObj["totalDiagnosticCount"] == .integer(2))
        #expect(diagsArr.count == 2)
        #expect(schemesArr.count == 2)
    }

    // MARK: - 4. CLI install / setup / ci & Homebrew formula renderer

    @Test func cliInstallSetupCiAndHomebrewRendererWorkEndToEnd() throws {
        let binary = try #require(Self.findBinary())
        let dir = try makeTempDir("m6-cli")
        defer { try? FileManager.default.removeItem(at: dir) }

        let setupRes = try Subprocess.run(binary, ["setup", "--yes", "--cwd", dir.path, "--json", "--no-color"], timeout: 30)
        #expect(setupRes.exitCode == 0)
        let setupOut = String(decoding: setupRes.standardOutput, as: UTF8.self)
        #expect(setupOut.contains(#""ok": true"#))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".cursor/skills/swift-doctor/SKILL.md").path))

        let ciInstall = try Subprocess.run(binary, ["ci", "install", "--cwd", dir.path, "--no-color"], timeout: 30)
        #expect(ciInstall.exitCode == 0)
        let ciConfig = try Subprocess.run(binary, ["ci", "config", "--blocking", "error", "--scope", "files", "--cwd", dir.path, "--no-color"], timeout: 30)
        #expect(ciConfig.exitCode == 0)
        let ciUpgrade = try Subprocess.run(binary, ["ci", "upgrade", "--target-version", "v1", "--cwd", dir.path, "--no-color"], timeout: 30)
        #expect(ciUpgrade.exitCode == 0)

        let wf = try String(contentsOf: dir.appendingPathComponent(".github/workflows/swift-doctor.yml"), encoding: .utf8)
        #expect(wf.contains("blocking: error"))
        #expect(wf.contains("scope: files"))

        // Homebrew formula renderer script
        let packageRoot = Fixtures.root.deletingLastPathComponent()
        let renderer = packageRoot.appendingPathComponent("Scripts/render-homebrew-formula.sh").path
        let outFormula = dir.appendingPathComponent("swift-doctor.rb").path
        let renderRes = try Subprocess.run(
            "/bin/bash",
            [
                renderer,
                "--version", "0.2.0",
                "--macos-sha256", String(repeating: "a", count: 64),
                "--linux-x64-sha256", String(repeating: "b", count: 64),
                "--linux-arm64-sha256", String(repeating: "c", count: 64),
                "--out", outFormula,
            ],
            timeout: 30
        )
        #expect(renderRes.exitCode == 0)
        let renderedRuby = try String(contentsOfFile: outFormula, encoding: .utf8)
        #expect(renderedRuby.contains(#"version "0.2.0""#))
        #expect(renderedRuby.contains("swift-doctor-macos-universal.tar.gz"))
        #expect(renderedRuby.contains("swift-doctor-linux-x86_64.tar.gz"))
        #expect(renderedRuby.contains("swift-doctor-linux-aarch64.tar.gz"))
        #expect(renderedRuby.contains("rules list --no-color"))
    }

    private static func extractJSONLDBlocks(from html: String) -> [String] {
        let marker = #"<script type="application/ld+json">"#
        let endMarker = "</script>"
        var results = [String]()
        var searchStart = html.startIndex
        while let openRange = html.range(of: marker, range: searchStart..<html.endIndex),
              let closeRange = html.range(of: endMarker, range: openRange.upperBound..<html.endIndex)
        {
            results.append(String(html[openRange.upperBound..<closeRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
            searchStart = closeRange.upperBound
        }
        return results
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
