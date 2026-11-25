import Foundation

/// Outcome of a single `xcodebuild` invocation executed by `swift-doctor measure`.
public struct MeasureBuildInvocationResult: Sendable, Equatable {
    public let exitCode: Int32
    public let timestampedOutput: String

    public init(exitCode: Int32, timestampedOutput: String) {
        self.exitCode = exitCode
        self.timestampedOutput = timestampedOutput
    }
}

/// Errors raised when `xcodebuild` fails during `swift-doctor measure`.
public enum MeasureExecutionError: Error, LocalizedError, Equatable, Sendable {
    case cleanBuildFailed(exitCode: Int32, tail: String)
    case incrementalBuildFailed(exitCode: Int32, tail: String)

    public var errorDescription: String? {
        switch self {
        case let .cleanBuildFailed(code, tail):
            let suffix = tail.isEmpty ? "" : "\n\(tail)"
            return "Clean xcodebuild failed with exit code \(code). Skipping incremental build and measurement report.\(suffix)"
        case let .incrementalBuildFailed(code, tail):
            let suffix = tail.isEmpty ? "" : "\n\(tail)"
            return "Incremental xcodebuild failed with exit code \(code). Aborting measurement report (touched file restored).\(suffix)"
        }
    }
}

/// Deterministic plan for `swift-doctor measure` clean + one-file-edit `xcodebuild` runs.
/// Lives in `DoctorCore` so command generation, execution error handling, and edit-target
/// selection are unit-testable on Linux and macOS.
public struct MeasurePlan: Sendable, Equatable {
    public let scheme: String
    public let configuration: String
    public let projectFlag: [String]
    public let derivedDataPath: String
    public let destination: String?
    public let clonedSourcePackagesDir: String?
    public let extraXcodebuildArguments: [String]
    public let thresholdMs: Int
    public let runIncremental: Bool
    /// Repository-relative path of the first-party Swift file selected for the deterministic one-file edit.
    public let editFileRelativePath: String?
    /// Absolute path of the file to touch for the incremental build.
    public let editFileAbsolutePath: String?

    public init(
        scheme: String,
        configuration: String,
        projectFlag: [String],
        derivedDataPath: String,
        destination: String?,
        clonedSourcePackagesDir: String? = nil,
        extraXcodebuildArguments: [String] = [],
        thresholdMs: Int,
        runIncremental: Bool,
        editFileRelativePath: String?,
        editFileAbsolutePath: String?
    ) {
        self.scheme = scheme
        self.configuration = configuration
        self.projectFlag = projectFlag
        self.derivedDataPath = derivedDataPath
        self.destination = destination
        self.clonedSourcePackagesDir = clonedSourcePackagesDir
        self.extraXcodebuildArguments = extraXcodebuildArguments
        self.thresholdMs = thresholdMs
        self.runIncremental = runIncremental
        self.editFileRelativePath = editFileRelativePath
        self.editFileAbsolutePath = editFileAbsolutePath
    }

    public var otherSwiftFlagsSetting: String {
        "OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -warn-long-function-bodies=\(thresholdMs) -Xfrontend -warn-long-expression-type-checking=\(thresholdMs)"
    }

    /// Arguments to pass to `xcodebuild` for the clean cold build.
    public var cleanBuildArguments: [String] {
        baseArguments(actions: ["clean", "build"])
    }

    /// Arguments to pass to `xcodebuild` for the incremental one-file-edit build.
    public var incrementalBuildArguments: [String] {
        baseArguments(actions: ["build"])
    }

    private func baseArguments(actions: [String]) -> [String] {
        var args = [String]()
        args.append(contentsOf: projectFlag)
        args.append(contentsOf: ["-scheme", scheme, "-configuration", configuration])
        if let destination, !destination.isEmpty {
            args.append(contentsOf: ["-destination", destination])
        }
        args.append(contentsOf: ["-derivedDataPath", derivedDataPath])
        if let cloned = clonedSourcePackagesDir, !cloned.isEmpty {
            args.append(contentsOf: ["-clonedSourcePackagesDirPath", cloned])
        }
        args.append("-showBuildTimingSummary")
        args.append(otherSwiftFlagsSetting)
        args.append(contentsOf: extraXcodebuildArguments)
        args.append(contentsOf: actions)
        return args
    }

