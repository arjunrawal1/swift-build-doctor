import Foundation

/// Deterministic static documentation site generator sourced directly from `RuleRegistry.default`.
/// Emits HTML pages for Overview, Quick Start, CLI, Configuration, CI, Corpus, Comparisons, FAQ,
/// problem guides, all 54 rules, JSON Schemas, `robots.txt`, `sitemap.xml`, `llms.txt`, and `llms-full.txt`.
public enum DocsGenerator {
    public static let siteBaseURL = "https://arjunrawal1.github.io/swift-doctor"
    public static let repoURL = "https://github.com/arjunrawal1/swift-doctor"
    public static let socialImageURL = "https://raw.githubusercontent.com/arjunrawal1/swift-doctor/main/assets/swift-doctor-demo.png"

    /// Rules whose documentation or behavior changed in v0.2.0 (2026-12-03).
    private static let v020UpdatedRuleIDs: Set<String> = [
        "correctness/foreach-unstable-id",
        "correctness/unmanaged-observer-teardown",
        "security/hardcoded-secret",
        "security/unsafe-webview-or-tls",
        "accessibility/hidden-interactive-control",
    ]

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

    private struct SitemapEntry {
        let loc: String
        let lastmod: String
    }

    private struct FAQItem {
        let question: String
        let answer: String
    }

