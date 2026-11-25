import ArgumentParser
import DoctorCore
import Foundation

struct MeasureCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "measure",
        abstract: "Run clean and one-file-edit xcodebuild builds on macOS to produce a measured Build score.",
        discussion: """
        Runs `xcodebuild` with `-showBuildTimingSummary` and Swift type-check timing flags,
        captures timestamped logs, and runs the full swift-doctor analysis in `measured` mode.
        Requires macOS with Xcode; on Linux, pass a captured CI log via `swift-doctor --build-log <path>`.

        Note: passing bare `--destination 'generic/platform=iOS Simulator'` compiles both `arm64`
        and `x86_64` simulator slices. Pass `--xcodebuild-arg ONLY_ACTIVE_ARCH=YES` (or target a
        single-architecture simulator destination) to measure single-architecture local builds.

        Examples:
          swift-doctor measure --scheme App --xcodebuild-arg ONLY_ACTIVE_ARCH=YES
          swift-doctor measure ./MyApp --scheme App --destination 'platform=iOS Simulator,name=iPhone 16' --xcodebuild-arg CODE_SIGNING_ALLOWED=NO
          swift-doctor measure ./MyApp --scheme App --cloned-source-packages-dir .spm --print
          swift-doctor measure ./MyApp --scheme App --no-incremental --json
        """
    )

    @Argument(help: "Repository directory, XcodeGen spec, or .xcodeproj path.")
    var path: String?

    @Option(name: .long, help: "Scheme to build and measure.")
    var scheme: String?

    @Option(name: .long, help: "Build configuration (default: Debug or doctor.config.json).")
    var configuration: String?

    @Option(name: .long, help: ArgumentHelp("Explicit XcodeGen spec or .xcodeproj path.", valueName: "path"))
    var project: String?

    @Option(name: .long, help: ArgumentHelp("Directory containing SwiftPM checkouts.", valueName: "dir"))
    var checkouts: String?

    @Option(name: .long, help: ArgumentHelp("Optional xcodebuild -destination value.", valueName: "destination"))
    var destination: String?

    @Option(name: .long, help: ArgumentHelp("DerivedData directory for the measured build (defaults to a fresh temporary directory).", valueName: "dir"))
    var derivedData: String?

    @Option(name: .long, help: ArgumentHelp("Directory for cloned SwiftPM source packages (forwarded as -clonedSourcePackagesDirPath).", valueName: "dir"))
    var clonedSourcePackagesDir: String?

    @Option(name: .long, help: ArgumentHelp("Additional raw argument forwarded to xcodebuild (repeatable, e.g. --xcodebuild-arg ONLY_ACTIVE_ARCH=YES --xcodebuild-arg CODE_SIGNING_ALLOWED=NO).", valueName: "arg"))
    var xcodebuildArg: [String] = []

    @Option(name: .long, help: ArgumentHelp("Type-check warning threshold in milliseconds (default: 300 or config).", valueName: "ms"))
    var thresholdMs: Int?

    @Flag(name: .long, help: "Skip the second one-file-edit incremental build.")
    var noIncremental = false

    @Flag(name: [.customLong("print"), .customLong("print-commands")], help: "Print the exact xcodebuild commands and selected edit file without running them.")
    var printCommands = false

    @Flag(name: .long, help: "Show every finding, full locations, fix steps, and finding IDs.")
    var verbose = false

    @Flag(name: .long, help: "Print only the numeric headline score (0-100) and exit 0.")
    var score = false

    @Flag(name: .long, help: "Emit one versioned camelCase JSON document to stdout.")
    var json = false

    @Option(name: .long, help: ArgumentHelp("Write the JSON report to a file.", valueName: "path"))
    var jsonOut: String?

    @Flag(name: .long, help: "Emit single-line compact JSON.")
    var jsonCompact = false

    @Option(name: .long, help: "Minimum severity that fails the run with exit code 1: error, warning, or none.")
    var blocking: BlockingLevel?

    @Option(name: .long, help: ArgumentHelp("Custom non-zero exit code when warnings are present without blocking errors.", valueName: "code"))
    var warningExitCode: Int?

    @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
    var color: Bool?

    func run() throws {
        let startTime = Date()
        let emitJSON = json || jsonCompact
        let targetPath = Paths.absolute(path ?? ".")

        do {
            #if !os(macOS)
            if !printCommands {
                throw DoctorError("`swift-doctor measure` requires macOS with xcodebuild. On Linux, pass a captured CI log instead: `swift-doctor --build-log <path>` (or pass `--print` to preview the commands).")
            }
            #endif

            let (rootDir, explicitProject) = AnalyzeCommand.resolveProjectLocation(path: targetPath, explicitProject: project)
            let config = try DoctorConfig.load(startingAt: rootDir)

            let effectiveConfigName = configuration ?? config.configuration ?? "Debug"
            let effectiveThreshold = thresholdMs ?? config.thresholds.slowTypeCheckMs
            let effectiveBlocking = blocking ?? config.blocking

            var loaderOptions = ModelLoader.Options(root: rootDir)
            loaderOptions.project = explicitProject
            loaderOptions.configuration = effectiveConfigName
            loaderOptions.checkouts = checkouts.map { Paths.absolute($0) }
            let model = try ModelLoader.load(loaderOptions)

            let chosenScheme: String
            if let scheme {
                chosenScheme = scheme
            } else if let firstConfigured = config.schemes?.first {
                chosenScheme = firstConfigured
            } else if model.schemeNames.count == 1 {
                chosenScheme = model.schemeNames[0]
            } else {
                throw DoctorError("Choose one scheme with --scheme. Available: \(model.schemeNames.joined(separator: ", ")).")
            }

            let scope = try model.scope(scheme: chosenScheme, configuration: effectiveConfigName)
            let summary = ScopeSummary(model: model, scope: scope)
            let gitHistory = GitHistory.load(root: model.root)

            let tempDerived = derivedData.map { Paths.absolute($0) }
                ?? FileManager.default.temporaryDirectory
                    .appendingPathComponent("swift-doctor-measure-\(UUID().uuidString)")
                    .path

            let plan = MeasurePlan.make(
                model: model,
                summary: summary,
                derivedDataPath: tempDerived,
                destination: destination,
                clonedSourcePackagesDir: clonedSourcePackagesDir.map { Paths.absolute($0) },
                extraXcodebuildArguments: xcodebuildArg,
                thresholdMs: effectiveThreshold,
                runIncremental: !noIncremental,
                gitHistory: gitHistory
            )

            if printCommands {
                if emitJSON {
                    let doc: JSONValue = .object([
                        ("scheme", .string(plan.scheme)),
                        ("configuration", .string(plan.configuration)),
                        ("derivedDataPath", .string(plan.derivedDataPath)),
                        ("cleanCommand", .string(MeasurePlan.formatCommand(plan.cleanBuildArguments))),
                        ("incrementalCommand", plan.runIncremental ? .string(MeasurePlan.formatCommand(plan.incrementalBuildArguments)) : .null),
                        ("editFile", .optional(plan.editFileRelativePath)),
                    ])
                    print(doc.serialized(compact: jsonCompact), terminator: "")
                } else {
                    print("Clean build:")
                    print("  \(MeasurePlan.formatCommand(plan.cleanBuildArguments))")
                    if plan.runIncremental {
                        print("")
                        print("Incremental one-file-edit build:")
                        if let rel = plan.editFileRelativePath {
                            print("  Edit target: \(rel)")
                        }
                        print("  \(MeasurePlan.formatCommand(plan.incrementalBuildArguments))")
                    }
                }
                return
            }

            guard let xcodebuild = findXcodebuild() else {
                throw DoctorError("xcodebuild was not found on PATH. Install Xcode Command Line Tools to run `swift-doctor measure`.")
            }

            let ownsDerivedData = (derivedData == nil)
            defer {
                if ownsDerivedData {
                    try? FileManager.default.removeItem(atPath: tempDerived)
                }
            }

            let (coldLog, incrementalLog) = try MeasurePlan.execute(
                plan: plan,
                onStage: { message in
                    if !emitJSON && !score {
                        var stderrStream = StandardError()
                        print(message, to: &stderrStream)
                    }
                },
                runBuild: { args in
                    try runTimestampedXcodebuild(
                        executable: xcodebuild,
                        arguments: args,
                        workingDirectory: model.root
                    )
                }
            )

            let calibration = coldLog.calibration(incrementalLog: incrementalLog)
            let engine = AnalysisEngine(registry: .default)
            let elapsedBefore = max(Int(Date().timeIntervalSince(startTime) * 1000.0), 1)
            let report = try engine.analyze(
                model: model,
                schemes: [plan.scheme],
                configuration: effectiveConfigName,
                config: config,
                options: AnalysisEngine.Options(
                    includeWarnings: config.warnings,
                    basis: .measured,
                    calibration: calibration,
                    buildLog: coldLog,
                    incrementalLog: incrementalLog,
                    mode: "full",
                    gitHistory: gitHistory,
                    elapsedMilliseconds: elapsedBefore
                )
            )

            let includeAccepted = config.surfaces.cli.includeAccepted ?? false
            if let jsonOut {
                let outputPath = Paths.absolute(jsonOut)
                let content = JSONReport.render(report, includeAccepted: includeAccepted, compact: jsonCompact)
                try content.write(toFile: outputPath, atomically: true, encoding: String.Encoding.utf8)
            }

            if score {
                guard let value = report.summary.score else {
                    let omitted = report.schemes.compactMap { $0.scoreOmittedReason }.first ?? "score omitted"
                    throw DoctorError(omitted)
                }
                print(value)
                return
            }

            if emitJSON {
                print(JSONReport.render(report, includeAccepted: includeAccepted, compact: jsonCompact), terminator: "")
            } else {
                let useColor = resolveColor(override: color)
                let maxFindings = config.surfaces.cli.maxFindings ?? 3
                let rendered = TerminalReport.render(
                    report,
                    options: TerminalReport.Options(
                        verbose: verbose || config.verbose,
                        maxFindings: maxFindings,
                        includeAccepted: includeAccepted,
                        color: useColor
                    )
                )
                print(rendered, terminator: "")
            }

            let code = report.exitCode(blocking: effectiveBlocking, warningExitCode: warningExitCode)
            if code != 0 {
                throw ExitCode(code)
            }
        } catch let exit as ExitCode {
            throw exit
        } catch let error as MeasureExecutionError {
            try emitFailure(code: "measure_build_failed", message: error.localizedDescription, directory: targetPath, startTime: startTime, emitJSON: emitJSON, compact: jsonCompact, exitCode: 2)
        } catch let error as DoctorError {
            try emitFailure(code: "doctor_error", message: error.message, directory: targetPath, startTime: startTime, emitJSON: emitJSON, compact: jsonCompact)
        } catch let error as ConfigError {
            try emitFailure(code: "config_error", message: error.localizedDescription, directory: targetPath, startTime: startTime, emitJSON: emitJSON, compact: jsonCompact)
        } catch {
            try emitFailure(code: "internal_error", message: error.localizedDescription, directory: targetPath, startTime: startTime, emitJSON: emitJSON, compact: jsonCompact)
        }
    }

    private func findXcodebuild() -> String? {
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/xcodebuild") {
            return "/usr/bin/xcodebuild"
        }
        let pathValue = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in pathValue.split(separator: ":") {
            let candidate = "\(dir)/xcodebuild"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Runs `xcodebuild` and prefixes every output line with an ISO-8601 UTC timestamp
    /// so `XcodeBuildLogParser` captures exact wall-clock phase timings on local macOS builds.
    private func runTimestampedXcodebuild(
        executable: String,
        arguments: [String],
        workingDirectory: String
    ) throws -> MeasureBuildInvocationResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        final class LineCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var buffer = Data()
            private var lines = [String]()
            private let formatter: ISO8601DateFormatter

            init(commandLine: String) {
                let f = ISO8601DateFormatter()
                f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                self.formatter = f
                self.lines.append("\(f.string(from: Date())) \(commandLine)")
            }

            func append(_ chunk: Data) {
                lock.lock()
                defer { lock.unlock() }
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let lineData = buffer[..<newline]
                    let text = String(decoding: lineData, as: UTF8.self)
                    lines.append("\(formatter.string(from: Date())) \(text)")
                    buffer.removeSubrange(...newline)
                }
            }

            func finish() -> String {
                lock.lock()
                defer { lock.unlock() }
                if !buffer.isEmpty {
                    let text = String(decoding: buffer, as: UTF8.self)
                    lines.append("\(formatter.string(from: Date())) \(text)")
                    buffer.removeAll()
                }
                return lines.joined(separator: "\n") + "\n"
            }
        }

        let cmdSummary = ([executable] + arguments).joined(separator: " ")
        let collector = LineCollector(commandLine: cmdSummary)
        let readHandle = pipe.fileHandleForReading
        readHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty {
                collector.append(data)
            }
        }

        try process.run()
        process.waitUntilExit()
        readHandle.readabilityHandler = nil
        let remaining = readHandle.readDataToEndOfFile()
        if !remaining.isEmpty {
            collector.append(remaining)
        }
        return MeasureBuildInvocationResult(
            exitCode: process.terminationStatus,
            timestampedOutput: collector.finish()
        )
    }

    private func resolveColor(override: Bool?) -> Bool {
        if let override { return override }
        let env = ProcessInfo.processInfo.environment
        if let noColor = env["NO_COLOR"], !noColor.isEmpty {
            return false
        }
        return isatty(STDOUT_FILENO) == 1
    }

    private func emitFailure(
        code: String,
        message: String,
        directory: String,
        startTime: Date,
        emitJSON: Bool,
        compact: Bool,
        exitCode: Int32 = 1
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
        throw ExitCode(exitCode)
    }
}
