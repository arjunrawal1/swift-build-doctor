import Foundation

/// One line from `xcodebuild -showBuildTimingSummary`.
public struct TimingSummaryEntry: Sendable, Equatable {
    public let taskType: String
    public let taskCount: Int
    public let seconds: Double

    public init(taskType: String, taskCount: Int, seconds: Double) {
        self.taskType = taskType
        self.taskCount = taskCount
        self.seconds = seconds
    }
}

/// One slow function-body or expression type-check warning emitted by Swift's
/// `-warn-long-function-bodies` or `-warn-long-expression-type-checking` frontend flags.
public struct TypeCheckWarning: Sendable, Equatable, Hashable {
    public enum Kind: String, Sendable, Equatable, Hashable {
        case functionBody = "function-body"
        case expression = "expression"
    }

    public let filePath: String
    public let line: Int
    public let column: Int
    public let durationMs: Double
    public let kind: Kind
    public let subject: String

    public init(
        filePath: String,
        line: Int,
        column: Int,
        durationMs: Double,
        kind: Kind,
        subject: String
    ) {
        self.filePath = filePath
        self.line = line
        self.column = column
        self.durationMs = durationMs
        self.kind = kind
        self.subject = subject
    }
}

/// One `Run script build phase '...' will be run during every build because ...` warning from `xcodebuild`.
public struct LogAlwaysRunScript: Sendable, Equatable, Hashable {
    public let name: String
    public let reason: String
    public let target: String?

    public init(name: String, reason: String, target: String? = nil) {
        self.name = name
        self.reason = reason
        self.target = target
    }
}

/// Wall-clock phase durations extracted from timestamped `xcodebuild` output.
public struct WallClockPhases: Sendable, Equatable {
    public let totalSeconds: Double?
    public let packageResolutionSeconds: Double?
    public let planningSeconds: Double?
    public let beforeFirstTaskSeconds: Double?
    public let taskPhaseSeconds: Double?

    public init(
        totalSeconds: Double? = nil,
        packageResolutionSeconds: Double? = nil,
        planningSeconds: Double? = nil,
        beforeFirstTaskSeconds: Double? = nil,
        taskPhaseSeconds: Double? = nil
    ) {
        self.totalSeconds = totalSeconds
        self.packageResolutionSeconds = packageResolutionSeconds
        self.planningSeconds = planningSeconds
        self.beforeFirstTaskSeconds = beforeFirstTaskSeconds
        self.taskPhaseSeconds = taskPhaseSeconds
    }
}

/// Structured result of parsing a plain-text `xcodebuild` log (local or CI).
public struct XcodeBuildLog: Sendable, Equatable {
    public let sourcePath: String?
    public let commandLine: String?
    public let commandLineFlags: Set<String>
    public let commandLineSettings: [String: String]
    public let buildSucceeded: Bool?
    public let hasTimestamps: Bool
    public let wall: WallClockPhases
    public let timingSummary: [TimingSummaryEntry]
    public let typeCheckWarnings: [TypeCheckWarning]
    public let sawTypeCheckFlags: Bool
    public let alwaysRunScripts: [LogAlwaysRunScript]
    public let compiledSwiftFilesByTarget: [String: Set<String>]
    public let compiledCFamilyFilesByTarget: [String: Set<String>]
    public let scriptExecutionCountsByName: [String: Int]
    public let parseWarnings: [String]

    public init(
        sourcePath: String? = nil,
        commandLine: String? = nil,
        commandLineFlags: Set<String> = [],
        commandLineSettings: [String: String] = [:],
        buildSucceeded: Bool? = nil,
        hasTimestamps: Bool = false,
        wall: WallClockPhases = WallClockPhases(),
        timingSummary: [TimingSummaryEntry] = [],
        typeCheckWarnings: [TypeCheckWarning] = [],
        sawTypeCheckFlags: Bool = false,
        alwaysRunScripts: [LogAlwaysRunScript] = [],
        compiledSwiftFilesByTarget: [String: Set<String>] = [:],
        compiledCFamilyFilesByTarget: [String: Set<String>] = [:],
        scriptExecutionCountsByName: [String: Int] = [:],
        parseWarnings: [String] = []
    ) {
        self.sourcePath = sourcePath
        self.commandLine = commandLine
        self.commandLineFlags = commandLineFlags
        self.commandLineSettings = commandLineSettings
        self.buildSucceeded = buildSucceeded
        self.hasTimestamps = hasTimestamps
        self.wall = wall
        self.timingSummary = timingSummary
        self.typeCheckWarnings = typeCheckWarnings
        self.sawTypeCheckFlags = sawTypeCheckFlags
        self.alwaysRunScripts = alwaysRunScripts
        self.compiledSwiftFilesByTarget = compiledSwiftFilesByTarget
        self.compiledCFamilyFilesByTarget = compiledCFamilyFilesByTarget
        self.scriptExecutionCountsByName = scriptExecutionCountsByName
        self.parseWarnings = parseWarnings
    }

