import Foundation

/// A file-level Swift AST rule executed by `SourceAnalyzer` in a single parallel parse pass.
public protocol SourceRule: Rule {
    /// Lexical pre-filter: if non-empty, `ParsedSourceFile.content` must contain at least one
    /// of these substrings before `analyze(file:config:)` is invoked.
    var requiredSubstrings: [String] { get }
    /// Optional import pre-filter: if non-empty, `file.imports` must intersect this set.
    var requiredImports: Set<String> { get }
    /// Analyzes one already-parsed Swift file and returns file-level findings.
    func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding]
}

extension SourceRule {
    public var requiredSubstrings: [String] { [] }
    public var requiredImports: Set<String> { [] }

    /// Default `Rule.run(context:)` reads precomputed single-pass findings from `context.sourceAnalysis`,
    /// or runs directly on the scheme's first-party Swift files when invoked standalone in tests.
    public func run(context: RuleContext) -> RuleOutput {
        if let analysis = context.sourceAnalysis {
            return RuleOutput(findings: analysis.findingsByRule[metadata.id] ?? [])
        }
        let analysis = SourceAnalyzer.analyze(
            model: context.model,
            summary: context.summary,
            rules: [self],
            config: context.config,
            options: SourceAnalyzer.Options(noCache: true, noParallel: true)
        )
        return RuleOutput(findings: analysis.findingsByRule[metadata.id] ?? [])
    }
}

/// Complete output of the single-pass parallel Swift source/AST analyzer for one scheme or file set.
public struct SourceAnalysisResult: Sendable {
    public let findingsByRule: [String: [Finding]]
    /// Finding IDs suppressed by inline `// swift-doctor-disable*` comments, mapped to their reason.
    public let inlineSuppressedReasons: [String: String]
    /// Imported module names observed per first-party `ModuleID`.
    public let importsByModule: [ModuleID: Set<String>]
    /// Re-exported module names (`@_exported import`) observed per first-party `ModuleID`.
    public let exportedImportsByModule: [ModuleID: Set<String>]
    /// Apple Required Reason API categories detected per first-party `ModuleID`.
    public let requiredReasonAPIsByModule: [ModuleID: Set<RequiredReasonAPICategory>]
    /// FileContext assigned to each scanned first-party Swift file (keyed by displayPath).
    public let fileContexts: [String: FileContext]
    /// Whether any first-party file in scope imports SwiftUI or UIKit (controls Accessibility applicability).
    public let hasUIFramework: Bool
    /// Number of files actually parsed vs served from `LintCache`.
    public let parsedFileCount: Int
    public let cachedFileCount: Int
    /// Whether `--max-duration` truncated the file scan early.
    public let timedOut: Bool

    public static let empty = SourceAnalysisResult(
        findingsByRule: [:],
        inlineSuppressedReasons: [:],
        importsByModule: [:],
        exportedImportsByModule: [:],
        requiredReasonAPIsByModule: [:],
        fileContexts: [:],
        hasUIFramework: false,
        parsedFileCount: 0,
        cachedFileCount: 0,
        timedOut: false
    )
}

/// Single-pass parallel `SwiftParser`/`SwiftSyntax` analyzer with lexical pre-filtering,
/// `fileContext` tagging, inline disable parsing, and content-addressed disk caching.
public enum SourceAnalyzer {
    public struct Options: Sendable {
        public var noCache: Bool
        public var noParallel: Bool
        public var cacheDirectory: String?
        public var maxDurationSeconds: Double?
        public var gitDiffScope: GitDiffScope?
        public var lineLevelDiffOnly: Bool

        public init(
            noCache: Bool = false,
            noParallel: Bool = false,
            cacheDirectory: String? = LintCache.defaultDirectory(),
            maxDurationSeconds: Double? = nil,
            gitDiffScope: GitDiffScope? = nil,
            lineLevelDiffOnly: Bool = false
        ) {
            self.noCache = noCache
            self.noParallel = noParallel
            self.cacheDirectory = cacheDirectory
            self.maxDurationSeconds = maxDurationSeconds
            self.gitDiffScope = gitDiffScope
            self.lineLevelDiffOnly = lineLevelDiffOnly
        }
    }