    private static let faqItems: [FAQItem] = [
        FAQItem(
            question: "How much does swift-doctor cost and what license does it use?",
            answer: "swift-doctor is completely free ($0 USD) and open source under the MIT License. There are no paid tiers, usage caps, API keys, or accounts required for local or CI usage."
        ),
        FAQItem(
            question: "Does swift-doctor compile my Xcode project or upload source code?",
            answer: "No. swift-doctor runs 100% locally and offline by default without invoking xcodebuild or swift build, and it sends zero telemetry or source code over the network. Network calls only occur if you explicitly pass --fetch (to download SwiftPM checkouts pinned in Package.resolved) or --online (to check GitHub Releases for prebuilt XCFrameworks)."
        ),
        FAQItem(
            question: "How is swift-doctor different from SwiftLint, Periphery, and SwiftFormat?",
            answer: "SwiftFormat handles code formatting, SwiftLint enforces configurable style and syntax rules, and Periphery performs compiler-indexed dead-code detection. swift-doctor complements them by focusing on zero-build Xcode build-time diagnostics, SwiftUI performance, Swift 6 concurrency safety, security, and accessibility across 54 high-signal rules with a unified 0-100 health score and built-in coding-agent workflows."
        ),
        FAQItem(
            question: "How does swift-doctor detect slow Xcode and Swift build bottlenecks without compiling?",
            answer: "swift-doctor parses your XcodeGen project.yml, .xcodeproj/project.pbxproj, Package.swift manifests, Package.resolved, and git churn history statically to identify third-party packages compiled from source when official prebuilt XCFrameworks exist, Run Script phases missing input/output paths, slow Debug settings like ONLY_ACTIVE_ARCH = NO or whole-module compilation, duplicate compilation across targets, and high rebuild-fanout modules. For measured seconds and slow type-checking expressions, pass any xcodebuild log with --build-log."
        ),
        FAQItem(
            question: "Does swift-doctor support both standalone Package.swift repos and multi-scheme Xcode apps?",
            answer: "Yes. Running swift-doctor from a repository root automatically detects project.yml (XcodeGen), .xcodeproj, or standalone Package.swift manifests. For multi-scheme Xcode projects, pass --scheme App (or comma-separated --scheme App,Widget) or pass -y / --yes to scan all schemes with deduplicated aggregate counts."
        ),
        FAQItem(
            question: "How do I use swift-doctor with AI coding agents like Cursor, Claude Code, and Codex?",
            answer: "Run npx -y swift-doctor@latest install --yes (or npx skills add arjunrawal1/swift-doctor) to install a self-contained coding-agent skill into .cursor/skills/, .claude/skills/, and .agents/skills/ with zero runtime network dependencies. Add --agent-hooks to wire automatic post-edit verification in .cursor/hooks.json and .claude/settings.json, or run swift-doctor --json --blocking none for deterministic structured diagnostics."
        ),
        FAQItem(
            question: "Can swift-doctor run in GitHub Actions on Linux without macOS runners?",
            answer: "Yes. swift-doctor ships statically linked Linux x86_64 and aarch64 binaries alongside the universal macOS binary. Running swift-doctor ci install creates a GitHub Actions workflow on ubuntu-latest that scans pull request diffs in under a second, posts a sticky PR score summary, adds inline review comments on changed Swift lines, and sets a commit status check without spending macOS CI minutes."
        ),
        FAQItem(
            question: "How is the 0-100 health score calculated?",
            answer: "Each of the six pillars (Build 20%, Performance 20%, Correctness 20%, Architecture 15%, Security 15%, Accessibility 10%) is scored from 0 to 100 based on scored findings and confidence weights, then combined into a weighted mean. Headless SwiftPM libraries without SwiftUI or UIKit targets automatically mark Accessibility as n/a and re-normalize weights across the remaining five pillars."
        ),
        FAQItem(
            question: "How do I suppress an intentional finding or tune rule severities?",
            answer: "Create a doctor.config.json (or doctor.config.jsonc) file or run swift-doctor rules set <rule-id> <off|warn|error> to configure severities, ignored paths, or expiring finding acceptances. For individual file-level Swift findings, add // swift-doctor-disable-next-line <rule-id> -- <reason> directly in source; inline-suppressed findings leave CI gates while remaining transparent in acceptedPoints."
        ),
        FAQItem(
            question: "What platforms and Swift versions are supported?",
            answer: "Prebuilt binaries ship via npm (npx -y swift-doctor@latest) and Homebrew (brew install arjunrawal1/tap/swift-doctor) for macOS universal (Apple Silicon arm64 and Intel x86_64) and static Linux (x86_64 and arm64). Building from source requires Swift 6.0+."
        ),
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
        var sitemapEntries = [SitemapEntry]()

        func write(_ relative: String, _ content: String) throws {
            let dest = Paths.join(root, relative)
            try fm.createDirectory(atPath: Paths.parent(dest), withIntermediateDirectories: true)
            try content.write(toFile: dest, atomically: true, encoding: .utf8)
            fileCount += 1
        }

        func writePage(_ relative: String, lastmod: String, _ content: String) throws {
            try write(relative, content)
            let loc = relative == "index.html" ? "\(siteBaseURL)/" : "\(siteBaseURL)/\(relative)"
            sitemapEntries.append(SitemapEntry(loc: loc, lastmod: lastmod))
        }

        try write("styles.css", stylesheet)
        try writePage("index.html", lastmod: "2026-12-04", renderHome(registry: registry))
        try writePage("quick-start.html", lastmod: "2026-12-04", renderQuickStart())
        try writePage("cli.html", lastmod: "2026-12-04", renderCLI())
        try writePage("configuration.html", lastmod: "2026-12-03", renderConfiguration())
        try writePage("ci.html", lastmod: "2026-12-04", renderCI())
        try writePage("compare.html", lastmod: "2026-12-04", renderCompare())
        try writePage("faq.html", lastmod: "2026-12-04", renderFAQ())
        try writePage("corpus.html", lastmod: "2026-12-03", renderCorpus())
        try writePage("guides/slow-xcode-builds.html", lastmod: "2026-12-04", renderSlowBuildsGuide())
        try writePage("guides/swiftui-concurrency-ci.html", lastmod: "2026-12-04", renderSwiftUIConcurrencyGuide())
        try writePage("guides/coding-agents.html", lastmod: "2026-12-04", renderCodingAgentsGuide())
        try writePage("rules/index.html", lastmod: "2026-12-03", renderRulesIndex(registry: registry))

        // One generated page per rule for all 54 rules.
        var rulePages = 0
        for rule in registry.rules {
            let m = rule.metadata
            let modDate = v020UpdatedRuleIDs.contains(m.id) ? "2026-12-03" : "2026-11-25"
            try writePage("rules/\(m.id).html", lastmod: modDate, renderRulePage(m, lastmod: modDate))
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

        // Technical AEO & coding-agent discovery files.
        try write("robots.txt", renderRobotsTxt())
        try write("sitemap.xml", renderSitemapXML(entries: sitemapEntries))
        try write("llms.txt", renderLLMsTxt(registry: registry))
        try write("llms-full.txt", renderLLMsFullTxt(registry: registry))

        return Output(outputDirectory: root, rulePageCount: rulePages, totalFileCount: fileCount)
    }

    private static func layout(
        title: String,
        description: String,
        canonicalPath: String,
        depth: Int,
        active: String,
        jsonLDBlocks: [String] = [],
        body: String
    ) -> String {
        let prefix = depth == 0 ? "" : String(repeating: "../", count: depth)
        let canonicalURL = canonicalPath.isEmpty ? "\(siteBaseURL)/" : "\(siteBaseURL)/\(canonicalPath)"
        let navItems: [(id: String, label: String, href: String)] = [
            ("home", "Overview", "\(prefix)index.html"),
            ("quick-start", "Quick Start", "\(prefix)quick-start.html"),
            ("rules", "Rules (54)", "\(prefix)rules/index.html"),
            ("cli", "CLI", "\(prefix)cli.html"),
            ("configuration", "Config", "\(prefix)configuration.html"),
            ("ci", "CI", "\(prefix)ci.html"),
            ("compare", "Compare", "\(prefix)compare.html"),
            ("faq", "FAQ", "\(prefix)faq.html"),
            ("corpus", "Corpus", "\(prefix)corpus.html"),
        ]
        let navHTML = navItems.map { item in
            let cls = item.id == active ? " class=\"active\"" : ""
            return "<a href=\"\(item.href)\"\(cls)>\(escapeHTML(item.label))</a>"
        }.joined(separator: "\n          ") + "\n          <a href=\"\(repoURL)\" rel=\"noopener\">GitHub</a>"

        let jsonLDScripts = jsonLDBlocks.map { block in
            let safe = block.replacingOccurrences(of: "</", with: "<\\/")
            return "  <script type=\"application/ld+json\">\n\(safe)\n  </script>"
        }.joined(separator: "\n")
        let headScripts = jsonLDScripts.isEmpty ? "" : "\n\(jsonLDScripts)"

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(escapeHTML(title)) — swift-doctor</title>
          <meta name="description" content="\(escapeHTML(description))">
          <link rel="canonical" href="\(escapeHTML(canonicalURL))">
          <meta property="og:title" content="\(escapeHTML(title)) — swift-doctor">
          <meta property="og:description" content="\(escapeHTML(description))">
          <meta property="og:type" content="website">
          <meta property="og:url" content="\(escapeHTML(canonicalURL))">
          <meta property="og:image" content="\(socialImageURL)">
          <meta name="twitter:card" content="summary_large_image">
          <meta name="twitter:title" content="\(escapeHTML(title)) — swift-doctor">
          <meta name="twitter:description" content="\(escapeHTML(description))">
          <meta name="twitter:image" content="\(socialImageURL)">
          <link rel="stylesheet" href="\(prefix)styles.css">\(headScripts)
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
              <span>swift-doctor · Free ($0 USD, MIT License) · Local, offline-by-default Swift &amp; Xcode diagnostics</span>
              <span> · <a href="\(repoURL)" rel="noopener">GitHub</a> · <a href="\(prefix)compare.html">Compare</a> · <a href="\(prefix)faq.html">FAQ</a> · <a href="\(prefix)llms.txt">llms.txt</a> · <a href="\(prefix)llms-full.txt">llms-full.txt</a> · <a href="\(prefix)schemas/report.schema.json">Report Schema</a> · <a href="\(prefix)schemas/doctor.config.schema.json">Config Schema</a></span>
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

        let appSchema = """
        {
          "@context": "https://schema.org",
          "@type": "SoftwareApplication",
          "name": "swift-doctor",
          "description": "Free, offline-by-default 6-pillar health diagnostic CLI for Swift, SwiftUI, and Xcode codebases with 54 rules and a 0-100 health score.",
          "url": "\(siteBaseURL)/",
          "applicationCategory": "DeveloperApplication",
          "operatingSystem": "macOS, Linux",
          "softwareVersion": "\(escapeJSON(SwiftDoctor.version))",
          "license": "https://opensource.org/licenses/MIT",
          "isAccessibleForFree": true,
          "offers": {
            "@type": "Offer",
            "price": "0",
            "priceCurrency": "USD"
          },
          "downloadUrl": "\(repoURL)/releases/latest",
          "codeRepository": "\(repoURL)",
          "author": {
            "@type": "Person",
            "name": "Arjun Rawal",
            "url": "https://github.com/arjunrawal1"
          }
        }
        """

        let body = """
        <h1>swift-doctor</h1>
        <p class="lead"><strong>swift-doctor</strong> is a free ($0 USD, MIT-licensed), offline-by-default diagnostic CLI that scores Swift, SwiftUI, and Xcode codebases from 0 to 100 across six outcome-driven pillars (54 rules) — with zero builds required and zero telemetry.</p>
        <pre><code># Run directly via npx (prebuilt native binary for macOS universal &amp; Linux x86_64/arm64)
        npx -y swift-doctor@latest

        # Or install via Homebrew
        brew install arjunrawal1/tap/swift-doctor</code></pre>
        <h2>At a Glance</h2>
        <div class="table-wrap"><table>
          <tbody>
            <tr><th>Price &amp; License</th><td>Free ($0 USD) · MIT open-source license · No account, API key, or usage limits</td></tr>
            <tr><th>Supported Projects</th><td>XcodeGen (<code>project.yml</code>), <code>.xcodeproj</code>, and standalone SwiftPM (<code>Package.swift</code>)</td></tr>
            <tr><th>Platforms</th><td>macOS universal (<code>arm64</code> + <code>x86_64</code>) and static Linux (<code>x86_64</code> + <code>aarch64</code>)</td></tr>
            <tr><th>Privacy &amp; Network</th><td>100% local and offline by default · zero telemetry · opt-in <code>--fetch</code> / <code>--online</code></td></tr>
            <tr><th>Typical Scan Speed</th><td>0.04s–0.53s warm cache across 44–3,044 Swift files (measured on 5 pinned open-source repos)</td></tr>
          </tbody>
        </table></div>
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
        <h2>Guides &amp; Comparisons</h2>
        <ul>
          <li><a href="compare.html">swift-doctor vs SwiftLint, Periphery, SwiftFormat, and Xcode Static Analyzer (2026) →</a></li>
          <li><a href="guides/slow-xcode-builds.html">How to Find and Fix Slow Xcode &amp; Swift Builds Without Compiling →</a></li>
          <li><a href="guides/swiftui-concurrency-ci.html">How to Catch SwiftUI Performance &amp; Swift 6 Concurrency Bugs in CI →</a></li>
          <li><a href="guides/coding-agents.html">How to Run Automated Swift Code Health Checks in Cursor, Claude Code, and Codex →</a></li>
          <li><a href="faq.html">Frequently Asked Questions →</a></li>
        </ul>
        <p><a href="quick-start.html">Read the Quick Start →</a> · <a href="rules/index.html">Browse all \(registry.rules.count) rules →</a> · <a href="corpus.html">View Open-Source Corpus scores →</a></p>
        """
        return layout(
            title: "Overview",
            description: "Free ($0 USD, MIT), offline-by-default 6-pillar health diagnostic CLI for Swift, SwiftUI, and Xcode codebases with 54 rules and a 0-100 health score.",
            canonicalPath: "",
            depth: 0,
            active: "home",
            jsonLDBlocks: [appSchema],
            body: body
        )
    }

    private static func renderQuickStart() -> String {
        let body = """
        <h1>Quick Start</h1>
        <p class="lead">Install and run your first 6-pillar Swift &amp; Xcode health scan in under a minute — free ($0 USD, MIT), offline by default, with zero builds required.</p>
        <h2>1. Run a Scan</h2>
        <pre><code># Run directly via npx (prebuilt native binary for macOS universal &amp; Linux x86_64/arm64)
        npx -y swift-doctor@latest

        # Or install via Homebrew (macOS &amp; Linux)
        brew install arjunrawal1/tap/swift-doctor
        swift-doctor</code></pre>
        <h2>Target a Scheme, Multi-Scheme Repo, Build Log, or Finding</h2>
        <pre><code># Target a specific Xcode scheme with full output
        swift-doctor ./MyApp --scheme App --verbose

        # Non-interactive multi-scheme scan (deduplicates shared-module counts automatically)
        swift-doctor ./MyApp --yes --json --blocking none

        # Calibrate Build Time with an xcodebuild text log
        swift-doctor ./MyApp --scheme App --build-log ci-build.log --json

        # Inspect top finding or any file:line with source code frame and fix steps
        swift-doctor why 1
        swift-doctor why Sources/App/FeedView.swift:42</code></pre>
        <h2>2. Install for AI Coding Agents</h2>
        <pre><code># Install the self-contained skill for Cursor, Claude Code, Codex, and OpenCode (.agents/skills)
        npx -y swift-doctor@latest install --yes

        # Optional: wire .cursor/hooks.json, .claude/settings.json, staged git hook, and CI
        swift-doctor install --yes --agent-hooks --staged-hook --ci

        # Or install via Skills CLI
        npx skills add arjunrawal1/swift-doctor</code></pre>
        <h2>3. Run in CI</h2>
        <pre><code># Add the advisory GitHub Actions PR workflow on ubuntu-latest
        npx -y swift-doctor@latest ci install</code></pre>
        <p>Next: <a href="cli.html">CLI Reference →</a> · <a href="configuration.html">Configuration →</a> · <a href="guides/coding-agents.html">Coding-Agent Integration Guide →</a></p>
        """
        return layout(
            title: "Quick Start",
            description: "Install swift-doctor via npx or Homebrew and run your first offline 6-pillar Swift and Xcode health scan, coding-agent skill setup, and GitHub Actions workflow.",
            canonicalPath: "quick-start.html",
            depth: 0,
            active: "quick-start",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "swift-doctor Quick Start",
                    description: "Install swift-doctor via npx or Homebrew and run your first offline Swift and Xcode health scan.",
                    path: "quick-start.html",
                    datePublished: "2026-11-25",
                    dateModified: "2026-12-04"
                ),
                breadcrumbSchema([("swift-doctor", ""), ("Quick Start", "quick-start.html")]),
            ],
            body: body
        )
    }

    private static func renderCLI() -> String {
        let body = """
        <h1>CLI Reference</h1>
        <p class="lead">Complete command, flag, and exit-code reference for the <code>swift-doctor</code> CLI (v\(escapeHTML(SwiftDoctor.version))).</p>
        <h2>Primary Commands</h2>
        <div class="table-wrap"><table>
          <thead><tr><th>Command</th><th>Description</th></tr></thead>
          <tbody>
            <tr><td><code>swift-doctor [path]</code></td><td>Run a 6-pillar scan, compute the 0–100 score, and print ranked findings.</td></tr>
            <tr><td><code>swift-doctor measure [path] --scheme &lt;name&gt;</code></td><td>Run clean + incremental <code>xcodebuild</code> builds on macOS (or <code>--print</code> on any OS).</td></tr>
            <tr><td><code>swift-doctor why &lt;1 | file:line | id&gt;</code></td><td>Inspect full evidence, source code frame, scoring math, and step-by-step fix.</td></tr>
            <tr><td><code>swift-doctor rules list|explain|set|enable|disable|category|ignore-tag|unignore-tag</code></td><td>Browse, explain, or configure rules in <code>doctor.config.json</code>.</td></tr>
            <tr><td><code>swift-doctor install</code> (alias <code>setup</code>)</td><td>Install coding-agent skills (Cursor, Claude Code, Codex/OpenCode), optional <code>--agent-hooks</code>, <code>--staged-hook</code>, and <code>--ci</code>.</td></tr>
            <tr><td><code>swift-doctor ci install|config|upgrade</code></td><td>Generate, configure, or upgrade <code>.github/workflows/swift-doctor.yml</code>.</td></tr>
            <tr><td><code>swift-doctor model [path] [--json]</code></td><td>Inspect resolved modules, packages, and compiled Swift files.</td></tr>
            <tr><td><code>swift-doctor version</code></td><td>Print version, OS, and CPU architecture.</td></tr>
          </tbody>
        </table></div>
        <h2>Common Scan Flags</h2>
        <ul>
          <li><code>--scheme &lt;name&gt;</code> (repeatable, comma-separated) · <code>-y</code> / <code>--yes</code> (scan all schemes non-interactively) · <code>--configuration &lt;Debug|Release&gt;</code> · <code>--project &lt;path&gt;</code></li>
          <li><code>--build-log &lt;file&gt;</code> (alias <code>--log</code>) · <code>--incremental-log &lt;file&gt;</code> · <code>--cold-seconds &lt;n&gt;</code> · <code>--incremental-seconds &lt;n&gt;</code></li>
          <li><code>--scope full|files|lines</code> · <code>--staged</code> · <code>--base &lt;ref&gt;</code> · <code>--include-untracked</code></li>
          <li><code>--json</code> · <code>--json-out &lt;path&gt;</code> · <code>--json-compact</code> · <code>--score</code> · <code>--verbose</code></li>
          <li><code>--blocking error|warning|none</code> · <code>--warning-exit-code &lt;code&gt;</code> · <code>--category &lt;pillar&gt;</code> · <code>--no-warnings</code></li>
          <li><code>--no-respect-inline-disables</code> · <code>--no-cache</code> · <code>--no-parallel</code> · <code>--max-duration &lt;s&gt;</code> · <code>--no-color</code></li>
          <li><code>--checkouts &lt;dir&gt;</code> · <code>--fetch</code> (opt-in checkout download) · <code>--online</code> (opt-in GitHub Release XCFramework lookup)</li>
        </ul>
        <h2>Exit Codes</h2>
        <div class="table-wrap"><table>
          <thead><tr><th>Code</th><th>Meaning</th></tr></thead>
          <tbody>
            <tr><td><code>0</code></td><td>Clean run (or only non-blocking findings under <code>--blocking</code>).</td></tr>
            <tr><td><code>1</code></td><td>Blocking findings reached <code>ciFailure</code>, invalid input/config, or runtime error.</td></tr>
            <tr><td><code>2</code></td><td><code>xcodebuild</code> failure during <code>swift-doctor measure</code> or project loading failure in <code>swift-doctor model</code>.</td></tr>
            <tr><td><code>&lt;code&gt;</code></td><td>Warnings remain without blocking errors when <code>--warning-exit-code &lt;code&gt;</code> is set.</td></tr>
          </tbody>
        </table></div>
        """
        return layout(
            title: "CLI Reference",
            description: "Complete command, flag, and exit-code reference for the swift-doctor CLI across scan, measure, why, rules, install, ci, and model subcommands.",
            canonicalPath: "cli.html",
            depth: 0,
            active: "cli",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "swift-doctor CLI Reference",
                    description: "Commands, scan flags, and exit codes for swift-doctor.",
                    path: "cli.html",
                    datePublished: "2026-11-25",
                    dateModified: "2026-12-04"
                ),
                breadcrumbSchema([("swift-doctor", ""), ("CLI Reference", "cli.html")]),
            ],
            body: body
        )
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
        return layout(
            title: "Configuration",
            description: "Configure swift-doctor rules, schemes, blocking levels, ignored files, and inline disables with doctor.config.json and JSON Schema validation.",
            canonicalPath: "configuration.html",
            depth: 0,
            active: "configuration",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "swift-doctor Configuration",
                    description: "How to configure doctor.config.json, rule severities, ignore globs, and inline disables.",
                    path: "configuration.html",
                    datePublished: "2026-11-25",
                    dateModified: "2026-12-03"
                ),
                breadcrumbSchema([("swift-doctor", ""), ("Configuration", "configuration.html")]),
            ],
            body: body
        )
    }

    private static func renderCI() -> String {
        let body = """
        <h1>GitHub Actions CI Integration</h1>
        <p class="lead">Run <code>swift-doctor</code> on every pull request using fast Linux (<code>ubuntu-latest</code>) runners — no macOS CI minutes required.</p>
        <p>Install the advisory PR workflow in one command:</p>
        <pre><code>npx -y swift-doctor@latest ci install</code></pre>
        <p>This writes <code>.github/workflows/swift-doctor.yml</code> invoking the composite GitHub Action (available on moving tags <code>@v0</code> and <code>@v1</code>) with advisory defaults (<code>blocking: none</code>), SHA-256 verified binary downloads with <code>actions/cache</code>, sticky PR score comments (with optional <code>comment-on-clean</code>), inline PR review comments on changed Swift lines, job step summaries, and a commit status check:</p>
        <pre><code>\(escapeHTML(CIWorkflowManager.renderWorkflow(CIWorkflowManager.Config())))</code></pre>
        <p>Update settings any time with <code>swift-doctor ci config --blocking error --scope lines</code> or bump the Action version with <code>swift-doctor ci upgrade</code>. See also: <a href="guides/swiftui-concurrency-ci.html">Catching SwiftUI &amp; Swift 6 Concurrency Bugs in CI →</a>.</p>
        """
        return layout(
            title: "CI Integration",
            description: "Set up swift-doctor in GitHub Actions on ubuntu-latest with diff-scoped PR checks, sticky score comments, inline review comments, and SHA-256 verified binaries.",
            canonicalPath: "ci.html",
            depth: 0,
            active: "ci",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "GitHub Actions CI Integration for swift-doctor",
                    description: "Configure diff-scoped Swift & Xcode health checks on GitHub Actions.",
                    path: "ci.html",
                    datePublished: "2026-11-25",
                    dateModified: "2026-12-04"
                ),
                breadcrumbSchema([("swift-doctor", ""), ("CI Integration", "ci.html")]),
            ],
            body: body
        )
    }

    private static func renderCompare() -> String {
        let body = """
        <h1>swift-doctor vs SwiftLint, Periphery, SwiftFormat, and Xcode Static Analyzer (2026)</h1>
        <p class="lead"><strong>swift-doctor</strong> is not a drop-in replacement for style linters or formatters — it is a zero-build 0–100 Swift &amp; Xcode health scanner focused on build speed, SwiftUI performance, Swift 6 concurrency, security, and accessibility. Most teams run <code>swift-doctor</code> alongside SwiftFormat, SwiftLint, or Periphery.</p>
        <p class="muted"><em>Disclosure: This comparison is maintained by the swift-doctor project and reviewed against current public capabilities in 2026. Every tool below has clear strengths, and we state where other tools are the better pick.</em></p>
        <h2>Feature &amp; Capability Comparison (2026)</h2>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Tool</th>
              <th>Primary Focus</th>
              <th>Needs Full Build?</th>
              <th>Xcode Build-Time Diagnostics</th>
              <th>SwiftUI / Concurrency / Sec / A11y</th>
              <th>Code Formatting &amp; Style</th>
              <th>Platforms</th>
              <th>Price / License</th>
            </tr>
          </thead>
          <tbody>
            <tr>
              <td><strong>swift-doctor</strong></td>
              <td>6-pillar repo health score (54 rules) + agent &amp; CI loop</td>
              <td><strong>No</strong> (static + optional <code>--build-log</code>)</td>
              <td><strong>Yes</strong> (11 rules: XCFrameworks, Run Scripts, Debug settings, fanout, logs)</td>
              <td><strong>Yes</strong> (43 SwiftSyntax + plist rules)</td>
              <td>No (intentionally excluded)</td>
              <td>macOS universal &amp; Linux static</td>
              <td>Free ($0 USD) · MIT</td>
            </tr>
            <tr>
              <td><strong>SwiftLint</strong></td>
              <td>Configurable Swift style, conventions &amp; ~200 lint rules</td>
              <td>No (syntax rules); Yes (analyzer rules)</td>
              <td>No</td>
              <td>Partial (custom regex / opt-in rules)</td>
              <td><strong>Yes</strong> (primary strength)</td>
              <td>macOS &amp; Linux</td>
              <td>Free ($0 USD) · MIT</td>
            </tr>
            <tr>
              <td><strong>Periphery</strong></td>
              <td>Compiler-indexed unused declarations, protocols &amp; imports</td>
              <td>Yes (reads Xcode / SwiftPM index store)</td>
              <td>No</td>
              <td>No (dead-code specialist)</td>
              <td>No</td>
              <td>macOS &amp; Linux</td>
              <td>Free ($0 USD) · MIT</td>
            </tr>
            <tr>
              <td><strong>SwiftFormat</strong></td>
              <td>Deterministic Swift code formatting</td>
              <td>No</td>
              <td>No</td>
              <td>No</td>
              <td><strong>Yes</strong> (auto-formatting)</td>
              <td>macOS &amp; Linux</td>
              <td>Free ($0 USD) · MIT</td>
            </tr>
            <tr>
              <td><strong>Xcode Static Analyzer</strong></td>
              <td>Clang path-sensitive memory/logic analysis (ObjC/C/C++)</td>
              <td>Yes (macOS Xcode build)</td>
              <td>No (use Build Timeline manually)</td>
              <td>Limited for SwiftUI / Swift 6</td>
              <td>No</td>
              <td>macOS only</td>
              <td>Free ($0 USD) · Apple Xcode</td>
            </tr>
          </tbody>
        </table></div>
        <h2>Tool-by-Tool Fit Guide</h2>
        <h3>swift-doctor</h3>
        <p><strong>Best for:</strong> iOS, macOS, and SwiftPM teams (and AI coding agents) that want one fast offline command (<code>npx -y swift-doctor@latest</code> or <code>brew install arjunrawal1/tap/swift-doctor</code>) to diagnose slow Xcode builds, SwiftUI redraw traps, Swift 6 concurrency hazards, hardcoded secrets, missing privacy manifests, and VoiceOver regressions in under a second — including on Linux CI runners.</p>
        <p><strong>Where swift-doctor falls short:</strong> It intentionally excludes formatting and naming conventions (use SwiftFormat / SwiftLint for those), does not run whole-program compiler-indexed dead-symbol detection like Periphery, does not yet auto-discover multi-project <code>.xcworkspace</code> files directly (pass <code>--project</code> for individual <code>.xcodeproj</code> or XcodeGen specs), and requires macOS to capture live builds via <code>swift-doctor measure</code>.</p>
        <h3>SwiftLint</h3>
        <p><strong>Best for:</strong> Teams enforcing consistent Swift code style, naming rules, line lengths, custom regex policies, and opt-in SourceKit analyzer lint rules across a codebase.</p>
        <p><strong>Where SwiftLint falls short:</strong> SwiftLint does not inspect <code>project.pbxproj</code> or XcodeGen build graphs, cannot diagnose slow cold/incremental Xcode build settings or third-party XCFramework opportunities, and does not provide a unified 0–100 health score or built-in coding-agent skill loop.</p>
        <h3>Periphery</h3>
        <p><strong>Best for:</strong> Deep, compiler-accurate unused code elimination (unused classes, functions, properties, enum cases, and protocol conformances) using the real Swift compiler index store.</p>
        <p><strong>Where Periphery falls short:</strong> Requires compiling the project to generate an index store, so it cannot run as a sub-second zero-build pre-commit or Linux PR check on Xcode iOS apps, and it focuses strictly on dead code rather than build speed, security, or accessibility.</p>
        <h3>SwiftFormat</h3>
        <p><strong>Best for:</strong> Automatic, deterministic formatting of indentation, imports, trailing commas, and whitespace.</p>
        <p><strong>Where SwiftFormat falls short:</strong> Formatting only — it does not detect runtime bugs, concurrency hazards, security leaks, or Xcode build bottlenecks.</p>
        <h3>Xcode Static Analyzer</h3>
        <p><strong>Best for:</strong> Deep path-sensitive memory-management and nullability checks on Objective-C, C, and C++ codebases inside Xcode on macOS.</p>
        <p><strong>Where Xcode Static Analyzer falls short:</strong> macOS-only, requires building the project, and does not analyze SwiftUI patterns, SwiftPM/XcodeGen build graphs, or GitHub Actions PR diffs on Linux.</p>
        <h2>Recommended Complementary Stack</h2>
        <ul>
          <li><strong>Formatting:</strong> SwiftFormat (auto-format on save / CI).</li>
          <li><strong>Team style conventions:</strong> SwiftLint (naming, syntax style, custom project rules).</li>
          <li><strong>Deep dead-symbol pruning:</strong> Periphery (periodic macOS CI cleanup).</li>
          <li><strong>Build speed, SwiftUI/concurrency/security/a11y &amp; agent loop:</strong> <code>swift-doctor</code> (fast local scans, staged pre-commit, Linux GitHub Actions PR reviews, and Cursor/Claude Code/Codex skills).</li>
        </ul>
        <p><a href="quick-start.html">Try swift-doctor in 30 seconds →</a> · <a href="rules/index.html">Explore all 54 rules →</a> · <a href="faq.html">Read the FAQ →</a></p>
        """
        return layout(
            title: "swift-doctor vs SwiftLint, Periphery, SwiftFormat & Xcode Static Analyzer (2026)",
            description: "Honest 2026 comparison of swift-doctor vs SwiftLint, Periphery, SwiftFormat, and Xcode Static Analyzer — features, build requirements, limits, and how they complement each other.",
            canonicalPath: "compare.html",
            depth: 0,
            active: "compare",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "swift-doctor vs SwiftLint, Periphery, SwiftFormat, and Xcode Static Analyzer (2026)",
                    description: "Side-by-side comparison of Swift and Xcode static analysis, build-time diagnostics, dead-code, and formatting tools.",
                    path: "compare.html",
                    datePublished: "2026-12-04",
                    dateModified: "2026-12-04"
                ),
                breadcrumbSchema([("swift-doctor", ""), ("Compare", "compare.html")]),
            ],
            body: body
        )
    }

    private static func renderFAQ() -> String {
        let sections = faqItems.map { item in
            """
            <h2>\(escapeHTML(item.question))</h2>
            <p>\(escapeHTML(item.answer))</p>
            """
        }.joined(separator: "\n")

        let faqEntities = faqItems.map { item in
            """
                {
                  "@type": "Question",
                  "name": "\(escapeJSON(item.question))",
                  "acceptedAnswer": {
                    "@type": "Answer",
                    "text": "\(escapeJSON(item.answer))"
                  }
                }
            """
        }.joined(separator: ",\n")

        let faqSchema = """
        {
          "@context": "https://schema.org",
          "@type": "FAQPage",
          "mainEntity": [
        \(faqEntities)
          ]
        }
        """

        let body = """
        <h1>Frequently Asked Questions</h1>
        <p class="lead">Straight answers about how <code>swift-doctor</code> works, pricing and privacy, Xcode/SwiftPM support, coding agents, and CI integration.</p>
        \(sections)
        <p><a href="quick-start.html">Get started →</a> · <a href="compare.html">Compare with SwiftLint &amp; Periphery →</a> · <a href="rules/index.html">Browse all 54 rules →</a></p>
        """
        return layout(
            title: "FAQ",
            description: "Answers to common questions about swift-doctor: pricing ($0 MIT), offline privacy, Xcode build-time analysis, SwiftLint/Periphery comparison, coding agents, and GitHub Actions CI.",
            canonicalPath: "faq.html",
            depth: 0,
            active: "faq",
            jsonLDBlocks: [
                faqSchema,
                breadcrumbSchema([("swift-doctor", ""), ("FAQ", "faq.html")]),
            ],
            body: body
        )
    }

    private static func renderSlowBuildsGuide() -> String {
        let body = """
        <p class="breadcrumb"><a href="../index.html">Overview</a> / Guides / Slow Xcode &amp; Swift Builds</p>
        <h1>How to Find and Fix Slow Xcode and Swift Builds Without Compiling</h1>
        <p class="lead">Run <code>npx -y swift-doctor@latest</code> from your Xcode or SwiftPM repository root to surface the highest-impact build-time bottlenecks across 11 dedicated Build rules in under a second — with zero compilation required. <code>swift-doctor</code> is free ($0 USD, MIT) and runs offline on macOS and Linux.</p>
        <h2>What Slows Down Most Xcode &amp; Swift Builds</h2>
        <div class="table-wrap"><table>
          <thead><tr><th>Bottleneck</th><th>Rule ID</th><th>Typical Fix</th></tr></thead>
          <tbody>
            <tr><td>Heavy third-party packages compiled from source</td><td><a href="../rules/build/third-party-source.html"><code>build/third-party-source</code></a></td><td>Switch to official prebuilt XCFramework package URLs</td></tr>
            <tr><td>Run Script phases executing on every incremental build</td><td><a href="../rules/build/always-run-script.html"><code>build/always-run-script</code></a></td><td>Declare input/output paths or <code>.xcfilelist</code>s with dependency analysis enabled</td></tr>
            <tr><td>Slow Debug build settings (<code>ONLY_ACTIVE_ARCH = NO</code>, whole-module, dSYM)</td><td><a href="../rules/build/debug-settings.html"><code>build/debug-settings</code></a></td><td>Keep Debug builds incremental, active-arch-only, and <code>-Onone</code></td></tr>
            <tr><td>Same Swift files compiled by multiple targets</td><td><a href="../rules/build/duplicate-compilation.html"><code>build/duplicate-compilation</code></a></td><td>Extract shared sources into a single shared module/framework</td></tr>
            <tr><td><code>swift-syntax</code> compiled from source for Swift macros</td><td><a href="../rules/build/macro-toolchain.html"><code>build/macro-toolchain</code></a></td><td>Adopt prebuilt <code>swift-syntax</code> binaries on Swift 6.1+</td></tr>
            <tr><td>Deep serial dependency chains &amp; high rebuild fanout</td><td><a href="../rules/build/dependency-chain.html"><code>build/dependency-chain</code></a>, <a href="../rules/build/rebuild-fanout.html"><code>build/rebuild-fanout</code></a></td><td>Split stable protocols/models into thin Interface modules</td></tr>
            <tr><td>Slow Swift type-checking functions &amp; serial pre-compile overhead</td><td><a href="../rules/build/slow-type-check.html"><code>build/slow-type-check</code></a>, <a href="../rules/build/fixed-overhead.html"><code>build/fixed-overhead</code></a></td><td>Break complex expressions into typed locals and cache <code>SourcePackages</code></td></tr>
          </tbody>
        </table></div>
        <h2>Step-by-Step Workflow</h2>
        <pre><code># 1. Instant static scan (no build required, works on macOS and Linux)
        npx -y swift-doctor@latest ./MyApp --scheme App --category Build

        # 2. Inspect the top bottleneck with full evidence and fix steps
        swift-doctor why 1 ./MyApp --scheme App

        # 3. Optional: calibrate savings in measured seconds using any CI xcodebuild log
        swift-doctor ./MyApp --scheme App --build-log ci-build.log

        # 4. On macOS, print or capture clean + incremental timing logs automatically
        swift-doctor measure ./MyApp --scheme App --print</code></pre>
        <h2>Limits to Know</h2>
        <p>Static analysis estimates build impact from your target graph, Swift line counts, build settings, and git churn without compiling. To pinpoint exact millisecond-level type-checking expressions or measure exact wall-clock cold/incremental times, pass an <code>xcodebuild</code> text log with <code>--build-log</code> (enabled with <code>-showBuildTimingSummary</code> and <code>-warn-long-function-bodies=300</code>) or run <code>swift-doctor measure</code> on macOS.</p>
        <p><a href="../rules/index.html">Browse all 11 Build rules →</a> · <a href="../compare.html">Compare tools →</a></p>
        """
        return layout(
            title: "How to Find and Fix Slow Xcode and Swift Builds Without Compiling",
            description: "Diagnose slow Xcode and Swift cold and incremental builds offline using swift-doctor's 11 Build rules and optional xcodebuild log calibration.",
            canonicalPath: "guides/slow-xcode-builds.html",
            depth: 1,
            active: "quick-start",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "How to Find and Fix Slow Xcode and Swift Builds Without Compiling",
                    description: "Step-by-step guide to diagnosing third-party source builds, always-run scripts, Debug settings, macro overhead, and slow type checks in Swift and Xcode.",
                    path: "guides/slow-xcode-builds.html",
                    datePublished: "2026-12-04",
                    dateModified: "2026-12-04"
                ),
                breadcrumbSchema([
                    ("swift-doctor", ""),
                    ("Slow Xcode Builds Guide", "guides/slow-xcode-builds.html"),
                ]),
            ],
            body: body
        )
    }

    private static func renderSwiftUIConcurrencyGuide() -> String {
        let body = """
        <p class="breadcrumb"><a href="../index.html">Overview</a> / Guides / SwiftUI &amp; Swift 6 Concurrency in CI</p>
        <h1>How to Catch SwiftUI Performance and Swift 6 Concurrency Bugs in CI</h1>
        <p class="lead">Add <code>swift-doctor</code> to GitHub Actions on <code>ubuntu-latest</code> to catch SwiftUI redraw regressions, Swift 6 concurrency bugs, security issues, and VoiceOver defects on changed pull-request lines in under a second — without spending macOS CI minutes. <code>swift-doctor</code> is free ($0 USD, MIT) and runs offline using a native SwiftSyntax AST engine.</p>
        <h2>High-Signal Bugs Caught Automatically on PR Diffs</h2>
        <ul>
          <li><strong>SwiftUI state &amp; performance:</strong> inline <code>@ObservedObject</code> initialization, unstable <code>ForEach</code> IDs (calibrated <code>error</code> for dynamic/stateful rows, <code>warn</code> for static read-only slices), state mutations in <code>View.body</code>, eager stacks in <code>ScrollView</code>, <code>AnyView</code> type erasure, and render-path formatter allocations.</li>
          <li><strong>Swift 6 concurrency &amp; memory:</strong> blocking cooperative threads (<code>DispatchSemaphore.wait</code>, <code>Thread.sleep</code>, <code>DispatchQueue.main.sync</code> in <code>async</code>), unguarded <code>@unchecked Sendable</code> mutable state, actor reentrancy stale checks, unmanaged observers/timers (with process-lifetime <code>AppDelegate</code> exemption), and escaping strong <code>self</code> cycles.</li>
          <li><strong>Security &amp; Accessibility:</strong> hardcoded secrets (exempting public publishable mobile SDK keys), weak Keychain accessibility, ATS arbitrary loads, broken crypto, missing <code>PrivacyInfo.xcprivacy</code> required-reason declarations, icon-only Buttons missing VoiceOver labels, and hidden interactive controls (exempting modal backdrop dismiss scrims).</li>
        </ul>
        <h2>Set Up GitHub Actions in One Command</h2>
        <pre><code># Generates .github/workflows/swift-doctor.yml with advisory PR defaults
        npx -y swift-doctor@latest ci install

        # Tighten to fail PRs on errors introduced in changed Swift lines
        swift-doctor ci config --blocking error --scope lines</code></pre>
        <h2>Local Pre-Commit &amp; Diff-Scoped Checks</h2>
        <pre><code># Scan only changed lines compared to origin/main
        swift-doctor --scope lines --base origin/main

        # Scan staged Swift files before committing
        swift-doctor --staged --blocking error</code></pre>
        <h2>Limits to Know</h2>
        <p>Diff-scoped scans (<code>--scope lines</code> and <code>--staged</code>) run file-level SwiftSyntax AST rules for sub-second feedback and skip whole-scheme build graph rules (which run on full scans). For compiler-enforced strict concurrency diagnostics, also enable Swift 6 language mode or <code>-strict-concurrency=complete</code> in your Xcode/SwiftPM build settings.</p>
        <p><a href="../ci.html">Full GitHub Actions reference →</a> · <a href="../rules/index.html">All 54 rules →</a></p>
        """
        return layout(
            title: "How to Catch SwiftUI Performance and Swift 6 Concurrency Bugs in CI",
            description: "Run fast offline SwiftSyntax AST checks for SwiftUI performance, Swift 6 concurrency, security, and accessibility on Linux GitHub Actions PR diffs with swift-doctor.",
            canonicalPath: "guides/swiftui-concurrency-ci.html",
            depth: 1,
            active: "ci",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "How to Catch SwiftUI Performance and Swift 6 Concurrency Bugs in CI",
                    description: "Catch SwiftUI redraw traps, Swift 6 concurrency bugs, security issues, and accessibility regressions on pull request diffs without macOS CI runners.",
                    path: "guides/swiftui-concurrency-ci.html",
                    datePublished: "2026-12-04",
                    dateModified: "2026-12-04"
                ),
                breadcrumbSchema([
                    ("swift-doctor", ""),
                    ("SwiftUI & Concurrency CI Guide", "guides/swiftui-concurrency-ci.html"),
                ]),
            ],
            body: body
        )
    }

    private static func renderCodingAgentsGuide() -> String {
        let body = """
        <p class="breadcrumb"><a href="../index.html">Overview</a> / Guides / AI Coding Agents</p>
        <h1>How to Run Automated Swift Code Health Checks in Cursor, Claude Code, and Codex</h1>
        <p class="lead">Install the self-contained <code>swift-doctor</code> skill with <code>npx -y swift-doctor@latest install --yes</code> so Cursor, Claude Code, Codex, and OpenCode can scan your Swift or Xcode repo offline, inspect findings with highlighted code frames, apply targeted fixes, and verify the 0–100 score improves — with zero telemetry and $0 cost (MIT).</p>
        <h2>1. Install the Coding-Agent Skill &amp; Hooks</h2>
        <pre><code># Writes .cursor/skills/, .claude/skills/, and .agents/skills/ SKILL.md offline
        npx -y swift-doctor@latest install --yes

        # Also wire automatic post-edit checks in .cursor/hooks.json and .claude/settings.json
        npx -y swift-doctor@latest install --yes --agent-hooks --staged-hook --ci

        # Or install via Skills CLI
        npx skills add arjunrawal1/swift-doctor</code></pre>
        <h2>2. Copy-Paste Agent Prompt</h2>
        <p>Paste this prompt directly into Cursor, Claude Code, or Codex in any Swift or Xcode repository:</p>
        <pre><code>Run `npx -y swift-doctor@latest --yes --json --blocking none` on this repository.
        Read `summary.score`, `schemes[0].score.projected.after`, and the highest-severity diagnostics.
        For each top scored error, inspect it with `swift-doctor why &lt;file:line&gt;`, apply a minimal targeted fix,
        and re-run `swift-doctor --yes --score` plus `swift test` to verify the score improves and tests pass.</code></pre>
        <h2>3. Structured JSON Contract for Agents</h2>
        <ul>
          <li><code>schemaVersion</code> (<code>1</code>) and <code>ok</code> (<code>true</code> / <code>false</code>) confirm clean parsing.</li>
          <li><code>summary.score</code> (0–100), <code>summary.scoreLabel</code> (<code>Good</code> / <code>Fair</code> / <code>Poor</code>), <code>summary.errorCount</code>, and <code>summary.warningCount</code> give deduplicated headline totals across schemes.</li>
          <li><code>schemes[0].score.projected.after</code> lists the top rules whose resolution delivers the largest score jump.</li>
          <li>Each entry in <code>diagnostics[]</code> includes <code>rule</code>, <code>severity</code>, <code>filePath</code>, <code>line</code>, <code>message</code>, <code>docs</code>, and <code>fix.{kind,summary,steps}</code>.</li>
        </ul>
        <p>Machine-readable docs for agents: <a href="../llms.txt"><code>llms.txt</code></a> · <a href="../llms-full.txt"><code>llms-full.txt</code></a> · <a href="../schemas/report.schema.json">Report JSON Schema</a>.</p>
        """
        return layout(
            title: "How to Run Automated Swift Code Health Checks in Cursor, Claude Code, and Codex",
            description: "Set up swift-doctor skills, post-edit hooks, and deterministic JSON scan-fix-verify workflows for Cursor, Claude Code, Codex, and OpenCode.",
            canonicalPath: "guides/coding-agents.html",
            depth: 1,
            active: "quick-start",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "How to Run Automated Swift Code Health Checks in Cursor, Claude Code, and Codex",
                    description: "Install offline swift-doctor skills and deterministic JSON workflows for AI coding agents.",
                    path: "guides/coding-agents.html",
                    datePublished: "2026-12-04",
                    dateModified: "2026-12-04"
                ),
                breadcrumbSchema([
                    ("swift-doctor", ""),
                    ("Coding Agents Guide", "guides/coding-agents.html"),
                ]),
            ],
            body: body
        )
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
        return layout(
            title: "Open-Source Corpus",
            description: "Pinned open-source Swift & iOS benchmark scores and scan latencies measured with swift-doctor across 5 real repositories.",
            canonicalPath: "corpus.html",
            depth: 0,
            active: "corpus",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "swift-doctor Open-Source Corpus Benchmark Scores",
                    description: "Measured 6-pillar scores and warm-cache scan times across 5 pinned open-source Swift repositories.",
                    path: "corpus.html",
                    datePublished: "2026-11-25",
                    dateModified: "2026-12-03"
                ),
                breadcrumbSchema([("swift-doctor", ""), ("Open-Source Corpus", "corpus.html")]),
            ],
            body: body
        )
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
        return layout(
            title: "Rules",
            description: "Complete catalog of all 54 swift-doctor rules across Build, Performance, Correctness, Architecture, Security, and Accessibility.",
            canonicalPath: "rules/index.html",
            depth: 1,
            active: "rules",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "swift-doctor Diagnostic Rules (54 Rules)",
                    description: "Catalog of all 54 Swift and Xcode health diagnostic rules across 6 pillars.",
                    path: "rules/index.html",
                    datePublished: "2026-11-25",
                    dateModified: "2026-12-03"
                ),
                breadcrumbSchema([("swift-doctor", ""), ("Rules", "rules/index.html")]),
            ],
            body: body
        )
    }

    private static func renderRulePage(_ m: RuleMetadata, lastmod: String) -> String {
        let tags = m.tags.map { "<code>\(escapeHTML($0))</code>" }.joined(separator: ", ")
        let needs = m.needs.map { "<code>\(escapeHTML($0.rawValue))</code>" }.joined(separator: ", ")
        let fixes = m.fixKinds.map { "<code>\(escapeHTML($0))</code>" }.joined(separator: ", ")
        let shortName = m.id.split(separator: "/", maxSplits: 1).last.map(String.init) ?? m.id
        let canonicalPath = "rules/\(m.id).html"

        let body = """
        <p class="breadcrumb"><a href="../index.html">Rules</a> / \(escapeHTML(m.category.rawValue)) / <code>\(escapeHTML(shortName))</code></p>
        <h1><code>\(escapeHTML(m.id))</code></h1>
        <p class="lead">\(escapeHTML(m.title))</p>
        <div class="table-wrap"><table>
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
        </table></div>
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
        return layout(
            title: m.id,
            description: "\(m.id): \(m.title). \(m.recommendation)",
            canonicalPath: canonicalPath,
            depth: 2,
            active: "rules",
            jsonLDBlocks: [
                techArticleSchema(
                    headline: "\(m.id) — \(m.title)",
                    description: "\(m.explanation) \(m.recommendation)",
                    path: canonicalPath,
                    datePublished: "2026-11-25",
                    dateModified: lastmod
                ),
                breadcrumbSchema([
                    ("swift-doctor", ""),
                    ("Rules", "rules/index.html"),
                    (m.id, canonicalPath),
                ]),
            ],
            body: body
        )
    }

    private static func renderRobotsTxt() -> String {
        """
        # swift-doctor documentation site — explicitly welcomes search and AI crawlers.
        User-agent: *
        Allow: /

        User-agent: OAI-SearchBot
        Allow: /

        User-agent: ChatGPT-User
        Allow: /

        User-agent: GPTBot
        Allow: /

        User-agent: ClaudeBot
        Allow: /

        User-agent: Claude-SearchBot
        Allow: /

        User-agent: Claude-User
        Allow: /

        User-agent: PerplexityBot
        Allow: /

        User-agent: Perplexity-User
        Allow: /

        User-agent: Googlebot
        Allow: /

        User-agent: Google-Extended
        Allow: /

        User-agent: Bingbot
        Allow: /

        User-agent: DuckAssistBot
        Allow: /

        User-agent: MistralAI-User
        Allow: /

        User-agent: Applebot
        Allow: /

        User-agent: Applebot-Extended
        Allow: /

        User-agent: Meta-ExternalAgent
        Allow: /

        User-agent: Amazonbot
        Allow: /

        Sitemap: \(siteBaseURL)/sitemap.xml
        """
    }

    private static func renderSitemapXML(entries: [SitemapEntry]) -> String {
        let urls = entries.map { entry in
            """
              <url>
                <loc>\(escapeHTML(entry.loc))</loc>
                <lastmod>\(escapeHTML(entry.lastmod))</lastmod>
              </url>
            """
        }.joined(separator: "\n")

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
        \(urls)
        </urlset>
        """
    }

    private static func renderLLMsTxt(registry: RuleRegistry) -> String {
        var lines = [String]()
        lines.append("# swift-doctor")
        lines.append("")
        lines.append("> Free ($0 USD, MIT), local, offline-by-default Swift, SwiftUI, and Xcode codebase health diagnostic CLI (v\(SwiftDoctor.version); 6 pillars, \(registry.rules.count) rules, unified 0-100 score, deterministic camelCase JSON, zero telemetry).")
        lines.append("")
        lines.append("## Quick Start & Install")
        lines.append("- Run via npx (prebuilt native macOS universal & Linux x86_64/arm64 binaries): `npx -y swift-doctor@latest`")
        lines.append("- Install via Homebrew: `brew install arjunrawal1/tap/swift-doctor`")
        lines.append("- Non-interactive JSON report (all schemes): `swift-doctor --yes --json --blocking none`")
        lines.append("- Numeric 0-100 score only: `swift-doctor --yes --score`")
        lines.append("- Inspect finding with highlighted code frame: `swift-doctor why 1` or `swift-doctor why <file:line>`")
        lines.append("- Diff-scoped scan: `swift-doctor --scope lines --base origin/main --blocking none` or `swift-doctor --staged --blocking error`")
        lines.append("- Calibrate Build timings from CI log: `swift-doctor --scheme App --build-log ci.log --json`")
        lines.append("- Install coding-agent skill (Cursor, Claude Code, Codex, OpenCode): `npx -y swift-doctor@latest install --yes` or `npx skills add arjunrawal1/swift-doctor`")
        lines.append("- Install GitHub Actions CI (ubuntu-latest, `@v0` / `@v1`): `npx -y swift-doctor@latest ci install`")
        lines.append("")
        lines.append("## Exit Codes & JSON Contract")
        lines.append("- Exit codes: `0` clean/non-blocking, `1` blocking findings or invalid input/config, `2` xcodebuild/model load failure, custom via `--warning-exit-code <code>`.")
        lines.append("- JSON envelope (`schemaVersion: 1`): `ok`, `version`, `mode`, `summary.{score,scoreLabel,errorCount,warningCount,totalDiagnosticCount,byCategory}`, `schemes[].score.projected.after`, `diagnostics[].{id,rule,severity,category,filePath,line,message,docs,fix:{kind,summary,steps}}`.")
        lines.append("- Config file: `doctor.config.json` or `doctor.config.jsonc` (`schemes`, `blocking`, `categories`, `rules`, `ignore.{files,targets,tags,findings}`).")
        lines.append("")
        lines.append("## Documentation Pages")
        lines.append("- Overview: \(siteBaseURL)/")
        lines.append("- Quick Start: \(siteBaseURL)/quick-start.html")
        lines.append("- CLI Reference: \(siteBaseURL)/cli.html")
        lines.append("- Configuration: \(siteBaseURL)/configuration.html")
        lines.append("- CI Integration: \(siteBaseURL)/ci.html")
        lines.append("- Comparison (vs SwiftLint, Periphery, SwiftFormat, Xcode Static Analyzer): \(siteBaseURL)/compare.html")
        lines.append("- FAQ: \(siteBaseURL)/faq.html")
        lines.append("- Guide — Slow Xcode & Swift Builds: \(siteBaseURL)/guides/slow-xcode-builds.html")
        lines.append("- Guide — SwiftUI & Swift 6 Concurrency in CI: \(siteBaseURL)/guides/swiftui-concurrency-ci.html")
        lines.append("- Guide — AI Coding Agents (Cursor, Claude Code, Codex): \(siteBaseURL)/guides/coding-agents.html")
        lines.append("- Open-Source Corpus Scores: \(siteBaseURL)/corpus.html")
        lines.append("- Rules Catalog: \(siteBaseURL)/rules/index.html")
        lines.append("- Full Markdown Reference: \(siteBaseURL)/llms-full.txt")
        lines.append("- Config JSON Schema: \(siteBaseURL)/schemas/doctor.config.schema.json")
        lines.append("- Report JSON Schema: \(siteBaseURL)/schemas/report.schema.json")
        lines.append("- GitHub Repository: \(repoURL)")
        lines.append("")
        lines.append("## Rules (\(registry.rules.count))")
        for pillar in Pillar.allCases {
            lines.append("")
            lines.append("### \(pillar.rawValue) (weight \(Int((pillar.defaultWeight * 100).rounded()))%)")
            for rule in registry.filtered(category: pillar) {
                let m = rule.metadata
                lines.append("- `\(m.id)` [\(m.defaultSeverity.rawValue), \(m.scopeSupport.rawValue), \(m.confidence.rawValue)] (\(siteBaseURL)/rules/\(m.id).html): \(m.title). Fix: \(m.recommendation)")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func renderLLMsFullTxt(registry: RuleRegistry) -> String {
        var lines = [String]()
        lines.append("# swift-doctor — Complete Reference (v\(SwiftDoctor.version))")
        lines.append("")
        lines.append("> Free ($0 USD, MIT License), local, offline-by-default 6-pillar health diagnostic CLI for Swift, SwiftUI, and Xcode repositories. Zero builds required, zero telemetry, prebuilt macOS universal & Linux static binaries.")
        lines.append("")
        lines.append("## Install & First Scan")
        lines.append("```bash")
        lines.append("# Run immediately via npx (macOS arm64/x86_64, Linux x86_64/arm64)")
        lines.append("npx -y swift-doctor@latest")
        lines.append("")
        lines.append("# Or install via Homebrew")
        lines.append("brew install arjunrawal1/tap/swift-doctor")
        lines.append("swift-doctor")
        lines.append("")
        lines.append("# Coding-agent structured scan (multi-scheme safe, non-blocking)")
        lines.append("swift-doctor --yes --json --blocking none")
        lines.append("")
        lines.append("# Install self-contained coding-agent skills (Cursor, Claude Code, Codex/OpenCode)")
        lines.append("npx -y swift-doctor@latest install --yes --agent-hooks")
        lines.append("npx skills add arjunrawal1/swift-doctor")
        lines.append("")
        lines.append("# Install GitHub Actions PR workflow (ubuntu-latest)")
        lines.append("npx -y swift-doctor@latest ci install")
        lines.append("```")
        lines.append("")
        lines.append("## CLI Subcommands & Exit Codes")
        lines.append("- `swift-doctor [path]` (default `analyze`): 6-pillar scan, 0-100 score, ranked findings.")
        lines.append("- `swift-doctor measure [path] --scheme <name> [--print]`: capture clean + incremental xcodebuild logs on macOS.")
        lines.append("- `swift-doctor why <1 | file:line | id>`: source code frame, evidence, score math, and fix steps.")
        lines.append("- `swift-doctor rules list|explain|set|enable|disable|category|ignore-tag|unignore-tag`: inspect or configure rules.")
        lines.append("- `swift-doctor install` (alias `setup`): write agent skills, optional `--agent-hooks`, `--staged-hook`, `--ci`.")
        lines.append("- `swift-doctor ci install|config|upgrade`: manage `.github/workflows/swift-doctor.yml`.")
        lines.append("- `swift-doctor model [path] [--json]`: inspect resolved project/package module graph.")
        lines.append("- Exit codes: `0` clean/non-blocking, `1` blocking findings or config/input error, `2` xcodebuild/model error, custom via `--warning-exit-code <code>`.")
        lines.append("")
        lines.append("## JSON Report Contract (`schemaVersion: 1`)")
        lines.append("- Top-level keys: `schemaVersion`, `ok`, `version`, `mode`, `directory`, `schemes`, `diagnostics`, `summary`, `complete`, `skippedChecks`, `elapsedMilliseconds`, `error`.")
        lines.append("- `summary`: `score` (0-100 or null), `scoreLabel` (`Good`/`Fair`/`Poor`), `errorCount`, `warningCount`, `affectedFileCount`, `totalDiagnosticCount`, `scoredCount`, `notScoredCount`, `acceptedCount`, `byCategory`.")
        lines.append("- Multi-scheme scans deduplicate aggregate `summary` and top-level `diagnostics` by `(filePath, line, rule)` while preserving full per-scheme arrays in `schemes[].diagnostics`.")
        lines.append("- Prioritize fixes listed in `schemes[0].score.projected.after` and findings with `severity == \"error\"`.")
        lines.append("")
        lines.append("## Configuration (`doctor.config.json` / `doctor.config.jsonc`)")
        lines.append("```json")
        lines.append("{")
        lines.append("  \"$schema\": \"\(siteBaseURL)/schemas/doctor.config.schema.json\",")
        lines.append("  \"schemes\": [\"App\"],")
        lines.append("  \"blocking\": \"error\",")
        lines.append("  \"rules\": { \"correctness/force-unwrap-production\": \"warn\" },")
        lines.append("  \"ignore\": { \"files\": [\"Generated/**\", \"Vendor/**\"], \"targets\": [], \"tags\": [], \"findings\": [] }")
        lines.append("}")
        lines.append("```")
        lines.append("- Inline disable: `// swift-doctor-disable-next-line <rule-id> -- <reason>` or `// swift-doctor-disable` / `// swift-doctor-enable`.")
        lines.append("")
        lines.append("## Positioning vs Complementary Swift Tools")
        lines.append("- **SwiftFormat:** code formatting (complementary; swift-doctor excludes formatting).")
        lines.append("- **SwiftLint:** configurable syntax/style rules (complementary; swift-doctor focuses on Xcode build graphs, SwiftUI, Swift 6 concurrency, security, and accessibility).")
        lines.append("- **Periphery:** compiler-indexed dead-code elimination (requires full build; swift-doctor runs statically in under a second).")
        lines.append("- **Xcode Static Analyzer:** macOS-only Clang path-sensitive ObjC/C/C++ checks (swift-doctor runs offline on macOS and Linux for Swift & Xcode).")
        lines.append("")
        lines.append("## Frequently Asked Questions")
        for item in faqItems {
            lines.append("### \(item.question)")
            lines.append(item.answer)
            lines.append("")
        }
        lines.append("## All \(registry.rules.count) Rules")
        for pillar in Pillar.allCases {
            lines.append("")
            lines.append("### \(pillar.rawValue) (weight \(Int((pillar.defaultWeight * 100).rounded()))%)")
            for rule in registry.filtered(category: pillar) {
                let m = rule.metadata
                lines.append("#### `\(m.id)` — \(m.title)")
                lines.append("- Severity: `\(m.defaultSeverity.rawValue)` · Confidence: `\(m.confidence.rawValue)` · Scope: `\(m.scopeSupport.rawValue)` · Since: `\(m.since)`")
                lines.append("- Why: \(m.explanation)")
                lines.append("- Fix: \(m.recommendation)")
                lines.append("- Docs: \(siteBaseURL)/rules/\(m.id).html")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func techArticleSchema(
        headline: String,
        description: String,
        path: String,
        datePublished: String,
        dateModified: String
    ) -> String {
        let url = path.isEmpty ? "\(siteBaseURL)/" : "\(siteBaseURL)/\(path)"
        return """
        {
          "@context": "https://schema.org",
          "@type": "TechArticle",
          "headline": "\(escapeJSON(headline))",
          "description": "\(escapeJSON(description))",
          "url": "\(escapeJSON(url))",
          "datePublished": "\(escapeJSON(datePublished))",
          "dateModified": "\(escapeJSON(dateModified))",
          "author": {
            "@type": "Person",
            "name": "Arjun Rawal",
            "url": "https://github.com/arjunrawal1"
          },
          "about": {
            "@type": "SoftwareApplication",
            "name": "swift-doctor",
            "url": "\(siteBaseURL)/"
          }
        }
        """
    }

    private static func breadcrumbSchema(_ items: [(name: String, path: String)]) -> String {
        let elements = items.enumerated().map { idx, item in
            let url = item.path.isEmpty ? "\(siteBaseURL)/" : "\(siteBaseURL)/\(item.path)"
            return """
                {
                  "@type": "ListItem",
                  "position": \(idx + 1),
                  "name": "\(escapeJSON(item.name))",
                  "item": "\(escapeJSON(url))"
                }
            """
        }.joined(separator: ",\n")
        return """
        {
          "@context": "https://schema.org",
          "@type": "BreadcrumbList",
          "itemListElement": [
        \(elements)
          ]
        }
        """
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func escapeJSON(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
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
    .nav { display: flex; flex-wrap: wrap; gap: 6px 14px; }
    .nav a { color: var(--muted); text-decoration: none; font-size: 0.93rem; }
    .nav a.active, .nav a:hover { color: var(--accent); }
    .content { padding: 32px 20px 56px; }
    .lead { font-size: 1.12rem; color: var(--muted); }
    .muted { color: var(--muted); font-size: 0.93rem; }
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
