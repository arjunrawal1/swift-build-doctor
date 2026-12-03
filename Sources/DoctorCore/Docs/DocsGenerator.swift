import Foundation

/// Deterministic static documentation site generator sourced directly from `RuleRegistry.default`.
/// Emits HTML pages for Quick Start, CLI, Configuration, CI, Corpus, all 54 rules, JSON Schemas, and `llms.txt`.
public enum DocsGenerator {
    public struct CorpusRow: Sendable {
        public let repo: String
        public let commit: String
        public let layout: String
        public let files: Int
        public let warmTime: String
        public let overall: Int
        public let label: String
        public let build: Int
        public let performance: Int
        public let correctness: Int
        public let architecture: Int
        public let security: Int
        public let accessibility: String
    }

    /// Verified 5-repo pinned open-source corpus results (3 December 2026).
    public static let pinnedCorpus: [CorpusRow] = [
        CorpusRow(repo: "apple/swift-argument-parser", commit: "56a2bc5f", layout: "Pure Package.swift", files: 96, warmTime: "0.04s", overall: 98, label: "Good", build: 100, performance: 100, correctness: 92, architecture: 96, security: 100, accessibility: "n/a"),
        CorpusRow(repo: "Alamofire/Alamofire", commit: "e2b7fd32", layout: ".xcodeproj + Package.swift", files: 44, warmTime: "0.06s", overall: 96, label: "Good", build: 100, performance: 100, correctness: 83, architecture: 100, security: 97, accessibility: "n/a"),
        CorpusRow(repo: "kickstarter/ios-oss", commit: "b6538795", layout: ".xcodeproj + 7 local SPM", files: 3044, warmTime: "0.34s", overall: 89, label: "Fair", build: 92, performance: 88, correctness: 81, architecture: 88, security: 100, accessibility: "90"),
        CorpusRow(repo: "wikimedia/wikipedia-ios", commit: "102c87c0", layout: ".xcodeproj + 4 local SPM", files: 1376, warmTime: "0.53s", overall: 87, label: "Fair", build: 100, performance: 82, correctness: 72, architecture: 90, security: 90, accessibility: "87"),
        CorpusRow(repo: "Dimillian/IceCubesApp", commit: "98098b9c", layout: ".xcodeproj + 13 local SPM", files: 1498, warmTime: "0.13s", overall: 85, label: "Fair", build: 97, performance: 83, correctness: 72, architecture: 91, security: 91, accessibility: "73"),
    ]

    public struct Output: Sendable {
        public let outputDirectory: String
        public let rulePageCount: Int
        public let totalFileCount: Int
    }

    public static func generate(
        into outputDirectory: String,
        registry: RuleRegistry = .default,
        schemasDirectory: String? = nil
    ) throws -> Output {
        let fm = FileManager.default
        let root = Paths.normalize(outputDirectory)
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)

        var fileCount = 0
        func write(_ relative: String, _ content: String) throws {
            let dest = Paths.join(root, relative)
            try fm.createDirectory(atPath: Paths.parent(dest), withIntermediateDirectories: true)
            try content.write(toFile: dest, atomically: true, encoding: .utf8)
            fileCount += 1
        }

        try write("styles.css", stylesheet)
        try write("index.html", renderHome(registry: registry))
        try write("quick-start.html", renderQuickStart())
        try write("cli.html", renderCLI())
        try write("configuration.html", renderConfiguration())
        try write("ci.html", renderCI())
        try write("corpus.html", renderCorpus())
        try write("rules/index.html", renderRulesIndex(registry: registry))

        // One generated page per rule for all 54 rules.
        var rulePages = 0
        for rule in registry.rules {
            let m = rule.metadata
            try write("rules/\(m.id).html", renderRulePage(m))
            rulePages += 1
        }