    private struct FileJob: Sendable {
        let absolutePath: String
        let displayPath: String
        let owningModules: [Module]
        let deploymentTargetIOS: Double?
        let deploymentTargetMacOS: Double?
    }

    private struct FileOutput: Sendable {
        let displayPath: String
        let fileContext: FileContext
        let moduleIDs: [ModuleID]
        let imports: Set<String>
        let exportedImports: Set<String>
        let requiredReasonAPIs: Set<RequiredReasonAPICategory>
        let findings: [Finding]
        let inlineSuppressed: [String: String]
        let wasCached: Bool
        let timedOut: Bool
    }

    /// Runs `rules` in a single parallel pass over all first-party Swift files in `summary`.
    public static func analyze(
        model: BuildModel,
        summary: ScopeSummary,
        rules: [any SourceRule],
        config: DoctorConfig,
        options: Options = Options()
    ) -> SourceAnalysisResult {
        // Collect unique first-party Swift files and their owning modules.
        var modulesByPath = [String: [Module]]()
        for moduleID in summary.scope.modules {
            guard let module = model.modules[moduleID], module.origin.isFirstParty else { continue }
            for source in module.sources where source.language == .swift {
                modulesByPath[source.path, default: []].append(module)
            }
        }

        let sortedPaths = modulesByPath.keys.sorted()
        var jobs = [FileJob]()
        jobs.reserveCapacity(sortedPaths.count)
        for absPath in sortedPaths {
            let display = model.displayPath(absPath)
            if let diffScope = options.gitDiffScope, !diffScope.changedFiles.contains(display) {
                continue
            }
            let owners = modulesByPath[absPath] ?? []
            let iosTarget = owners.compactMap { parseDeploymentTarget($0.buildSettings["IPHONEOS_DEPLOYMENT_TARGET"]) }.min()
            let macTarget = owners.compactMap { parseDeploymentTarget($0.buildSettings["MACOSX_DEPLOYMENT_TARGET"]) }.min()
            jobs.append(FileJob(
                absolutePath: absPath,
                displayPath: display,
                owningModules: owners,
                deploymentTargetIOS: iosTarget,
                deploymentTargetMacOS: macTarget
            ))
        }

        return execute(jobs: jobs, rules: rules, config: config, options: options)
    }

    /// Runs `rules` directly on a standalone list of Swift file paths (used for `--scope files|lines|--staged`
    /// without needing a full project model, or in unit tests).
    public static func analyzeFiles(
        root: String,
        relativePaths: [String],
        rules: [any SourceRule],
        config: DoctorConfig,
        options: Options = Options()
    ) -> SourceAnalysisResult {
        let jobs = relativePaths.sorted().compactMap { rel -> FileJob? in
            let abs = rel.hasPrefix("/") ? rel : Paths.join(root, rel)
            guard Paths.isFile(abs) else { return nil }
            let display = rel.hasPrefix(root + "/") ? String(rel.dropFirst(root.count + 1)) : rel
            return FileJob(
                absolutePath: abs,
                displayPath: display,
                owningModules: [],
                deploymentTargetIOS: nil,
                deploymentTargetMacOS: nil
            )
        }
        return execute(jobs: jobs, rules: rules, config: config, options: options)
    }

    /// Convenience helper for fast unit tests on an in-memory Swift snippet.
    public static func analyzeSnippet(
        _ source: String,
        displayPath: String = "Sources/App/Sample.swift",
        fileContext: FileContext = .production,
        rules: [any SourceRule],
        config: DoctorConfig = .defaultConfig,
        deploymentTargetIOS: Double? = 17.0,
        deploymentTargetMacOS: Double? = nil
    ) -> (findings: [Finding], inlineSuppressed: [String: String]) {
        let parsed = ParsedSourceFile(
            path: "/virtual/\(displayPath)",
            displayPath: displayPath,
            content: source,
            fileContext: fileContext,
            moduleIDs: [.project("App")],
            primaryTarget: "App",
            deploymentTargetIOS: deploymentTargetIOS,
            deploymentTargetMacOS: deploymentTargetMacOS
        )
        return runRules(on: parsed, rules: rules, config: config)
    }

