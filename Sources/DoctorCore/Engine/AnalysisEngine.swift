import Foundation

/// A diagnostic finding paired with its scheme and accepted/suppressed state.
public struct AnnotatedFinding: Sendable, Equatable {
    public let scheme: String
    public let finding: Finding
    public let accepted: Bool
    public let acceptedReason: String?

    public init(scheme: String, finding: Finding, accepted: Bool = false, acceptedReason: String? = nil) {
        self.scheme = scheme
        self.finding = finding
        self.accepted = accepted
        self.acceptedReason = acceptedReason
    }
}

/// Complete analysis results for one analyzed scheme.
public struct SchemeAnalysis: Sendable {
    public let scheme: String
    public let configuration: String
    public let summary: ScopeSummary
    public let buildBasis: BuildBasis
    public let calibration: BuildCalibration
    public let score: HealthScore?
    public let scoreOmittedReason: String?
    public let complete: Bool
    public let skippedChecks: [SkippedCheck]
    public let findings: [AnnotatedFinding]
    /// Number of Swift files actually scanned when diff-scoped (`--scope files|lines|--staged`), or `nil` for full scans.
    public let scannedSwiftFileCount: Int?

    public init(
        scheme: String,
        configuration: String,
        summary: ScopeSummary,
        buildBasis: BuildBasis,
        calibration: BuildCalibration,
        score: HealthScore?,
        scoreOmittedReason: String?,
        complete: Bool,
        skippedChecks: [SkippedCheck],
        findings: [AnnotatedFinding],
        scannedSwiftFileCount: Int? = nil
    ) {
        self.scheme = scheme
        self.configuration = configuration
        self.summary = summary
        self.buildBasis = buildBasis
        self.calibration = calibration
        self.score = score
        self.scoreOmittedReason = scoreOmittedReason
        self.complete = complete
        self.skippedChecks = skippedChecks
        self.findings = findings
        self.scannedSwiftFileCount = scannedSwiftFileCount
    }

    public var activeFindings: [AnnotatedFinding] {
        findings.filter { !$0.accepted }
    }

    public var acceptedFindings: [AnnotatedFinding] {
        findings.filter(\.accepted)
    }
}

/// Aggregate summary across all analyzed schemes.
public struct ReportSummary: Sendable, Equatable {
    public struct CategoryCounts: Sendable, Equatable {
        public let errors: Int
        public let warnings: Int

        public init(errors: Int, warnings: Int) {
            self.errors = errors
            self.warnings = warnings
        }
    }

    public let errorCount: Int
    public let warningCount: Int
    public let affectedFileCount: Int
    public let totalDiagnosticCount: Int
    public let scoredCount: Int
    public let notScoredCount: Int
    public let acceptedCount: Int
    public let score: Int?
    public let scoreLabel: ScoreLabel?
    public let byCategory: [Pillar: CategoryCounts]

    public init(
        errorCount: Int,
        warningCount: Int,
        affectedFileCount: Int,
        totalDiagnosticCount: Int,
        scoredCount: Int,
        notScoredCount: Int,
        acceptedCount: Int,
        score: Int?,
        scoreLabel: ScoreLabel?,
        byCategory: [Pillar: CategoryCounts]
    ) {
        self.errorCount = errorCount
        self.warningCount = warningCount
        self.affectedFileCount = affectedFileCount
        self.totalDiagnosticCount = totalDiagnosticCount
        self.scoredCount = scoredCount
        self.notScoredCount = notScoredCount
        self.acceptedCount = acceptedCount
        self.score = score
        self.scoreLabel = scoreLabel
        self.byCategory = byCategory
    }
}

/// Top-level result of running `AnalysisEngine` on a project directory.
public struct AnalysisReport: Sendable {
    public let directory: String
    public let projectName: String
    public let mode: String
    public let schemes: [SchemeAnalysis]
    public let diagnostics: [AnnotatedFinding]
    public let summary: ReportSummary
    public let complete: Bool
    public let skippedChecks: [SkippedCheck]
    public let elapsedMilliseconds: Int
    /// Number of Swift files actually scanned in diff-scoped runs (`--scope files|lines|--staged`), or `nil` for full scans.
    public let scannedSwiftFileCount: Int?