    public var hasBuildTimingSummary: Bool {
        !timingSummary.isEmpty
    }

    /// `true` when the build log is empty or truncated (missing both a build completion marker
    /// and a Build Timing Summary), so it must not calibrate Build scores or upgrade basis to `log`.
    public var isTruncatedOrEmpty: Bool {
        buildSucceeded == nil && !hasBuildTimingSummary
    }

    /// Total task-seconds reported in `Build Timing Summary`.
    public var totalTaskSeconds: Double? {
        guard !timingSummary.isEmpty else { return nil }
        return timingSummary.reduce(0.0) { $0 + $1.seconds }
    }

    /// Swift compilation task-seconds from `Build Timing Summary`
    /// (`SwiftCompile`, `CompileSwift`, `SwiftDriver`, `SwiftEmitModule`, etc.).
    public var swiftCompileTaskSeconds: Double? {
        guard !timingSummary.isEmpty else { return nil }
        let swiftTaskTypes: Set<String> = [
            "SwiftCompile",
            "CompileSwift",
            "CompileSwiftSources",
            "SwiftDriver",
            "SwiftDriver Compilation",
            "SwiftDriver Compilation Requirements",
            "SwiftEmitModule",
            "SwiftMergeGeneratedHeaders",
        ]
        let sum = timingSummary
            .filter { swiftTaskTypes.contains($0.taskType) }
            .reduce(0.0) { $0 + $1.seconds }
        return sum > 0 ? sum : nil
    }

    /// `PhaseScriptExecution` timing summary entry if present.
    public var scriptPhaseSummary: TimingSummaryEntry? {
        timingSummary.first { $0.taskType == "PhaseScriptExecution" }
    }

    /// Measured average parallelism during the task phase (`totalTaskSeconds / taskPhaseSeconds`).
    public var measuredParallelism: Double? {
        guard let taskTotal = totalTaskSeconds, taskTotal > 0 else { return nil }
        guard let taskWall = wall.taskPhaseSeconds ?? wall.totalSeconds, taskWall > 0 else { return nil }
        return max(taskTotal / taskWall, 1.0)
    }

    /// Builds a `BuildCalibration` from this log plus optional incremental log and explicit CLI overrides.
    public func calibration(
        incrementalLog: XcodeBuildLog? = nil,
        coldSecondsOverride: Double? = nil,
        incrementalSecondsOverride: Double? = nil
    ) -> BuildCalibration {
        if isTruncatedOrEmpty {
            let incFallback = incrementalSecondsOverride
                ?? ((incrementalLog?.isTruncatedOrEmpty == false) ? incrementalLog?.wall.totalSeconds : nil)
            return BuildCalibration(
                coldSeconds: coldSecondsOverride,
                incrementalSeconds: incFallback
            )
        }
        let cold = coldSecondsOverride ?? wall.totalSeconds
        let incremental = incrementalSecondsOverride
            ?? ((incrementalLog?.isTruncatedOrEmpty == false) ? incrementalLog?.wall.totalSeconds : nil)
        let taskTotal = totalTaskSeconds
        let parallelism: Double?
        if let measured = measuredParallelism {
            parallelism = measured
        } else if let taskTotal, taskTotal > 0, let cold, cold > 0 {
            let taskWall = max(cold - (wall.beforeFirstTaskSeconds ?? 0), 1.0)
            parallelism = max(taskTotal / taskWall, 1.0)
        } else {
            parallelism = nil
        }
        let compileWall: Double?
        if let taskPhase = wall.taskPhaseSeconds, taskPhase > 0 {
            compileWall = taskPhase
        } else if let cold, cold > 0, let beforeFirst = wall.beforeFirstTaskSeconds, beforeFirst > 0, cold > beforeFirst {
            compileWall = cold - beforeFirst
        } else {
            compileWall = nil
        }
        return BuildCalibration(
            coldSeconds: cold,
            incrementalSeconds: incremental,
            taskSeconds: taskTotal,
            parallelism: parallelism,
            compileWallSeconds: compileWall
        )
    }
}