    private static func execute(
        jobs: [FileJob],
        rules: [any SourceRule],
        config: DoctorConfig,
        options: Options
    ) -> SourceAnalysisResult {
        guard !jobs.isEmpty else { return .empty }

        let cache = options.noCache ? nil : LintCache(directory: options.cacheDirectory)
        let ruleConfigHash = computeRuleConfigHash(rules: rules, config: config)
        let deadline: Date? = options.maxDurationSeconds.map { Date().addingTimeInterval($0) }
        let concurrency = options.noParallel ? 1 : ProcessInfo.processInfo.activeProcessorCount

        let outputs = parallelMap(jobs, maxConcurrency: concurrency) { job -> FileOutput? in
            if let deadline, Date() > deadline {
                return FileOutput(
                    displayPath: job.displayPath,
                    fileContext: .production,
                    moduleIDs: job.owningModules.map(\.id),
                    imports: [],
                    exportedImports: [],
                    requiredReasonAPIs: [],
                    findings: [],
                    inlineSuppressed: [:],
                    wasCached: false,
                    timedOut: true
                )
            }
            guard let content = try? String(contentsOfFile: job.absolutePath, encoding: .utf8) else {
                return nil
            }
            let fileContext = FileContextClassifier.classify(
                path: job.absolutePath,
                displayPath: job.displayPath,
                content: content,
                owningModules: job.owningModules
            )
            let contentHash = SHA256.hexDigest(of: content)
            let deploymentKey = "\(job.deploymentTargetIOS.map { String($0) } ?? "-"):\(job.deploymentTargetMacOS.map { String($0) } ?? "-")"
            let cacheKey = LintCache.cacheKey(
                fileContentHash: contentHash,
                ruleConfigHash: ruleConfigHash,
                fileContext: fileContext,
                displayPath: job.displayPath,
                deploymentKey: deploymentKey
            )

            if let cached = cache?.read(key: cacheKey) {
                let findings = cached.findings.compactMap { $0.toFinding() }
                let apis = Set(cached.requiredReasonAPIs.compactMap(RequiredReasonAPICategory.init(rawValue:)))
                return FileOutput(
                    displayPath: job.displayPath,
                    fileContext: fileContext,
                    moduleIDs: job.owningModules.map(\.id),
                    imports: Set(cached.imports),
                    exportedImports: Set(cached.exportedImports),
                    requiredReasonAPIs: apis,
                    findings: findings,
                    inlineSuppressed: cached.inlineSuppressed,
                    wasCached: true,
                    timedOut: false
                )
            }

            let parsed = ParsedSourceFile(
                path: job.absolutePath,
                displayPath: job.displayPath,
                content: content,
                fileContext: fileContext,
                moduleIDs: job.owningModules.map(\.id),
                primaryTarget: job.owningModules.first?.name,
                deploymentTargetIOS: job.deploymentTargetIOS,
                deploymentTargetMacOS: job.deploymentTargetMacOS
            )

            let (findings, suppressed) = runRules(on: parsed, rules: rules, config: config)

            if let cache {
                let entry = LintCache.Entry(
                    cacheFormatVersion: LintCache.Entry.currentFormatVersion,
                    imports: parsed.imports.sorted(),
                    exportedImports: parsed.exportedImports.sorted(),
                    requiredReasonAPIs: parsed.requiredReasonAPIs.map(\.rawValue).sorted(),
                    findings: findings.map(LintCache.CachedFinding.init(from:)),
                    inlineSuppressed: suppressed
                )
                cache.write(entry, forKey: cacheKey)
            }

            return FileOutput(
                displayPath: job.displayPath,
                fileContext: fileContext,
                moduleIDs: job.owningModules.map(\.id),
                imports: parsed.imports,
                exportedImports: parsed.exportedImports,
                requiredReasonAPIs: parsed.requiredReasonAPIs,
                findings: findings,
                inlineSuppressed: suppressed,
                wasCached: false,
                timedOut: false
            )
        }

        var findingsByRule = [String: [Finding]]()
        var inlineSuppressed = [String: String]()
        var importsByModule = [ModuleID: Set<String>]()
        var exportedImportsByModule = [ModuleID: Set<String>]()
        var apisByModule = [ModuleID: Set<RequiredReasonAPICategory>]()
        var fileContexts = [String: FileContext]()
        var hasUIFramework = false
        var parsedCount = 0
        var cachedCount = 0
        var timedOut = false

        for item in outputs.compactMap({ $0 }) {
            if item.timedOut {
                timedOut = true
                continue
            }
            if item.wasCached { cachedCount += 1 } else { parsedCount += 1 }
            fileContexts[item.displayPath] = item.fileContext
            if item.imports.contains("SwiftUI") || item.imports.contains("UIKit") {
                hasUIFramework = true
            }
            for modID in item.moduleIDs {
                importsByModule[modID, default: []].formUnion(item.imports)
                exportedImportsByModule[modID, default: []].formUnion(item.exportedImports)
                apisByModule[modID, default: []].formUnion(item.requiredReasonAPIs)
            }
            for finding in item.findings {
                // Apply line-level diff filtering when `--scope lines` is active.
                if let diffScope = options.gitDiffScope, options.lineLevelDiffOnly {
                    guard diffScope.includes(relativePath: item.displayPath, line: finding.line, lineLevelOnly: true) else {
                        continue
                    }
                }
                findingsByRule[finding.rule, default: []].append(finding)
                if let reason = item.inlineSuppressed[finding.id] {
                    inlineSuppressed[finding.id] = reason
                }
            }
        }

        // Deterministic ordering per rule.
        for key in findingsByRule.keys {
            findingsByRule[key]?.sort { lhs, rhs in
                if lhs.filePath != rhs.filePath { return (lhs.filePath ?? "") < (rhs.filePath ?? "") }
                if lhs.line != rhs.line { return (lhs.line ?? 0) < (rhs.line ?? 0) }
                if lhs.column != rhs.column { return (lhs.column ?? 0) < (rhs.column ?? 0) }
                return lhs.id < rhs.id
            }
        }

        return SourceAnalysisResult(
            findingsByRule: findingsByRule,
            inlineSuppressedReasons: inlineSuppressed,
            importsByModule: importsByModule,
            exportedImportsByModule: exportedImportsByModule,
            requiredReasonAPIsByModule: apisByModule,
            fileContexts: fileContexts,
            hasUIFramework: hasUIFramework,
            parsedFileCount: parsedCount,
            cachedFileCount: cachedCount,
            timedOut: timedOut
        )
    }

