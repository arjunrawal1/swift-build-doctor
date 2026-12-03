import ArgumentParser
import DoctorCore
import Foundation

extension BlockingLevel: ExpressibleByArgument {}
extension BuildBasis: ExpressibleByArgument {}

struct AnalyzeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "analyze",
        abstract: "Scan a Swift/Xcode project, compute its 0-100 health score, and report ranked findings.",
        discussion: """
        Default command. Reads doctor.config.json (if present), resolves the project model,
        runs all enabled diagnostic rules, computes the unified local 0-100 score, and prints
        either a concise terminal report or versioned camelCase JSON.

        Examples:
          swift-doctor
          swift-doctor ./MyApp --scheme App --verbose
          swift-doctor ./MyApp --scheme App --build-log ci-build.log --json
          swift-doctor ./MyApp --scheme App --json --json-out report.json
          swift-doctor ./MyApp --score
          swift-doctor ./MyApp --blocking warning --no-color
        """
    )

    @Argument(help: "Repository directory, XcodeGen spec, or .xcodeproj path. Defaults to current directory (or config rootDir).")
    var path: String?

    @Option(name: .long, help: "Scheme(s) or target(s) to analyze. Repeatable and comma-separated (e.g. --scheme App,Widget).")
    var scheme: [String] = []

    @Option(name: .long, help: "Build configuration to analyze (default: Debug or doctor.config.json).")
    var configuration: String?

    @Option(name: .long, help: ArgumentHelp("Explicit XcodeGen spec or .xcodeproj path when multiple exist.", valueName: "path"))
    var project: String?

    @Option(name: .long, help: ArgumentHelp("Directory containing SwiftPM checkouts (e.g. SourcePackages/checkouts).", valueName: "dir"))
    var checkouts: String?

    @Option(name: [.customLong("build-log"), .customLong("log")], help: ArgumentHelp("Path to a plain-text xcodebuild log (local or CI) to calibrate Build timings and enable log rules.", valueName: "file"))
    var buildLog: String?

    @Option(name: .long, help: ArgumentHelp("Optional incremental xcodebuild text log to pair with --build-log for a measured Build score.", valueName: "file"))
    var incrementalLog: String?

    @Flag(name: .long, help: "Download packages pinned in Package.resolved into --checkouts or the cache.")
    var fetch = false

    @Flag(name: .long, help: "Enable network lookups (e.g. GitHub Releases XCFramework checks). Off by default.")
    var online = false

    @Option(name: .long, help: ArgumentHelp("Measured cold build wall-clock time in seconds for static savings calibration.", valueName: "seconds"))
    var coldSeconds: Double?

    @Option(name: .long, help: ArgumentHelp("Measured incremental build wall-clock time in seconds.", valueName: "seconds"))
    var incrementalSeconds: Double?

    @Flag(name: .long, help: "Show every finding, full locations, fix steps, and finding IDs.")
    var verbose = false

    @Flag(name: .long, help: "Print only the numeric headline score (0-100) and exit 0.")
    var score = false

    @Flag(name: .long, help: "Emit one versioned camelCase JSON document to stdout.")
    var json = false

    @Option(name: .long, help: ArgumentHelp("Write the JSON report to a file.", valueName: "path"))
    var jsonOut: String?

    @Flag(name: .long, help: "Emit single-line compact JSON (implies --json unless --json-out is used).")
    var jsonCompact = false

    @Option(name: .long, help: "Restrict analysis to specific pillar(s) (Build, Performance, Correctness, Architecture, Security, Accessibility). Repeatable; omits headline score.")
    var category: [String] = []

    @Flag(name: .long, inversion: .prefixedNo, help: "Include or omit warnings (passing --no-warnings omits headline score).")
    var warnings: Bool?

    @Option(name: .long, help: "Minimum severity that fails the run with exit code 1: error, warning, or none.")
    var blocking: BlockingLevel?

    @Option(name: .long, help: ArgumentHelp("Custom non-zero exit code when warnings are present without blocking errors.", valueName: "code"))
    var warningExitCode: Int?

    @Option(name: .long, help: "Require a specific Build measurement basis (static, log, or measured).")
    var basis: BuildBasis?

    @Option(name: .long, help: "Scan scope: full (default), files (changed Swift files), or lines (changed lines only).")
    var scope: String?

    @Option(name: .long, help: ArgumentHelp("Git base ref for --scope files|lines (e.g. origin/main).", valueName: "ref"))
    var base: String?

    @Flag(name: .long, help: "Scan only staged Swift files from the git index (file-level rules only).")
    var staged = false

    @Flag(name: .long, help: "Include untracked Swift files when using --scope files|lines.")
    var includeUntracked = false

    @Flag(name: .long, help: "Ignore inline // swift-doctor-disable comments during analysis.")
    var noRespectInlineDisables = false

    @Flag(name: .long, help: "Bypass the on-disk SwiftPM manifest and lint caches.")
    var noCache = false

    @Flag(name: .long, help: "Disable parallel file/manifest loading and AST parsing.")
    var noParallel = false

    @Option(name: .long, help: ArgumentHelp("Optional soft wall-clock duration budget in seconds.", valueName: "seconds"))
    var maxDuration: Double?

    @Flag(name: [.short, .long], help: "Non-interactive mode: analyze all schemes automatically when multiple exist.")
    var yes = false

    @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off (defaults to TTY detection, respecting NO_COLOR).")
    var color: Bool?

    @Option(name: .long, help: ArgumentHelp("Deprecated alias for --json (terminal | json).", visibility: .hidden))
    var format: OutputFormat?

    func run() throws {
        let startTime = Date()
        let emitJSON = json || jsonCompact || (format == .json)
        let compact = jsonCompact

        if let format {
            var stderr = StandardError()
            print("warning: --format \(format.rawValue) is deprecated; use --json instead.", to: &stderr)
        }

        let targetPath = Paths.absolute(path ?? ".")
        do {
            let (rootDir, explicitProject) = Self.resolveProjectLocation(path: targetPath, explicitProject: project)
            let config = try DoctorConfig.load(startingAt: rootDir)

            // Apply config.rootDir if user did not pass an explicit positional path.
            let effectiveRoot: String
            let effectiveProject: String?
            if path == nil, let configuredRoot = config.rootDir, !configuredRoot.isEmpty {
                let configDir = config.sourcePath.map { Paths.parent($0) } ?? rootDir
                let joined = configuredRoot.hasPrefix("/") ? configuredRoot : Paths.join(configDir, configuredRoot)
                (effectiveRoot, effectiveProject) = Self.resolveProjectLocation(path: joined, explicitProject: project)
            } else {
                effectiveRoot = rootDir
                effectiveProject = explicitProject
            }

            // Parse optional xcodebuild text logs to upgrade Build basis from static -> log / measured.
            let parsedBuildLog: XcodeBuildLog? = try buildLog.map {
                try XcodeBuildLogParser.parse(fileAt: Paths.absolute($0))
            }
            let parsedIncrementalLog: XcodeBuildLog? = try incrementalLog.map {
                try XcodeBuildLogParser.parse(fileAt: Paths.absolute($0))
            }

            let usableBuildLog = (parsedBuildLog?.isTruncatedOrEmpty == false) ? parsedBuildLog : nil
            let usableIncrementalLog = (parsedIncrementalLog?.isTruncatedOrEmpty == false) ? parsedIncrementalLog : nil

            let actualBasis: BuildBasis
            if usableBuildLog != nil && (usableIncrementalLog != nil || incrementalSeconds != nil) {
                actualBasis = .measured
            } else if usableBuildLog != nil {
                actualBasis = .log
            } else {
                actualBasis = .static
            }

            // Validate basis requirement against available measurements.
            let requiredBasis = basis ?? config.basis
            if let requiredBasis, requiredBasis != actualBasis {
                let rank: (BuildBasis) -> Int = { b in
                    switch b {
                    case .static: return 0
                    case .log: return 1
                    case .measured: return 2
                    }
                }
                if rank(actualBasis) < rank(requiredBasis) {
                    throw DoctorError("Requested basis '\(requiredBasis.rawValue)' is unavailable (resolved '\(actualBasis.rawValue)'). Pass --build-log <file> for 'log', or --build-log <file> with --incremental-seconds/--incremental-log (or `swift-doctor measure`) for 'measured'.")
                }
            }

            // Parse optional --category filters.
            let categoryFilter: Set<Pillar>?
            if category.isEmpty {
                categoryFilter = nil
            } else {
                var parsed = Set<Pillar>()
                for item in category {
                    for token in item.split(separator: ",") {
                        let trimmed = String(token).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { continue }
                        guard let pillar = Pillar.parse(trimmed) else {
                            let valid = Pillar.allCases.map(\.rawValue).joined(separator: ", ")
                            throw DoctorError("Unknown category '\(trimmed)'. Valid categories: \(valid).")
                        }
                        parsed.insert(pillar)
                    }
                }
                categoryFilter = parsed.isEmpty ? nil : parsed
            }

            let effectiveConfigName = configuration ?? config.configuration ?? "Debug"
            let effectiveWarnings = warnings ?? config.warnings
            let effectiveBlocking = blocking ?? config.blocking
            let effectiveVerbose = verbose || config.verbose
            let effectiveRespectInline = noRespectInlineDisables ? false : config.respectInlineDisables

            let rawScope = (scope ?? (staged ? "staged" : config.scope)).lowercased()
            let effectiveMode: String
            switch rawScope {
            case "all", "full": effectiveMode = staged ? "staged" : "full"
            case "files": effectiveMode = staged ? "staged" : "files"
            case "lines": effectiveMode = "lines"
            case "staged": effectiveMode = "staged"
            case "changed", "diff": effectiveMode = "files"
            default:
                throw DoctorError("Unknown --scope '\(rawScope)'. Valid scopes: full, files, lines.")
            }

            let isDiffScoped = staged || effectiveMode == "files" || effectiveMode == "lines" || effectiveMode == "staged"
            let gitDiffScope: GitDiffScope? = isDiffScoped
                ? try GitDiffScope.compute(
                    root: effectiveRoot,
                    staged: staged || effectiveMode == "staged",
                    base: base ?? config.base,
                    includeUntracked: includeUntracked
                )
                : nil

            let calibration: BuildCalibration
            if let parsedBuildLog {
                calibration = parsedBuildLog.calibration(
                    incrementalLog: parsedIncrementalLog,
                    coldSecondsOverride: coldSeconds,
                    incrementalSecondsOverride: incrementalSeconds
                )
            } else {
                calibration = BuildCalibration(
                    coldSeconds: coldSeconds,
                    incrementalSeconds: incrementalSeconds
                )
            }

            let engine = AnalysisEngine(registry: .default)
            let ciContexts = Set(config.surfaces.ciFailure.includeContexts ?? DoctorConfig.SurfacesConfig.defaultContexts)

            var loaderOptions = ModelLoader.Options(root: effectiveRoot)
            loaderOptions.project = effectiveProject
            loaderOptions.configuration = effectiveConfigName
            loaderOptions.checkouts = checkouts.map { Paths.absolute($0) }
            loaderOptions.fetch = fetch
            loaderOptions.noCache = noCache
            loaderOptions.noParallel = noParallel

            var report: AnalysisReport
            if isDiffScoped {
                let engineOptions = AnalysisEngine.Options(
                    categories: categoryFilter,
                    includeWarnings: effectiveWarnings,
                    basis: actualBasis,
                    calibration: calibration,
                    buildLog: parsedBuildLog,
                    incrementalLog: parsedIncrementalLog,
                    online: online,
                    mode: effectiveMode,
                    gitHistory: nil,
                    elapsedMilliseconds: max(Int(Date().timeIntervalSince(startTime) * 1000.0), 1),
                    respectInlineDisables: effectiveRespectInline,
                    noCache: noCache,
                    noParallel: noParallel,
                    maxDurationSeconds: maxDuration,
                    gitDiffScope: gitDiffScope,
                    lineLevelDiffOnly: effectiveMode == "lines"
                )
                if let model = try? ModelLoader.load(loaderOptions),
                   let chosenSchemes = try? resolveSchemes(model: model, config: config, emitJSON: emitJSON)
                {
                    report = try engine.analyze(
                        model: model,
                        schemes: chosenSchemes,
                        configuration: effectiveConfigName,
                        config: config,
                        options: engineOptions
                    )
                } else {
                    let changedPaths = Array(gitDiffScope?.changedFiles ?? []).sorted()
                    report = engine.analyzeFiles(
                        root: effectiveRoot,
                        relativePaths: changedPaths,
                        config: config,
                        options: engineOptions
                    )
                }
            } else {
                let model = try ModelLoader.load(loaderOptions)
                let chosenSchemes = try resolveSchemes(model: model, config: config, emitJSON: emitJSON)
                let gitHistory = GitHistory.load(root: model.root)
                let elapsedBeforeEngine = Int(Date().timeIntervalSince(startTime) * 1000.0)
                report = try engine.analyze(
                    model: model,
                    schemes: chosenSchemes,
                    configuration: effectiveConfigName,
                    config: config,
                    options: AnalysisEngine.Options(
                        categories: categoryFilter,
                        includeWarnings: effectiveWarnings,
                        basis: actualBasis,
                        calibration: calibration,
                        buildLog: parsedBuildLog,
                        incrementalLog: parsedIncrementalLog,
                        online: online,
                        mode: "full",
                        gitHistory: gitHistory,
                        elapsedMilliseconds: max(elapsedBeforeEngine, 1),
                        respectInlineDisables: effectiveRespectInline,
                        noCache: noCache,
                        noParallel: noParallel,
                        maxDurationSeconds: maxDuration
                    )
                )
            }

            let totalElapsed = max(Int(Date().timeIntervalSince(startTime) * 1000.0), 1)
            report = AnalysisReport(
                directory: report.directory,
                projectName: report.projectName,
                mode: report.mode,
                schemes: report.schemes,
                diagnostics: report.diagnostics,
                summary: report.summary,
                complete: report.complete,
                skippedChecks: report.skippedChecks,
                elapsedMilliseconds: totalElapsed,
                scannedSwiftFileCount: report.scannedSwiftFileCount
            )

            if let maxDuration, Double(totalElapsed) / 1000.0 > maxDuration {
                var stderr = StandardError()
                print("warning: analysis took \(String(format: "%.2fs", Double(totalElapsed) / 1000.0)), exceeding --max-duration \(maxDuration)s.", to: &stderr)
            }

            let includeAccepted = config.surfaces.cli.includeAccepted ?? false

            if let jsonOut {
                let outputPath = Paths.absolute(jsonOut)
                let content = JSONReport.render(report, includeAccepted: includeAccepted, compact: compact)
                try content.write(toFile: outputPath, atomically: true, encoding: .utf8)
            }

            if score {
                guard let value = report.summary.score else {
                    let reason = report.schemes.compactMap(\.scoreOmittedReason).first ?? "score omitted"
                    var stderr = StandardError()
                    print("error: \(reason)", to: &stderr)
                    throw ExitCode(1)
                }
                print(value)
                return
            }

            if emitJSON {
                print(JSONReport.render(report, includeAccepted: includeAccepted, compact: compact), terminator: "")
            } else {
                let useColor = resolveColor(override: color)
                let maxFindings = config.surfaces.cli.maxFindings ?? 3
                let rendered = TerminalReport.render(
                    report,
                    options: TerminalReport.Options(
                        verbose: effectiveVerbose,
                        maxFindings: maxFindings,
                        includeAccepted: includeAccepted,
                        color: useColor
                    )
                )
                print(rendered, terminator: "")
            }

            let code = report.exitCode(blocking: effectiveBlocking, warningExitCode: warningExitCode, ciContexts: ciContexts)
            if code != 0 {
                throw ExitCode(code)
            }
        } catch let exit as ExitCode {
            throw exit
        } catch let error as DoctorError {
            try emitFailure(code: "doctor_error", message: error.message, directory: targetPath, startTime: startTime, emitJSON: emitJSON, compact: compact)
        } catch let error as ConfigError {
            try emitFailure(code: "config_error", message: error.localizedDescription, directory: targetPath, startTime: startTime, emitJSON: emitJSON, compact: compact)
        } catch {
            try emitFailure(code: "internal_error", message: error.localizedDescription, directory: targetPath, startTime: startTime, emitJSON: emitJSON, compact: compact)
        }
    }

    private func emitFailure(
        code: String,
        message: String,
        directory: String,
        startTime: Date,
        emitJSON: Bool,
        compact: Bool
    ) throws -> Never {
        let elapsed = max(Int(Date().timeIntervalSince(startTime) * 1000.0), 0)
        if emitJSON {
            print(
                JSONReport.renderError(
                    code: code,
                    message: message,
                    directory: directory,
                    elapsedMilliseconds: elapsed,
                    compact: compact
                ),
                terminator: ""
            )
        } else {
            var stderr = StandardError()
            print("error: \(message)", to: &stderr)
        }
        throw ExitCode(1)
    }

    private func resolveSchemes(model: BuildModel, config: DoctorConfig, emitJSON: Bool) throws -> [String] {
        // 1. Explicit CLI --scheme flags (repeatable + comma-separated).
        if !scheme.isEmpty {
            var requested = [String]()
            for entry in scheme {
                for part in entry.split(separator: ",") {
                    let trimmed = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && !requested.contains(trimmed) {
                        requested.append(trimmed)
                    }
                }
            }
            if !requested.isEmpty { return requested }
        }

        // 2. Configured schemes in doctor.config.json.
        if let configured = config.schemes, !configured.isEmpty {
            return configured
        }

        let available = model.schemeNames
        if available.count == 1 {
            return available
        }
        guard !available.isEmpty else {
            throw DoctorError("\(model.project.name) has no schemes and no targets.")
        }

        // 3. -y / --yes selects all available schemes.
        if yes {
            return available
        }

        // 4. Interactive prompt if terminal TTY.
        if !emitJSON, !score, isatty(STDIN_FILENO) == 1, isatty(STDERR_FILENO) == 1 {
            var stderr = StandardError()
            print("Schemes in \(model.project.name):", to: &stderr)
            for (index, name) in available.enumerated() {
                print("  \(index + 1). \(name)", to: &stderr)
            }
            print("Scheme number, name, or 'all': ", terminator: "", to: &stderr)
            if let answer = readLine()?.trimmingCharacters(in: .whitespaces), !answer.isEmpty {
                if answer.lowercased() == "all" {
                    return available
                }
                if let number = Int(answer), available.indices.contains(number - 1) {
                    return [available[number - 1]]
                }
                return answer.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            throw DoctorError("No scheme was chosen.")
        }

        throw DoctorError("Choose a scheme with --scheme (or pass --yes to scan all). Available: \(available.joined(separator: ", ")).")
    }

    private func resolveColor(override: Bool?) -> Bool {
        if let override { return override }
        let env = ProcessInfo.processInfo.environment
        if let noColor = env["NO_COLOR"], !noColor.isEmpty {
            return false
        }
        return isatty(STDOUT_FILENO) == 1
    }

    static func resolveProjectLocation(path: String, explicitProject: String?) -> (root: String, project: String?) {
        var location = Paths.absolute(path)
        var projectPath = explicitProject.map { Paths.absolute($0) }

        let fileExtension = location.split(separator: ".").last.map(String.init) ?? ""
        let isPackageManifest = Paths.lastComponent(location) == "Package.swift"
        if (["xcodeproj", "yml", "yaml"].contains(fileExtension) || isPackageManifest),
           FileManager.default.fileExists(atPath: location)
        {
            if projectPath == nil {
                projectPath = location
            }
            location = Paths.parent(location)
        }

        if let explicitProject, !explicitProject.hasPrefix("/"), let absolute = projectPath,
           !FileManager.default.fileExists(atPath: absolute)
        {
            let inRepo = Paths.join(location, explicitProject)
            if FileManager.default.fileExists(atPath: inRepo) {
                projectPath = inRepo
            }
        }
        return (location, projectPath)
    }
}