    public init(
        directory: String,
        projectName: String,
        mode: String = "full",
        schemes: [SchemeAnalysis],
        diagnostics: [AnnotatedFinding],
        summary: ReportSummary,
        complete: Bool,
        skippedChecks: [SkippedCheck],
        elapsedMilliseconds: Int,
        scannedSwiftFileCount: Int? = nil
    ) {
        self.directory = directory
        self.projectName = projectName
        self.mode = mode
        self.schemes = schemes
        self.diagnostics = diagnostics
        self.summary = summary
        self.complete = complete
        self.skippedChecks = skippedChecks
        self.elapsedMilliseconds = elapsedMilliseconds
        self.scannedSwiftFileCount = scannedSwiftFileCount
    }

    /// Exit code according to the configured blocking level, CI failure contexts, and optional `--warning-exit-code`.
    public func exitCode(
        blocking: BlockingLevel,
        warningExitCode: Int? = nil,
        ciContexts: Set<FileContext> = Set(DoctorConfig.SurfacesConfig.defaultContexts)
    ) -> Int32 {
        let active = diagnostics.filter { item in
            guard !item.accepted else { return false }
            if item.finding.scopeKind == .fileLevel && !ciContexts.contains(item.finding.fileContext) {
                return false
            }
            return true
        }
        let hasError = active.contains { $0.finding.severity == .error }
        let hasWarning = active.contains { $0.finding.severity == .warn }

        if hasError && blocking.blocks(.error) {
            return 1
        }
        if hasWarning && blocking.blocks(.warn) {
            return 1
        }
        if hasWarning, let code = warningExitCode {
            return Int32(code)
        }
        return 0
    }
}

/// Runs registered diagnostic rules across one or more schemes, applies `DoctorConfig`,
/// computes local 0–100 health scores, and orders findings worst-first.
public struct AnalysisEngine: Sendable {
    public struct Options: Sendable {
        public var categories: Set<Pillar>?
        public var includeWarnings: Bool
        public var basis: BuildBasis
        public var calibration: BuildCalibration
        public var buildLog: XcodeBuildLog?
        public var incrementalLog: XcodeBuildLog?
        public var online: Bool
        public var mode: String
        public var today: String
        public var gitHistory: GitHistory?
        public var elapsedMilliseconds: Int
        public var respectInlineDisables: Bool?
        public var noCache: Bool
        public var noParallel: Bool
        public var cacheDirectory: String?
        public var maxDurationSeconds: Double?
        public var gitDiffScope: GitDiffScope?
        public var lineLevelDiffOnly: Bool

        public init(
            categories: Set<Pillar>? = nil,
            includeWarnings: Bool = true,
            basis: BuildBasis = .static,
            calibration: BuildCalibration = BuildCalibration(),
            buildLog: XcodeBuildLog? = nil,
            incrementalLog: XcodeBuildLog? = nil,
            online: Bool = false,
            mode: String = "full",
            today: String = DoctorConfig.currentISODate(),
            gitHistory: GitHistory? = nil,
            elapsedMilliseconds: Int = 0,
            respectInlineDisables: Bool? = nil,
            noCache: Bool = false,
            noParallel: Bool = false,
            cacheDirectory: String? = LintCache.defaultDirectory(),
            maxDurationSeconds: Double? = nil,
            gitDiffScope: GitDiffScope? = nil,
            lineLevelDiffOnly: Bool = false
        ) {
            self.categories = categories
            self.includeWarnings = includeWarnings
            self.basis = basis
            self.calibration = calibration
            self.buildLog = buildLog
            self.incrementalLog = incrementalLog
            self.online = online
            self.mode = mode
            self.today = today
            self.gitHistory = gitHistory
            self.elapsedMilliseconds = elapsedMilliseconds
            self.respectInlineDisables = respectInlineDisables
            self.noCache = noCache
            self.noParallel = noParallel
            self.cacheDirectory = cacheDirectory
            self.maxDurationSeconds = maxDurationSeconds
            self.gitDiffScope = gitDiffScope
            self.lineLevelDiffOnly = lineLevelDiffOnly
        }
    }

