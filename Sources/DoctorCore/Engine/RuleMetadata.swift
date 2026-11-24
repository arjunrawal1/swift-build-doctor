import Foundation

/// Severity of an emitted finding.
public enum Severity: String, CaseIterable, Hashable, Comparable, Sendable {
    case error
    case warn

    public static func < (lhs: Severity, rhs: Severity) -> Bool {
        // Errors rank before warnings.
        lhs == .error && rhs == .warn
    }
}

/// Configured state of a rule or category in `doctor.config.json`.
public enum RuleSetting: String, CaseIterable, Hashable, Sendable {
    case off
    case warn
    case error

    public var severity: Severity? {
        switch self {
        case .off: return nil
        case .warn: return .warn
        case .error: return .error
        }
    }
}

/// Confidence that a finding is accurate and its remediation applies.
public enum Confidence: String, CaseIterable, Hashable, Sendable {
    case high
    case medium
    case low

    /// Weight applied in the local 0–100 score formula.
    public var scoreFactor: Double {
        switch self {
        case .high: return 1.0
        case .medium: return 0.5
        case .low: return 0.0
        }
    }
}

/// Inputs a rule requires to run; used to populate `skippedChecks` when an input is absent.
public enum RuleNeed: String, CaseIterable, Hashable, Sendable {
    case projectModel = "project-model"
    case sourceAST = "source-ast"
    case plist
    case assets
    case log
    case measure
    case git
}

/// Whether a rule analyzes an entire scheme or individual Swift files.
public enum ScopeSupport: String, CaseIterable, Hashable, Sendable {
    case wholeScheme = "whole-scheme"
    case fileLevel = "file-level"
}

/// Classification of the file or artifact a finding belongs to.
public enum FileContext: String, CaseIterable, Hashable, Sendable {
    case production
    case test
    case preview
    case generated
    case project
}

/// Lifecycle state of a rule ID so retired IDs continue resolving cleanly in older configs.
public enum RuleLifecycle: String, CaseIterable, Hashable, Sendable {
    case active
    case retired
}

/// What measurements the Build pillar had available for a run.
public enum BuildBasis: String, CaseIterable, Hashable, Sendable {
    case `static`
    case log
    case measured
}

/// Severity threshold at which findings fail a CI run with exit code 1.
public enum BlockingLevel: String, CaseIterable, Hashable, Sendable {
    case error
    case warning
    case none

    public func blocks(_ severity: Severity) -> Bool {
        switch self {
        case .error: return severity == .error
        case .warning: return true
        case .none: return false
        }
    }
}

/// Declared static metadata for one diagnostic rule.
public struct RuleMetadata: Sendable, Hashable {
    public static let docsBaseURL = "https://arjunrawal1.github.io/swift-doctor/docs/rules"

    public let id: String
    public let title: String
    public let category: Pillar
    public let defaultSeverity: Severity
    public let defaultEnabled: Bool
    public let tags: [String]
    public let needs: [RuleNeed]
    public let scopeSupport: ScopeSupport
    public let confidence: Confidence
    public let scored: Bool
    public let fixKinds: [String]
    public let recommendation: String
    public let explanation: String
    public let since: String
    public let lifecycle: RuleLifecycle
    public let docs: String

    public init(
        id: String,
        title: String,
        category: Pillar,
        defaultSeverity: Severity,
        defaultEnabled: Bool = true,
        tags: [String],
        needs: [RuleNeed],
        scopeSupport: ScopeSupport,
        confidence: Confidence,
        scored: Bool,
        fixKinds: [String],
        recommendation: String,
        explanation: String,
        since: String = "0.1.0",
        lifecycle: RuleLifecycle = .active,
        docs: String? = nil
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.defaultSeverity = defaultSeverity
        self.defaultEnabled = defaultEnabled
        self.tags = tags
        self.needs = needs
        self.scopeSupport = scopeSupport
        self.confidence = confidence
        self.scored = scored
        self.fixKinds = fixKinds
        self.recommendation = recommendation
        self.explanation = explanation
        self.since = since
        self.lifecycle = lifecycle
        self.docs = docs ?? "\(Self.docsBaseURL)/\(id)"
    }
}

/// Explains why a rule or pillar check did not run during a scan.
public struct SkippedCheck: Sendable, Hashable {
    public let rule: String
    public let reason: String

    public init(rule: String, reason: String) {
        self.rule = rule
        self.reason = reason
    }
}

/// Optional build timing calibration supplied via `--cold-seconds`, `--incremental-seconds`,
/// or (in M3) a parsed `xcodebuild` text log.
public struct BuildCalibration: Sendable, Equatable {
    public let coldSeconds: Double?
    public let incrementalSeconds: Double?
    public let taskSeconds: Double?
    public let parallelism: Double?
    /// Wall-clock seconds spent in compilation/build tasks (excluding serial package resolution / planning startup).
    public let compileWallSeconds: Double?

    public init(
        coldSeconds: Double? = nil,
        incrementalSeconds: Double? = nil,
        taskSeconds: Double? = nil,
        parallelism: Double? = nil,
        compileWallSeconds: Double? = nil
    ) {
        self.coldSeconds = coldSeconds
        self.incrementalSeconds = incrementalSeconds
        self.taskSeconds = taskSeconds
        self.parallelism = parallelism
        self.compileWallSeconds = compileWallSeconds
    }

    public var isEmpty: Bool {
        coldSeconds == nil && incrementalSeconds == nil && taskSeconds == nil && parallelism == nil && compileWallSeconds == nil
    }
}

/// Everything a rule needs to evaluate one scheme.
public struct RuleContext: Sendable {
    public let model: BuildModel
    public let summary: ScopeSummary
    public let config: DoctorConfig
    public let calibration: BuildCalibration
    public let buildLog: XcodeBuildLog?
    public let incrementalLog: XcodeBuildLog?
    public let gitHistory: GitHistory?
    public let online: Bool
    public let environment: [String: String]
    /// Precomputed single-pass Swift source/AST analysis for the scheme, when run through `AnalysisEngine`.
    public let sourceAnalysis: SourceAnalysisResult?

    public init(
        model: BuildModel,
        summary: ScopeSummary,
        config: DoctorConfig,
        calibration: BuildCalibration = BuildCalibration(),
        buildLog: XcodeBuildLog? = nil,
        incrementalLog: XcodeBuildLog? = nil,
        gitHistory: GitHistory? = nil,
        online: Bool = false,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        sourceAnalysis: SourceAnalysisResult? = nil
    ) {
        self.model = model
        self.summary = summary
        self.config = config
        self.calibration = calibration
        self.buildLog = buildLog
        self.incrementalLog = incrementalLog
        self.gitHistory = gitHistory
        self.online = online
        self.environment = environment
        self.sourceAnalysis = sourceAnalysis
    }
}

/// Result returned by running a single rule.
public struct RuleOutput: Sendable {
    public let findings: [Finding]
    public let skippedReason: String?

    public init(findings: [Finding] = [], skippedReason: String? = nil) {
        self.findings = findings
        self.skippedReason = skippedReason
    }

    public static func skipped(_ reason: String) -> RuleOutput {
        RuleOutput(findings: [], skippedReason: reason)
    }
}

/// A diagnostic rule registered in `RuleRegistry`.
public protocol Rule: Sendable {
    var metadata: RuleMetadata { get }
    func run(context: RuleContext) -> RuleOutput
}