        // Copy JSON Schemas if directory is supplied.
        if let schemasDirectory, Paths.isDirectory(schemasDirectory) {
            for name in ["doctor.config.schema.json", "report.schema.json"] {
                let src = Paths.join(schemasDirectory, name)
                if let text = try? String(contentsOfFile: src, encoding: .utf8) {
                    try write("schemas/\(name)", text)
                }
            }
        }

        // LLM-friendly complete documentation index.
        try write("llms.txt", renderLLMsTxt(registry: registry))

        return Output(outputDirectory: root, rulePageCount: rulePages, totalFileCount: fileCount)
    }

    private static func layout(title: String, depth: Int, active: String, body: String) -> String {
        let prefix = depth == 0 ? "" : String(repeating: "../", count: depth)
        let navItems: [(id: String, label: String, href: String)] = [
            ("home", "Overview", "\(prefix)index.html"),
            ("quick-start", "Quick Start", "\(prefix)quick-start.html"),
            ("rules", "Rules (54)", "\(prefix)rules/index.html"),
            ("cli", "CLI", "\(prefix)cli.html"),
            ("configuration", "Config", "\(prefix)configuration.html"),
            ("ci", "CI Action", "\(prefix)ci.html"),
            ("corpus", "Corpus", "\(prefix)corpus.html"),
        ]
        let navHTML = navItems.map { item in
            let cls = item.id == active ? " class=\"active\"" : ""
            return "<a href=\"\(item.href)\"\(cls)>\(escapeHTML(item.label))</a>"
        }.joined(separator: "\n          ") + "\n          <a href=\"https://github.com/arjunrawal1/swift-doctor\" rel=\"noopener\">GitHub</a>"

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(escapeHTML(title)) — swift-doctor</title>
          <meta name="description" content="Local, offline-by-default 6-pillar health diagnostic CLI for Swift and Xcode codebases.">
          <meta property="og:title" content="\(escapeHTML(title)) — swift-doctor">
          <meta property="og:description" content="Local, offline-by-default 6-pillar health diagnostic CLI for Swift and Xcode codebases.">
          <meta property="og:type" content="website">
          <link rel="stylesheet" href="\(prefix)styles.css">
        </head>
        <body>
          <header class="site-header">
            <div class="container header-inner">
              <a class="brand" href="\(prefix)index.html">swift-doctor</a>
              <nav class="nav">
                \(navHTML)
              </nav>
            </div>
          </header>
          <main class="container content">
            \(body)
          </main>
          <footer class="site-footer">
            <div class="container">
              <span>swift-doctor · MIT License · Local, offline-by-default Swift &amp; Xcode diagnostics</span>
              <span> · <a href="https://github.com/arjunrawal1/swift-doctor" rel="noopener">GitHub</a> · <a href="\(prefix)llms.txt">llms.txt</a> · <a href="\(prefix)schemas/report.schema.json">Report Schema</a> · <a href="\(prefix)schemas/doctor.config.schema.json">Config Schema</a></span>
            </div>
          </footer>
        </body>
        </html>
        """
    }

    private static func renderHome(registry: RuleRegistry) -> String {
        let pillarRows = Pillar.allCases.map { pillar in
            let count = registry.filtered(category: pillar).count
            let weightPct = Int((pillar.defaultWeight * 100).rounded())
            return "<tr><td><strong>\(escapeHTML(pillar.rawValue))</strong></td><td><code>\(pillar.namespace)/*</code></td><td>\(weightPct)%</td><td>\(count)</td></tr>"
        }.joined(separator: "\n")

        let body = """
        <h1>swift-doctor</h1>
        <p class="lead">A fast, offline-by-default diagnostic CLI that scores Swift and Xcode codebases from 0 to 100 across six outcome-driven pillars — with zero build required and zero telemetry.</p>
        <pre><code># Run directly via npx (prebuilt native binary, no install script)
        npx -y swift-doctor@latest

        # Or install via Homebrew (macOS universal &amp; Linux x86_64/arm64)
        brew install arjunrawal1/tap/swift-doctor</code></pre>
        <h2>Six Pillars, \(registry.rules.count) Starter Rules</h2>
        <div class="table-wrap"><table>
          <thead><tr><th>Pillar</th><th>Namespace</th><th>Weight</th><th>Rules</th></tr></thead>
          <tbody>
            \(pillarRows)
          </tbody>
        </table></div>
        <h2>Key Properties</h2>
        <ul>
          <li><strong>Zero setup &amp; offline by default:</strong> reads XcodeGen specs, <code>.xcodeproj</code>, and standalone <code>Package.swift</code> repos on macOS and Linux without compiling or making network calls (unless <code>--fetch</code> or <code>--online</code> is passed).</li>
          <li><strong>Honest local 0–100 score:</strong> weighted mean across active applicable pillars with top-3 fix score projections and transparent JSON math.</li>
          <li><strong>Built for engineers and coding agents:</strong> concise terminal reports, <code>why &lt;file:line&gt;</code> code frames, schema-validated JSON, <code>swift-doctor install</code> agent skills, and a drop-in GitHub Action.</li>
        </ul>
        <p><a href="quick-start.html">Read the Quick Start →</a> · <a href="rules/index.html">Browse all \(registry.rules.count) rules →</a> · <a href="corpus.html">View Open-Source Corpus scores →</a></p>
        """
        return layout(title: "Overview", depth: 0, active: "home", body: body)
    }

    private static func renderQuickStart() -> String {
        let body = """
        <h1>Quick Start</h1>
        <h2>1. Run a Scan</h2>
        <pre><code># Run directly via npx (prebuilt native binary)
        npx -y swift-doctor@latest

        # Or install via Homebrew (macOS &amp; Linux)
        brew install arjunrawal1/tap/swift-doctor
        swift-doctor</code></pre>
        <h2>Target a Scheme, Build Log, or Finding</h2>
        <pre><code># Target a specific Xcode scheme with full output
        swift-doctor ./MyApp --scheme App --verbose

        # Calibrate Build Time with an xcodebuild text log
        swift-doctor ./MyApp --scheme App --build-log ci-build.log --json

        # Inspect top finding or any file:line with source code frame and fix steps
        swift-doctor why 1
        swift-doctor why Sources/App/FeedView.swift:42</code></pre>
        <h2>2. Install for AI Coding Agents</h2>
        <pre><code># Install the self-contained skill for Cursor, Claude Code, and Codex (.agents/skills)
        npx -y swift-doctor@latest install --yes</code></pre>
        <h2>3. Run in CI</h2>
        <pre><code># Add the advisory GitHub Actions PR workflow
        npx -y swift-doctor@latest ci install</code></pre>
        """
        return layout(title: "Quick Start", depth: 0, active: "quick-start", body: body)
    }

    private static func renderCLI() -> String {
        let body = """
        <h1>CLI Reference</h1>
        <h2>Primary Commands</h2>
        <div class="table-wrap"><table>
          <thead><tr><th>Command</th><th>Description</th></tr></thead>
          <tbody>
            <tr><td><code>swift-doctor [path]</code></td><td>Run a 6-pillar scan, compute the 0–100 score, and print ranked findings.</td></tr>
            <tr><td><code>swift-doctor measure [path] --scheme &lt;name&gt;</code></td><td>Run clean + incremental <code>xcodebuild</code> builds on macOS (or <code>--print</code> on any OS).</td></tr>
            <tr><td><code>swift-doctor why &lt;1 | file:line | id&gt;</code></td><td>Inspect full evidence, source code frame, scoring math, and step-by-step fix.</td></tr>
            <tr><td><code>swift-doctor rules list|explain|set|enable|disable|category|ignore-tag|unignore-tag</code></td><td>Browse, explain, or configure rules in <code>doctor.config.json</code>.</td></tr>
            <tr><td><code>swift-doctor install</code> (alias <code>setup</code>)</td><td>Install coding-agent skills (Cursor, Claude Code, Codex), optional <code>--agent-hooks</code>, <code>--staged-hook</code>, and <code>--ci</code>.</td></tr>
            <tr><td><code>swift-doctor ci install|config|upgrade</code></td><td>Generate, configure, or upgrade <code>.github/workflows/swift-doctor.yml</code>.</td></tr>
            <tr><td><code>swift-doctor model [path]</code></td><td>Inspect resolved modules, packages, and compiled Swift files.</td></tr>
            <tr><td><code>swift-doctor version</code></td><td>Print version, OS, and CPU architecture.</td></tr>
          </tbody>
        </table></div>
        <h2>Common Scan Flags</h2>
        <ul>
          <li><code>--scheme &lt;name&gt;</code> (repeatable, comma-separated) · <code>--configuration &lt;Debug|Release&gt;</code> · <code>--project &lt;path&gt;</code></li>
          <li><code>--build-log &lt;file&gt;</code> (alias <code>--log</code>) · <code>--incremental-log &lt;file&gt;</code> · <code>--cold-seconds &lt;n&gt;</code> · <code>--incremental-seconds &lt;n&gt;</code></li>
          <li><code>--scope full|files|lines</code> · <code>--staged</code> · <code>--base &lt;ref&gt;</code> · <code>--include-untracked</code></li>
          <li><code>--json</code> · <code>--json-out &lt;path&gt;</code> · <code>--json-compact</code> · <code>--score</code> · <code>--verbose</code></li>
          <li><code>--blocking error|warning|none</code> · <code>--warning-exit-code &lt;code&gt;</code> · <code>--category &lt;pillar&gt;</code> · <code>--no-warnings</code></li>
          <li><code>--no-respect-inline-disables</code> · <code>--no-cache</code> · <code>--no-parallel</code> · <code>--max-duration &lt;s&gt;</code> · <code>--no-color</code></li>
          <li><code>--checkouts &lt;dir&gt;</code> · <code>--fetch</code> (opt-in checkout download) · <code>--online</code> (opt-in GitHub Release XCFramework lookup)</li>
        </ul>
        """
        return layout(title: "CLI Reference", depth: 0, active: "cli", body: body)
    }

    private static func renderConfiguration() -> String {
        let body = """
        <h1>Configuration</h1>
        <p><code>swift-doctor</code> walks up from the scanned directory to find <code>doctor.config.json</code> or <code>doctor.config.jsonc</code> (comments and trailing commas supported). CLI flags always override config values.</p>
        <pre><code>{
          "$schema": "https://arjunrawal1.github.io/swift-doctor/schemas/doctor.config.schema.json",
          "schemes": ["App"],
          "blocking": "error",
          "categories": {
            "Build": "error",
            "Performance": "warn",
            "Correctness": "error",
            "Architecture": "warn",
            "Security": "error",
            "Accessibility": "warn"
          },
          "rules": {
            "correctness/force-unwrap-production": "warn"
          },
          "ignore": {
            "files": ["Generated/**"],
            "targets": ["LegacyMocks"],
            "tags": [],
            "findings": [
              { "id": "build/always-run-script::swiftgen", "reason": "Migrating to build plugin", "expires": "2027-03-01" }
            ]
          }
        }</code></pre>
        <h2>Inline Disables</h2>
        <p>Suppress individual <code>file-level</code> findings in Swift source with <code>// swift-doctor-disable-next-line &lt;rule-id&gt; -- &lt;reason&gt;</code> or block directives <code>// swift-doctor-disable</code> / <code>// swift-doctor-enable</code>. Inline-suppressed findings leave active reports and CI gates while remaining counted in the 0–100 score (neutralize with <code>--no-respect-inline-disables</code>).</p>
        <p>Download the <a href="schemas/doctor.config.schema.json">Config JSON Schema</a> and <a href="schemas/report.schema.json">Report JSON Schema</a>.</p>
        """
        return layout(title: "Configuration", depth: 0, active: "configuration", body: body)
    }

    private static func renderCI() -> String {
        let body = """
        <h1>GitHub Actions CI Integration</h1>
        <p>Install the advisory PR workflow in one command:</p>
        <pre><code>swift-doctor ci install</code></pre>
        <p>This writes <code>.github/workflows/swift-doctor.yml</code> invoking the composite GitHub Action with advisory defaults (<code>blocking: none</code>), sticky PR score comments, inline PR review comments on changed Swift lines, and a commit status check:</p>
        <pre><code>\(escapeHTML(CIWorkflowManager.renderWorkflow(CIWorkflowManager.Config())))</code></pre>
        <p>Update settings any time with <code>swift-doctor ci config --blocking error --scope lines</code> or bump the Action version with <code>swift-doctor ci upgrade</code>.</p>
        """
        return layout(title: "CI Integration", depth: 0, active: "ci", body: body)
    }

    private static func renderCorpus() -> String {
        let rows = pinnedCorpus.map { r in
            """
            <tr>
              <td><code>\(escapeHTML(r.repo))</code></td>
              <td><code>\(escapeHTML(r.commit))</code></td>
              <td>\(escapeHTML(r.layout))</td>
              <td>\(r.files)</td>
              <td>\(escapeHTML(r.warmTime))</td>
              <td><strong>\(r.overall) \(escapeHTML(r.label))</strong></td>
              <td>\(r.build)</td>
              <td>\(r.performance)</td>
              <td>\(r.correctness)</td>
              <td>\(r.architecture)</td>
              <td>\(r.security)</td>
              <td>\(escapeHTML(r.accessibility))</td>
            </tr>
            """
        }.joined(separator: "\n")

        let body = """
        <h1>Open-Source Corpus Scores</h1>
        <p>Pinned open-source Swift repositories measured with <code>swift-doctor</code> on Linux x86_64 (static musl binary, warm cache):</p>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Repository</th><th>Commit</th><th>Layout</th><th>Swift Files</th><th>Warm</th>
              <th>Score</th><th>Build</th><th>Perf</th><th>Corr</th><th>Arch</th><th>Sec</th><th>A11y</th>
            </tr>
          </thead>
          <tbody>
            \(rows)
          </tbody>
        </table></div>
        <p>Headless packages without SwiftUI or UIKit targets (<code>swift-argument-parser</code>, <code>Alamofire</code>) automatically mark <code>Accessibility</code> as <code>n/a</code> and re-normalize weights across the remaining five pillars.</p>
        """
        return layout(title: "Open-Source Corpus", depth: 0, active: "corpus", body: body)
    }

    private static func renderRulesIndex(registry: RuleRegistry) -> String {
        var sections = [String]()
        for pillar in Pillar.allCases {
            let rules = registry.filtered(category: pillar)
            let rows = rules.map { rule in
                let m = rule.metadata
                let tags = m.tags.map { "<span class=\"tag\">\(escapeHTML($0))</span>" }.joined(separator: " ")
                return """
                <tr>
                  <td><a href="\(escapeHTML(m.id)).html"><code>\(escapeHTML(m.id))</code></a></td>
                  <td>\(escapeHTML(m.title))</td>
                  <td><span class="sev sev-\(m.defaultSeverity.rawValue)">\(m.defaultSeverity.rawValue)</span></td>
                  <td>\(m.scopeSupport.rawValue)</td>
                  <td>\(tags)</td>
                </tr>
                """
            }.joined(separator: "\n")
            sections.append("""
            <h2>\(escapeHTML(pillar.rawValue)) (\(rules.count) rules · weight \(Int((pillar.defaultWeight * 100).rounded()))%)</h2>
            <div class="table-wrap"><table>
              <thead><tr><th>Rule ID</th><th>Title</th><th>Default</th><th>Scope</th><th>Tags</th></tr></thead>
              <tbody>
                \(rows)
              </tbody>
            </table></div>
            """)
        }

        let body = """
        <h1>Diagnostic Rules (\(registry.rules.count))</h1>
        <p>Every rule targets high-signal build, runtime, concurrency, architecture, security, or accessibility outcomes with zero formatting or whitespace nitpicks.</p>
        \(sections.joined(separator: "\n"))
        """
        return layout(title: "Rules", depth: 1, active: "rules", body: body)
    }

    private static func renderRulePage(_ m: RuleMetadata) -> String {
        let tags = m.tags.map { "<code>\(escapeHTML($0))</code>" }.joined(separator: ", ")
        let needs = m.needs.map { "<code>\(escapeHTML($0.rawValue))</code>" }.joined(separator: ", ")
        let fixes = m.fixKinds.map { "<code>\(escapeHTML($0))</code>" }.joined(separator: ", ")
        let shortName = m.id.split(separator: "/", maxSplits: 1).last.map(String.init) ?? m.id

        let body = """
        <p class="breadcrumb"><a href="../index.html">Rules</a> / \(escapeHTML(m.category.rawValue)) / <code>\(escapeHTML(shortName))</code></p>
        <h1><code>\(escapeHTML(m.id))</code></h1>
        <p class="lead">\(escapeHTML(m.title))</p>
        <table>
          <tbody>
            <tr><th>Pillar</th><td>\(escapeHTML(m.category.rawValue))</td></tr>
            <tr><th>Default Severity</th><td><span class="sev sev-\(m.defaultSeverity.rawValue)">\(m.defaultSeverity.rawValue)</span></td></tr>
            <tr><th>Confidence</th><td>\(m.confidence.rawValue)</td></tr>
            <tr><th>Scope</th><td><code>\(m.scopeSupport.rawValue)</code></td></tr>
            <tr><th>Scored</th><td>\(m.scored ? "Yes" : "No (informational / cost shown)")</td></tr>
            <tr><th>Required Inputs</th><td>\(needs)</td></tr>
            <tr><th>Tags</th><td>\(tags)</td></tr>
            <tr><th>Fix Kinds</th><td>\(fixes)</td></tr>
            <tr><th>Since</th><td>\(escapeHTML(m.since))</td></tr>
          </tbody>
        </table>
        <h2>Why It Matters</h2>
        <p>\(escapeHTML(m.explanation))</p>
        <h2>How To Fix</h2>
        <p>\(escapeHTML(m.recommendation))</p>
        <h2>Configure</h2>
        <pre><code># Disable or change severity in doctor.config.json
        swift-doctor rules set \(escapeHTML(m.id)) off
        swift-doctor rules set \(escapeHTML(m.id)) warn
        swift-doctor rules set \(escapeHTML(m.id)) error</code></pre>
        """
        return layout(title: m.id, depth: 2, active: "rules", body: body)
    }

    private static func renderLLMsTxt(registry: RuleRegistry) -> String {
        var lines = [String]()
        lines.append("# swift-doctor")
        lines.append("")
        lines.append("> Local, offline-by-default Swift and Xcode codebase health diagnostic CLI (6 pillars, \(registry.rules.count) rules, unified 0-100 score, deterministic camelCase JSON).")
        lines.append("")
        lines.append("## Quick Start")
        lines.append("- Run via npx: `npx -y swift-doctor@latest`")
        lines.append("- Install via Homebrew: `brew install arjunrawal1/tap/swift-doctor`")
        lines.append("- JSON report: `swift-doctor --json --blocking none`")
        lines.append("- Inspect finding with code frame: `swift-doctor why 1` or `swift-doctor why <file:line>`")
        lines.append("- Diff-scoped scan: `swift-doctor --scope lines --blocking none` or `swift-doctor --staged`")
        lines.append("- Install coding-agent skill (Cursor, Claude Code, Codex): `npx -y swift-doctor@latest install --yes`")
        lines.append("- Install GitHub Actions CI: `npx -y swift-doctor@latest ci install`")
        lines.append("")
        lines.append("## Documentation Pages")
        lines.append("- Overview: https://arjunrawal1.github.io/swift-doctor/index.html")
        lines.append("- Quick Start: https://arjunrawal1.github.io/swift-doctor/quick-start.html")
        lines.append("- CLI Reference: https://arjunrawal1.github.io/swift-doctor/cli.html")
        lines.append("- Configuration: https://arjunrawal1.github.io/swift-doctor/configuration.html")
        lines.append("- CI Integration: https://arjunrawal1.github.io/swift-doctor/ci.html")
        lines.append("- Open-Source Corpus Scores: https://arjunrawal1.github.io/swift-doctor/corpus.html")
        lines.append("- Config JSON Schema: https://arjunrawal1.github.io/swift-doctor/schemas/doctor.config.schema.json")
        lines.append("- Report JSON Schema: https://arjunrawal1.github.io/swift-doctor/schemas/report.schema.json")
        lines.append("")
        lines.append("## Rules (\(registry.rules.count))")
        for pillar in Pillar.allCases {
            lines.append("")
            lines.append("### \(pillar.rawValue) (weight \(Int((pillar.defaultWeight * 100).rounded()))%)")
            for rule in registry.filtered(category: pillar) {
                let m = rule.metadata
                lines.append("- `\(m.id)` [\(m.defaultSeverity.rawValue), \(m.scopeSupport.rawValue), \(m.confidence.rawValue)]: \(m.title). Fix: \(m.recommendation)")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let stylesheet = """
    :root {
      --bg: #ffffff;
      --fg: #111827;
      --muted: #6b7280;
      --border: #e5e7eb;
      --code-bg: #f3f4f6;
      --accent: #0f766e;
      --err: #b91c1c;
      --warn: #b45309;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #0b0f17;
        --fg: #f3f4f6;
        --muted: #9ca3af;
        --border: #1f2937;
        --code-bg: #111827;
        --accent: #2dd4bf;
        --err: #f87171;
        --warn: #fbbf24;
      }
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      background: var(--bg);
      color: var(--fg);
      line-height: 1.6;
    }
    .container { max-width: 960px; margin: 0 auto; padding: 0 20px; }
    .site-header { border-bottom: 1px solid var(--border); padding: 14px 0; }
    .header-inner { display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 12px; }
    .brand { font-weight: 700; font-size: 1.1rem; color: var(--fg); text-decoration: none; }
    .nav a { color: var(--muted); text-decoration: none; margin-left: 16px; font-size: 0.95rem; }
    .nav a.active, .nav a:hover { color: var(--accent); }
    .content { padding: 32px 20px 56px; }
    .lead { font-size: 1.12rem; color: var(--muted); }
    pre { background: var(--code-bg); border: 1px solid var(--border); border-radius: 8px; padding: 14px 16px; overflow-x: auto; }
    code { font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace; font-size: 0.9em; background: var(--code-bg); padding: 2px 5px; border-radius: 4px; }
    pre code { background: none; padding: 0; }
    .table-wrap { width: 100%; overflow-x: auto; -webkit-overflow-scrolling: touch; margin: 16px 0 28px; }
    .table-wrap table { margin: 0; }
    table { width: 100%; border-collapse: collapse; margin: 16px 0 28px; font-size: 0.93rem; }
    th, td { text-align: left; padding: 8px 10px; border-bottom: 1px solid var(--border); vertical-align: top; }
    th { font-weight: 600; color: var(--muted); }
    a { color: var(--accent); }
    .tag { display: inline-block; font-size: 0.78rem; padding: 1px 6px; border: 1px solid var(--border); border-radius: 999px; color: var(--muted); margin-right: 4px; }
    .sev { font-weight: 600; font-size: 0.82rem; text-transform: uppercase; }
    .sev-error { color: var(--err); }
    .sev-warn { color: var(--warn); }
    .breadcrumb { color: var(--muted); font-size: 0.9rem; }
    .site-footer { border-top: 1px solid var(--border); padding: 20px 0; color: var(--muted); font-size: 0.88rem; }
    """
}