    public let registry: RuleRegistry

    public init(registry: RuleRegistry = .default) {
        self.registry = registry
    }

    public func analyze(
        model: BuildModel,
        schemes: [String],
        configuration: String,
        config: DoctorConfig = .defaultConfig,
        options: Options = Options()
    ) throws -> AnalysisReport {
        var schemeReports = [SchemeAnalysis]()
        var allActiveDiagnostics = [AnnotatedFinding]()
        var allSkipped = [SkippedCheck]()
        var seenSkipped = Set<SkippedCheck>()

        for schemeName in schemes {
            let scope = try model.scope(scheme: schemeName, configuration: configuration)
            let summary = ScopeSummary(model: model, scope: scope)
            let analysis = analyzeScheme(
                model: model,
                summary: summary,
                config: config,
                options: options
            )
            schemeReports.append(analysis)
            allActiveDiagnostics.append(contentsOf: analysis.findings)
            for skipped in analysis.skippedChecks where seenSkipped.insert(skipped).inserted {
                allSkipped.append(skipped)
            }
        }

        let sortedDiagnostics = sortFindings(allActiveDiagnostics)
        let aggregateDiagnostics = schemes.count > 1
            ? Self.deduplicateAcrossSchemes(sortedDiagnostics)
            : sortedDiagnostics
        let active = aggregateDiagnostics.filter { !$0.accepted }
        let errorCount = active.filter { $0.finding.severity == .error }.count
        let warningCount = active.filter { $0.finding.severity == .warn }.count
        let scoredCount = active.filter { $0.finding.isScored }.count
        let notScoredCount = active.count - scoredCount
        let acceptedCount = aggregateDiagnostics.count - active.count

        var affectedFiles = Set<String>()
        for item in active {
            if let path = item.finding.filePath, !path.isEmpty {
                affectedFiles.insert(path)
            }
            for location in item.finding.locations {
                if let path = Self.extractFilePath(from: location) {
                    affectedFiles.insert(path)
                }
            }
        }

        var byCategory = [Pillar: ReportSummary.CategoryCounts]()
        for pillar in Pillar.allCases {
            let pillarFindings = active.filter { $0.finding.category == pillar }
            if !pillarFindings.isEmpty {
                byCategory[pillar] = ReportSummary.CategoryCounts(
                    errors: pillarFindings.filter { $0.finding.severity == .error }.count,
                    warnings: pillarFindings.filter { $0.finding.severity == .warn }.count
                )
            }
        }

        // Aggregate headline score across schemes = worst scheme score (nil if any scheme omitted its score).
        let aggregateScore: Int?
        let aggregateLabel: ScoreLabel?
        if !schemeReports.isEmpty && schemeReports.allSatisfy({ $0.score != nil }) {
            let worst = schemeReports.compactMap(\.score?.value).min()!
            aggregateScore = worst
            aggregateLabel = ScoreLabel.from(score: worst)
        } else {
            aggregateScore = nil
            aggregateLabel = nil
        }

        let reportSummary = ReportSummary(
            errorCount: errorCount,
            warningCount: warningCount,
            affectedFileCount: affectedFiles.count,
            totalDiagnosticCount: active.count,
            scoredCount: scoredCount,
            notScoredCount: notScoredCount,
            acceptedCount: acceptedCount,
            score: aggregateScore,
            scoreLabel: aggregateLabel,
            byCategory: byCategory
        )

        let complete = schemeReports.allSatisfy(\.complete)
        let rawProjectName = model.project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectName = rawProjectName.isEmpty
            ? URL(fileURLWithPath: model.root).lastPathComponent
            : rawProjectName
        let scannedOverride: Int? = options.gitDiffScope != nil
            ? (schemeReports.compactMap(\.scannedSwiftFileCount).max() ?? options.gitDiffScope?.changedFiles.count)
            : nil

        return AnalysisReport(
            directory: model.root,
            projectName: projectName,
            mode: options.mode,
            schemes: schemeReports,
            diagnostics: aggregateDiagnostics,
            summary: reportSummary,
            complete: complete,
            skippedChecks: allSkipped,
            elapsedMilliseconds: options.elapsedMilliseconds,
            scannedSwiftFileCount: scannedOverride
        )
    }