    /// Executes the clean build and optional one-file-edit incremental build, failing fast on any
    /// non-zero `xcodebuild` exit status while guaranteeing the edited file is always restored.
    public static func execute(
        plan: MeasurePlan,
        onStage: ((String) -> Void)? = nil,
        runBuild: (_ arguments: [String]) throws -> MeasureBuildInvocationResult
    ) throws -> (coldLog: XcodeBuildLog, incrementalLog: XcodeBuildLog?) {
        onStage?("Running clean xcodebuild for scheme \"\(plan.scheme)\" (\(plan.configuration))...")
        let coldResult = try runBuild(plan.cleanBuildArguments)
        guard coldResult.exitCode == 0 else {
            throw MeasureExecutionError.cleanBuildFailed(
                exitCode: coldResult.exitCode,
                tail: extractFailureTail(from: coldResult.timestampedOutput)
            )
        }
        let coldLog = XcodeBuildLogParser.parse(text: coldResult.timestampedOutput, sourcePath: "measure:clean")
        if coldLog.buildSucceeded == false {
            throw MeasureExecutionError.cleanBuildFailed(
                exitCode: 1,
                tail: extractFailureTail(from: coldResult.timestampedOutput)
            )
        }

        var incrementalLog: XcodeBuildLog?
        if plan.runIncremental, let editPath = plan.editFileAbsolutePath {
            onStage?("Running incremental xcodebuild after touching \(plan.editFileRelativePath ?? editPath)...")
            let editURL = URL(fileURLWithPath: editPath)
            let originalData = try Data(contentsOf: editURL)
            defer {
                try? originalData.write(to: editURL, options: .atomic)
            }
            var touched = originalData
            touched.append(Data("\n// swift-doctor-measure-touch\n".utf8))
            try touched.write(to: editURL, options: .atomic)

            let incResult = try runBuild(plan.incrementalBuildArguments)
            guard incResult.exitCode == 0 else {
                throw MeasureExecutionError.incrementalBuildFailed(
                    exitCode: incResult.exitCode,
                    tail: extractFailureTail(from: incResult.timestampedOutput)
                )
            }
            let parsedInc = XcodeBuildLogParser.parse(text: incResult.timestampedOutput, sourcePath: "measure:incremental")
            if parsedInc.buildSucceeded == false {
                throw MeasureExecutionError.incrementalBuildFailed(
                    exitCode: 1,
                    tail: extractFailureTail(from: incResult.timestampedOutput)
                )
            }
            incrementalLog = parsedInc
        }

        return (coldLog, incrementalLog)
    }

    /// Extracts the most relevant failure lines (errors + final lines) from a failed `xcodebuild` log.
    public static func extractFailureTail(from logText: String, maxLines: Int = 20) -> String {
        let nonEmpty = logText
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return "" }

        let errorLines = nonEmpty.filter { line in
            line.contains("error:") || line.contains("** BUILD FAILED **") || line.contains("xcodebuild: error:")
        }
        let tailLines = Array(nonEmpty.suffix(maxLines))
        if errorLines.isEmpty {
            return tailLines.joined(separator: "\n")
        }
        var combined = [String]()
        for line in errorLines.prefix(10) where !combined.contains(line) {
            combined.append(line)
        }
        for line in tailLines.suffix(8) where !combined.contains(line) {
            combined.append(line)
        }
        return combined.joined(separator: "\n")
    }

    /// Shell-escaped printable command string for `--print`.
    public static func formatCommand(_ arguments: [String]) -> String {
        (["xcodebuild"] + arguments).map { shellQuote($0) }.joined(separator: " ")
    }

    /// Builds a deterministic `MeasurePlan` for the given model and scheme.
    public static func make(
        model: BuildModel,
        summary: ScopeSummary,
        derivedDataPath: String,
        destination: String? = nil,
        clonedSourcePackagesDir: String? = nil,
        extraXcodebuildArguments: [String] = [],
        thresholdMs: Int = 300,
        runIncremental: Bool = true,
        gitHistory: GitHistory? = nil
    ) -> MeasurePlan {
        let projectFlag: [String]
        if model.project.kind == .xcodeproj {
            projectFlag = ["-project", model.project.path]
        } else {
            // Look for a generated .xcodeproj sibling if one exists alongside project.yml.
            let siblingProj = Paths.join(model.root, "\(model.project.name).xcodeproj")
            if FileManager.default.fileExists(atPath: siblingProj) {
                projectFlag = ["-project", siblingProj]
            } else {
                projectFlag = []
            }
        }

        let editAbs = runIncremental ? chooseEditTarget(model: model, summary: summary, gitHistory: gitHistory) : nil
        let editRel = editAbs.map { Paths.relativePath($0, to: model.root) }

        return MeasurePlan(
            scheme: summary.scope.scheme.name,
            configuration: summary.scope.configuration,
            projectFlag: projectFlag,
            derivedDataPath: derivedDataPath,
            destination: destination,
            clonedSourcePackagesDir: clonedSourcePackagesDir,
            extraXcodebuildArguments: extraXcodebuildArguments,
            thresholdMs: thresholdMs,
            runIncremental: runIncremental,
            editFileRelativePath: editRel,
            editFileAbsolutePath: editAbs
        )
    }

    /// Selects the most frequently committed non-test, non-generated first-party Swift file
    /// in the last 6 months (falling back to the lexicographically first production Swift file).
    public static func chooseEditTarget(
        model: BuildModel,
        summary: ScopeSummary,
        gitHistory: GitHistory?
    ) -> String? {
        var candidatesByRel = [String: String]()

        for id in summary.scope.modules {
            guard let module = model.modules[id],
                  module.origin.isFirstParty,
                  module.kind != .tests
            else { continue }
            for source in module.sources where source.language == .swift {
                guard !GeneratedFileDetector.isGenerated(path: source.path) else { continue }
                let rel = Paths.relativePath(source.path, to: model.root)
                candidatesByRel[rel] = source.path
            }
        }

        guard !candidatesByRel.isEmpty else { return nil }

        if let history = gitHistory {
            var counts = [String: Int]()
            for commitFiles in history.commits {
                for file in Set(commitFiles) where candidatesByRel[file] != nil {
                    counts[file, default: 0] += 1
                }
            }
            if let best = counts.max(by: { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value < rhs.value }
                return lhs.key > rhs.key
            }) {
                return candidatesByRel[best.key]
            }
        }

        let firstRel = candidatesByRel.keys.sorted()[0]
        return candidatesByRel[firstRel]
    }

    private static func shellQuote(_ value: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-=:+@"))
        if !value.isEmpty && value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