    private static func runRules(
        on file: ParsedSourceFile,
        rules: [any SourceRule],
        config: DoctorConfig
    ) -> (findings: [Finding], inlineSuppressed: [String: String]) {
        var findings = [Finding]()
        var suppressed = [String: String]()

        for rule in rules {
            // Fast import pre-filter.
            if !rule.requiredImports.isEmpty && file.imports.isDisjoint(with: rule.requiredImports) {
                continue
            }
            // Fast lexical pre-filter.
            if !rule.requiredSubstrings.isEmpty {
                let matches = rule.requiredSubstrings.contains { file.content.contains($0) }
                if !matches { continue }
            }

            let ruleFindings = rule.analyze(file: file, config: config)
            for finding in ruleFindings {
                // Skip findings originating inside `#Preview { ... }` or `PreviewProvider` subtrees
                // of production files (except `architecture/deprecated-apple-api`, which specifically
                // flags deprecated `PreviewProvider` declarations on iOS 17+ / macOS 14+).
                if let line = finding.line,
                   finding.rule != "architecture/deprecated-apple-api",
                   file.isInPreviewBlock(line: line)
                {
                    continue
                }
                findings.append(finding)
                if let line = finding.line {
                    let check = file.inlineDisables.suppression(for: finding.rule, atLine: line)
                    if check.suppressed {
                        suppressed[finding.id] = check.reason ?? "inline disable comment"
                    }
                }
            }
        }

        return (findings, suppressed)
    }

    private static func computeRuleConfigHash(rules: [any SourceRule], config: DoctorConfig) -> String {
        let ids = rules.map(\.metadata.id).sorted().joined(separator: ",")
        let t = config.thresholds
        let material = "\(ids)|gv:\(t.giantViewLines)|hc:\(t.highComplexity)|st:\(t.slowTypeCheckMs)"
        return String(SHA256.hexDigest(of: material).prefix(16))
    }

    private static func parseDeploymentTarget(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ".")
        if parts.count >= 2, let major = Double(parts[0]), let minor = Double(parts[1]) {
            return major + minor / 10.0
        }
        return Double(trimmed)
    }
}