    /// Deduplicates aggregate file-level diagnostics across schemes by `(filePath, line, rule)` so
    /// shared modules compiled by N schemes do not inflate headline counts N×, while preserving
    /// every scheme's full per-scheme diagnostics in `report.schemes`.
    static func deduplicateAcrossSchemes(_ diagnostics: [AnnotatedFinding]) -> [AnnotatedFinding] {
        struct DedupKey: Hashable {
            let filePath: String
            let line: Int
            let rule: String
        }
        // Prefer active findings over accepted ones if a shared file is accepted in one scheme but active in another.
        let ordered = diagnostics.filter { !$0.accepted } + diagnostics.filter { $0.accepted }
        var ownerSchemeByKey = [DedupKey: String]()
        var result = [AnnotatedFinding]()
        result.reserveCapacity(diagnostics.count)

        for item in ordered {
            if let filePath = item.finding.filePath, !filePath.isEmpty, let line = item.finding.line {
                let key = DedupKey(filePath: filePath, line: line, rule: item.finding.rule)
                if let owner = ownerSchemeByKey[key] {
                    if owner != item.scheme {
                        continue
                    }
                } else {
                    ownerSchemeByKey[key] = item.scheme
                }
            }
            result.append(item)
        }
        return result
    }

    /// Standalone file-level analysis (used when `--scope files|lines|--staged` runs in a git repo
    /// that has no XcodeGen spec or `.xcodeproj`, such as a pure SwiftPM package).
    public func analyzeFiles(
        root: String,
        relativePaths: [String],
        config: DoctorConfig = .defaultConfig,
        options: Options = Options()
    ) -> AnalysisReport {
        let selectedRules = registry.rules.filter { rule in
            if let filter = options.categories, !filter.contains(rule.metadata.category) {
                return false
            }
            return true
        }

        var enabledSourceRules = [any SourceRule]()
        var skippedChecks = [SkippedCheck]()
        for rule in selectedRules {
            let setting = config.effectiveSetting(for: rule.metadata, registry: registry)
            guard setting.severity != nil else { continue }
            if let sourceRule = rule as? any SourceRule {
                enabledSourceRules.append(sourceRule)
            } else {
                skippedChecks.append(SkippedCheck(
                    rule: rule.metadata.id,
                    reason: "skipped in --scope \(options.mode) mode (whole-scheme rule)"
                ))
            }
        }

        let sourceAnalysis = SourceAnalyzer.analyzeFiles(
            root: root,
            relativePaths: relativePaths,
            rules: enabledSourceRules,
            config: config,
            options: SourceAnalyzer.Options(
                noCache: options.noCache,
                noParallel: options.noParallel,
                cacheDirectory: options.cacheDirectory,
                maxDurationSeconds: options.maxDurationSeconds,
                gitDiffScope: options.gitDiffScope,
                lineLevelDiffOnly: options.lineLevelDiffOnly
            )
        )
        if sourceAnalysis.timedOut {
            skippedChecks.append(SkippedCheck(rule: "source-ast", reason: "scan truncated by --max-duration"))
        }

        let respectInline = options.respectInlineDisables ?? config.respectInlineDisables
        let cliContexts = Set(config.surfaces.cli.includeContexts ?? DoctorConfig.SurfacesConfig.defaultContexts)
        var acceptedIDs = Set<String>()
        var acceptedReasons = [String: String]()
        var rawFindings = [Finding]()

        for rule in enabledSourceRules {
            let setting = config.effectiveSetting(for: rule.metadata, registry: registry)
            guard let effectiveSeverity = setting.severity else { continue }
            let overridden = isSeverityOverridden(for: rule.metadata, config: config)
            for var finding in sourceAnalysis.findingsByRule[rule.metadata.id] ?? [] {
                if overridden { finding.severity = effectiveSeverity }
                if !cliContexts.contains(finding.fileContext) { continue }
                if config.isIgnoredByScope(finding: finding, projectRoot: root, registry: registry) { continue }
                if !options.includeWarnings && finding.severity == .warn { continue }
                if respectInline, let reason = sourceAnalysis.inlineSuppressedReasons[finding.id] {
                    acceptedIDs.insert(finding.id)
                    acceptedReasons[finding.id] = reason
                } else if let entry = config.acceptedEntry(for: finding, today: options.today) {
                    acceptedIDs.insert(finding.id)
                    if let reason = entry.reason { acceptedReasons[finding.id] = reason }
                }
                rawFindings.append(finding)
            }
        }

        let annotated = sortFindings(rawFindings.map { finding in
            AnnotatedFinding(
                scheme: "files",
                finding: finding,
                accepted: acceptedIDs.contains(finding.id),
                acceptedReason: acceptedReasons[finding.id]
            )
        })

        let active = annotated.filter { !$0.accepted }
        let errorCount = active.filter { $0.finding.severity == .error }.count
        let warningCount = active.filter { $0.finding.severity == .warn }.count
        let affectedFiles = Set(active.compactMap(\.finding.filePath))
        var byCategory = [Pillar: ReportSummary.CategoryCounts]()
        for pillar in Pillar.allCases {
            let pf = active.filter { $0.finding.category == pillar }
            if !pf.isEmpty {
                byCategory[pillar] = ReportSummary.CategoryCounts(
                    errors: pf.filter { $0.finding.severity == .error }.count,
                    warnings: pf.filter { $0.finding.severity == .warn }.count
                )
            }
        }

        let summary = ReportSummary(
            errorCount: errorCount,
            warningCount: warningCount,
            affectedFileCount: affectedFiles.count,
            totalDiagnosticCount: active.count,
            scoredCount: 0,
            notScoredCount: active.count,
            acceptedCount: annotated.count - active.count,
            score: nil,
            scoreLabel: nil,
            byCategory: byCategory
        )

        return AnalysisReport(
            directory: root,
            projectName: URL(fileURLWithPath: root).lastPathComponent,
            mode: options.mode,
            schemes: [],
            diagnostics: annotated,
            summary: summary,
            complete: false,
            skippedChecks: skippedChecks,
            elapsedMilliseconds: options.elapsedMilliseconds,
            scannedSwiftFileCount: sourceAnalysis.parsedFileCount + sourceAnalysis.cachedFileCount
        )
    }

    private func analyzeScheme(
        model: BuildModel,
        summary: ScopeSummary,
        config: DoctorConfig,
        options: Options
    ) -> SchemeAnalysis {
        let isFileScopedDiff = options.gitDiffScope != nil

        let selectedRules = registry.rules.filter { rule in
            if let filter = options.categories, !filter.contains(rule.metadata.category) {
                return false
            }
            return true
        }

        // Collect all enabled SourceRules so we can parse every first-party Swift file ONCE in parallel.
        var enabledSourceRules = [any SourceRule]()
        for rule in selectedRules {
            let setting = config.effectiveSetting(for: rule.metadata, registry: registry)
            guard setting.severity != nil else { continue }
            if let sourceRule = rule as? any SourceRule {
                enabledSourceRules.append(sourceRule)
            }
        }

        let sourceAnalysis = SourceAnalyzer.analyze(
            model: model,
            summary: summary,
            rules: enabledSourceRules,
            config: config,
            options: SourceAnalyzer.Options(
                noCache: options.noCache,
                noParallel: options.noParallel,
                cacheDirectory: options.cacheDirectory,
                maxDurationSeconds: options.maxDurationSeconds,
                gitDiffScope: options.gitDiffScope,
                lineLevelDiffOnly: options.lineLevelDiffOnly
            )
        )

        let context = RuleContext(
            model: model,
            summary: summary,
            config: config,
            calibration: options.calibration,
            buildLog: options.buildLog,
            incrementalLog: options.incrementalLog,
            gitHistory: options.gitHistory,
            online: options.online,
            sourceAnalysis: sourceAnalysis
        )

        var rawFindings = [Finding]()
        var skippedChecks = [SkippedCheck]()
        var activePillarsSet = Set<Pillar>()

        if sourceAnalysis.timedOut {
            skippedChecks.append(SkippedCheck(rule: "source-ast", reason: "scan truncated by --max-duration"))
        }

        let cliContexts = Set(config.surfaces.cli.includeContexts ?? DoctorConfig.SurfacesConfig.defaultContexts)
        let ciContexts = Set(config.surfaces.ciFailure.includeContexts ?? DoctorConfig.SurfacesConfig.defaultContexts)
        let visibleContexts = cliContexts.union(ciContexts)

        for rule in selectedRules {
            let setting = config.effectiveSetting(for: rule.metadata, registry: registry)
            guard let effectiveSeverity = setting.severity else {
                continue
            }
            // Log-only rules only run when a build log is supplied; static mode doesn't mark them incomplete.
            if rule.metadata.needs.contains(.log) && options.buildLog == nil {
                continue
            }
            activePillarsSet.insert(rule.metadata.category)

            // In `--scope files|lines|--staged`, whole-scheme rules are skipped and listed in skippedChecks.
            if isFileScopedDiff && rule.metadata.scopeSupport == .wholeScheme {
                skippedChecks.append(SkippedCheck(
                    rule: rule.metadata.id,
                    reason: "skipped in --scope \(options.mode) mode (whole-scheme rule)"
                ))
                continue
            }

            let output = rule.run(context: context)
            if let reason = output.skippedReason {
                skippedChecks.append(SkippedCheck(rule: rule.metadata.id, reason: reason))
            }

            let ruleOverridden = isSeverityOverridden(for: rule.metadata, config: config)
            for var finding in output.findings {
                // Respect explicit config severity overrides (e.g., promoting warn -> error or vice versa).
                if ruleOverridden {
                    finding.severity = effectiveSeverity
                }
                // Exclude non-production file contexts (test, preview, generated) unless enabled via surfaces.
                if finding.scopeKind == .fileLevel && !visibleContexts.contains(finding.fileContext) {
                    continue
                }
                if config.isIgnoredByScope(finding: finding, projectRoot: model.root, registry: registry) {
                    continue
                }
                rawFindings.append(finding)
            }
        }

        // Surface build-log completeness warnings (missing timing summary, partial/truncated log) in skippedChecks.
        if let log = options.buildLog {
            if !log.hasBuildTimingSummary {
                skippedChecks.append(SkippedCheck(
                    rule: "build/timing-summary",
                    reason: "build log has no Build Timing Summary; pass -showBuildTimingSummary to xcodebuild for task-second calibration"
                ))
            }
            for warning in log.parseWarnings {
                skippedChecks.append(SkippedCheck(
                    rule: "build/log-parser",
                    reason: warning
                ))
            }
        }

        // Identify accepted findings (non-expired entries in ignore.findings + inline disable comments).
        let respectInline = options.respectInlineDisables ?? config.respectInlineDisables
        var acceptedIDs = Set<String>()
        var acceptedReasons = [String: String]()
        for finding in rawFindings {
            if respectInline, let inlineReason = sourceAnalysis.inlineSuppressedReasons[finding.id] {
                acceptedIDs.insert(finding.id)
                acceptedReasons[finding.id] = inlineReason
            } else if let entry = config.acceptedEntry(for: finding, today: options.today) {
                acceptedIDs.insert(finding.id)
                if let reason = entry.reason {
                    acceptedReasons[finding.id] = reason
                }
            }
        }

        // Determine if score should be omitted (partial CLI filter or diff scope).
        // Missing third-party checkouts in offline mode keep the 0–100 score active (all 5 code-quality
        // pillars run normally alongside a partial Build pillar) while recording a warning + skippedCheck.
        let isPartialRun = options.categories != nil || !options.includeWarnings || options.mode != "full" || isFileScopedDiff
        let missingThirdParty = summary.missingPackages
        let missingCheckouts = !missingThirdParty.isEmpty

        var extraScoreWarnings = [String]()
        if missingCheckouts && !isFileScopedDiff {
            let names = missingThirdParty.sorted().prefix(5).joined(separator: ", ")
            let suffix = missingThirdParty.count > 5 ? ", …" : ""
            let noun = missingThirdParty.count == 1 ? "checkout is" : "checkouts are"
            let reason = "\(missingThirdParty.count) remote package \(noun) missing (\(names)\(suffix)); pass --fetch or --checkouts to complete Build analysis"
            if !skippedChecks.contains(where: { $0.rule == "build/third-party-source" }) {
                skippedChecks.append(SkippedCheck(rule: "build/third-party-source", reason: reason))
            }
            extraScoreWarnings.append("Build pillar is partial (\(reason)).")
        }

        let scoreOmittedReason: String?
        if isPartialRun {
            if options.categories != nil {
                scoreOmittedReason = "score omitted for --category filtered run"
            } else if !options.includeWarnings {
                scoreOmittedReason = "score omitted when --no-warnings is active"
            } else {
                scoreOmittedReason = "score omitted for partial (\(options.mode)) run"
            }
        } else {
            scoreOmittedReason = nil
        }

        // Always compute score impacts (even on partial runs, we only suppress the headline score,
        // or attach impacts so worst-first sorting stays consistent).
        let activePillars = Pillar.allCases.filter { activePillarsSet.contains($0) }
        let resolvedActive = activePillars.isEmpty ? registry.registeredPillars : activePillars
        // Accessibility is marked notApplicable when the scheme has no SwiftUI or UIKit code.
        var applicablePillars = Set(resolvedActive)
        if !sourceAnalysis.hasUIFramework {
            applicablePillars.remove(.accessibility)
        }
        let productionCount = sourceAnalysis.fileContexts.values.filter { $0 == .production }.count
        let effectiveProductionFiles = productionCount > 0 ? productionCount : summary.productionSwiftFiles

        let scorerInput = HealthScorer.Input(
            activePillars: resolvedActive,
            applicablePillars: applicablePillars,
            basis: options.basis,
            calibration: options.calibration,
            productionSwiftFiles: effectiveProductionFiles,
            acceptedFindingIDs: acceptedIDs,
            scoredFileContexts: ciContexts,
            extraWarnings: extraScoreWarnings
        )
        let scored = HealthScorer.score(findings: rawFindings, input: scorerInput)

        // Filter out warnings from reported output if `--no-warnings` is active.
        let filteredFindings = scored.findings.filter { finding in
            if !options.includeWarnings && finding.severity == .warn {
                return false
            }
            return true
        }

        let annotated = sortFindings(filteredFindings.map { finding in
            AnnotatedFinding(
                scheme: summary.scope.scheme.name,
                finding: finding,
                accepted: acceptedIDs.contains(finding.id),
                acceptedReason: acceptedReasons[finding.id]
            )
        })

        let complete = skippedChecks.isEmpty && !missingCheckouts
        let scannedCount: Int? = isFileScopedDiff ? (sourceAnalysis.parsedFileCount + sourceAnalysis.cachedFileCount) : nil
        return SchemeAnalysis(
            scheme: summary.scope.scheme.name,
            configuration: summary.scope.configuration,
            summary: summary,
            buildBasis: options.basis,
            calibration: options.calibration,
            score: scoreOmittedReason == nil ? scored.score : nil,
            scoreOmittedReason: scoreOmittedReason,
            complete: complete,
            skippedChecks: skippedChecks,
            findings: annotated,
            scannedSwiftFileCount: scannedCount
        )
    }

    private func isSeverityOverridden(for metadata: RuleMetadata, config: DoctorConfig) -> Bool {
        let shortName = metadata.id.split(separator: "/", maxSplits: 1).last.map(String.init) ?? metadata.id
        if config.rules.keys.contains(where: { $0 == metadata.id || $0 == shortName || registry.resolveRuleID($0) == metadata.id }) {
            return true
        }
        if config.categories[metadata.category] != nil {
            return true
        }
        return false
    }

    /// Deterministic worst-first ordering:
    /// 1. Scored findings before unscored findings
    /// 2. Higher headline point impact first
    /// 3. Errors before warnings
    /// 4. Higher cold workShare first (for unscored cold Build hotspots)
    /// 5. Higher fanoutScore / incremental downstreamShare first (for incremental hotspots like build/rebuild-fanout)
    /// 6. Stable tie-break on rule ID, scheme, finding ID
    private func sortFindings(_ items: [AnnotatedFinding]) -> [AnnotatedFinding] {
        items.sorted { lhs, rhs in
            let lScored = lhs.finding.isScored
            let rScored = rhs.finding.isScored
            if lScored != rScored { return lScored }

            let lPts = lhs.finding.scoreImpact?.headlinePoints ?? 0
            let rPts = rhs.finding.scoreImpact?.headlinePoints ?? 0
            if lPts != rPts { return lPts > rPts }

            if lhs.finding.severity != rhs.finding.severity {
                return lhs.finding.severity < rhs.finding.severity
            }

            let lShare = lhs.finding.cost?.cold?.workShare ?? 0
            let rShare = rhs.finding.cost?.cold?.workShare ?? 0
            if lShare != rShare { return lShare > rShare }

            let lFanout = Self.fanoutScore(of: lhs.finding)
            let rFanout = Self.fanoutScore(of: rhs.finding)
            if lFanout != rFanout { return lFanout > rFanout }

            let lDownstream = lhs.finding.cost?.incremental?.downstreamShare ?? 0
            let rDownstream = rhs.finding.cost?.incremental?.downstreamShare ?? 0
            if lDownstream != rDownstream { return lDownstream > rDownstream }

            if lhs.finding.rule != rhs.finding.rule { return lhs.finding.rule < rhs.finding.rule }
            if lhs.scheme != rhs.scheme { return lhs.scheme < rhs.scheme }
            return lhs.finding.id < rhs.finding.id
        }
    }

    private static func fanoutScore(of finding: Finding) -> Double {
        guard case let .object(pairs) = finding.evidence else { return 0 }
        for (key, value) in pairs where key == "fanoutScore" {
            switch value {
            case let .integer(n): return Double(n)
            case let .decimal(d, _): return d
            default: break
            }
        }
        return 0
    }

    /// Extracts a file path from a finding's `locations` entry, ignoring non-file labels
    /// such as `target:App [Lint]` or `chain: A -> B`.
    static func extractFilePath(from location: String) -> String? {
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let nonFilePrefixes = ["target:", "chain:", "package:", "module:", "scheme:"]
        if nonFilePrefixes.contains(where: { trimmed.hasPrefix($0) }) {
            return nil
        }
        // Strip trailing annotation like " (842ms)" if present.
        var candidate = trimmed
        if let parenRange = candidate.range(of: " (") {
            candidate = String(candidate[..<parenRange.lowerBound])
        }
        // Strip :line or :line:col suffixes.
        if let lineCol = candidate.range(of: #":\d+(?::\d+)?$"#, options: .regularExpression) {
            candidate = String(candidate[..<lineCol.lowerBound])
        }
        guard !candidate.isEmpty else { return nil }
        // Must look like a file path (contains '/' or a recognized file extension).
        if candidate.contains("/") {
            return candidate
        }
        let knownExtensions = [".swift", ".m", ".mm", ".c", ".h", ".yml", ".yaml", ".json", ".xcconfig", ".plist", ".pbxproj"]
        if knownExtensions.contains(where: { candidate.lowercased().hasSuffix($0) }) {
            return candidate
        }
        return nil
    }
}
