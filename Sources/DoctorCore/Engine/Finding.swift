import Foundation

/// Where removed build work sits in the build schedule.
public enum WorkPosition: String, Sendable, Hashable {
    case serial
    case parallel
}

/// Estimated wall-clock saving range in seconds.
public struct WallClockRange: Sendable, Equatable {
    public let low: Double
    public let high: Double

    public init(low: Double, high: Double) {
        self.low = low
        self.high = high
    }
}

/// Cold-build cost estimate for a Build pillar finding.
public struct ColdCost: Sendable, Equatable {
    public let workShare: Double?
    public let taskSeconds: Double?
    public let wallSeconds: WallClockRange?
    public let basis: String?
    public let note: String?

    public init(
        workShare: Double? = nil,
        taskSeconds: Double? = nil,
        wallSeconds: WallClockRange? = nil,
        basis: String? = nil,
        note: String? = nil
    ) {
        self.workShare = workShare
        self.taskSeconds = taskSeconds
        self.wallSeconds = wallSeconds
        self.basis = basis
        self.note = note
    }
}

/// Incremental-build cost estimate for a Build pillar finding.
public struct IncrementalCost: Sendable, Equatable {
    public let workShare: Double?
    public let taskSeconds: Double?
    public let downstreamShare: Double?
    public let note: String?

    public init(
        workShare: Double? = nil,
        taskSeconds: Double? = nil,
        downstreamShare: Double? = nil,
        note: String? = nil
    ) {
        self.workShare = workShare
        self.taskSeconds = taskSeconds
        self.downstreamShare = downstreamShare
        self.note = note
    }
}

/// Cold and incremental cost details carried by Build pillar findings.
public struct FindingCost: Sendable, Equatable {
    public let cold: ColdCost?
    public let incremental: IncrementalCost?

    public init(cold: ColdCost? = nil, incremental: IncrementalCost? = nil) {
        self.cold = cold
        self.incremental = incremental
    }
}

/// Raw inputs a Build rule provides to the local scorer.
public struct FindingScoringInput: Sendable, Equatable {
    /// Share of total compiled Swift compile work removed (0.0...1.0), before confidence factor.
    public let coldWorkShare: Double
    /// Known cold wall-clock seconds removed (for log/measured bases).
    public let coldSeconds: Double?
    /// Known incremental wall-clock seconds removed (for log/measured bases).
    public let incrementalSeconds: Double?
    public let position: WorkPosition
    public let confidenceFactor: Double

    public init(
        coldWorkShare: Double,
        coldSeconds: Double? = nil,
        incrementalSeconds: Double? = nil,
        position: WorkPosition = .parallel,
        confidenceFactor: Double = 1.0
    ) {
        self.coldWorkShare = coldWorkShare
        self.coldSeconds = coldSeconds
        self.incrementalSeconds = incrementalSeconds
        self.position = position
        self.confidenceFactor = confidenceFactor
    }
}

/// Computed score impact attached to a scored finding by `HealthScorer`.
public struct FindingScoreImpact: Sendable, Equatable {
    /// Points subtracted from the finding's own pillar (0...100 scale).
    public let pillarPoints: Double
    /// Points subtracted from the weighted headline score.
    public let headlinePoints: Double
    /// Expected cold wall-clock seconds saved (when calibrated or measured).
    public let coldSeconds: Double?
    /// Expected incremental wall-clock seconds saved (when measured).
    public let incrementalSeconds: Double?
    /// Schedule position for Build findings (`serial` or `parallel`).
    public let position: WorkPosition?
    public let confidenceFactor: Double

    public init(
        pillarPoints: Double,
        headlinePoints: Double,
        coldSeconds: Double? = nil,
        incrementalSeconds: Double? = nil,
        position: WorkPosition? = nil,
        confidenceFactor: Double
    ) {
        self.pillarPoints = pillarPoints
        self.headlinePoints = headlinePoints
        self.coldSeconds = coldSeconds
        self.incrementalSeconds = incrementalSeconds
        self.position = position
        self.confidenceFactor = confidenceFactor
    }
}

/// Structured remediation guidance for engineers and coding agents.
public struct FindingFix: Sendable, Equatable {
    public let kind: String
    public let summary: String
    public let steps: [String]

    public init(kind: String, summary: String, steps: [String] = []) {
        self.kind = kind
        self.summary = summary
        self.steps = steps
    }
}

/// One diagnostic finding emitted by any pillar rule.
public struct Finding: Sendable, Equatable {
    public let id: String
    public let fingerprint: String
    public let plugin: String
    public let rule: String
    public var severity: Severity
    public let category: Pillar
    public let tags: [String]
    public let scopeKind: ScopeSupport
    public let fileContext: FileContext
    public let filePath: String?
    public let line: Int?
    public let column: Int?
    public let endLine: Int?
    /// Target or module name associated with this finding, used for `ignore.targets`.
    public let target: String?
    public let title: String
    public let message: String
    public let help: String
    public let confidence: Confidence
    public let evidence: JSONValue?
    public let cost: FindingCost?
    public let scoringInput: FindingScoringInput?
    public var scoreImpact: FindingScoreImpact?
    public let notScoredReason: String?
    public let fix: FindingFix
    public let docs: String
    public let locations: [String]
    /// Total number of affected locations when `locations` is truncated for display.
    public let totalLocationCount: Int?

    public init(
        id: String,
        fingerprint: String? = nil,
        plugin: String = "swift-doctor",
        rule: String,
        severity: Severity,
        category: Pillar,
        tags: [String],
        scopeKind: ScopeSupport,
        fileContext: FileContext,
        filePath: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        endLine: Int? = nil,
        target: String? = nil,
        title: String,
        message: String,
        help: String,
        confidence: Confidence,
        evidence: JSONValue? = nil,
        cost: FindingCost? = nil,
        scoringInput: FindingScoringInput? = nil,
        scoreImpact: FindingScoreImpact? = nil,
        notScoredReason: String? = nil,
        fix: FindingFix,
        docs: String? = nil,
        locations: [String] = [],
        totalLocationCount: Int? = nil
    ) {
        self.id = id
        self.fingerprint = fingerprint ?? String(SHA256.hexDigest(of: "\(rule)\n\(id)").prefix(16))
        self.plugin = plugin
        self.rule = rule
        self.severity = severity
        self.category = category
        self.tags = tags
        self.scopeKind = scopeKind
        self.fileContext = fileContext
        self.filePath = filePath
        self.line = line
        self.column = column
        self.endLine = endLine
        self.target = target
        self.title = title
        self.message = message
        self.help = help
        self.confidence = confidence
        self.evidence = evidence
        self.cost = cost
        self.scoringInput = scoringInput
        self.scoreImpact = scoreImpact
        self.notScoredReason = notScoredReason
        self.fix = fix
        self.docs = docs ?? "\(RuleMetadata.docsBaseURL)/\(rule)"
        self.locations = locations
        self.totalLocationCount = totalLocationCount
    }

    public var isScored: Bool {
        scoreImpact != nil
    }
}

enum FindingID {
    /// Produces a stable, URL-safe slug for a whole-scheme finding suffix.
    static func slug(_ value: String) -> String {
        var result = ""
        var previousDash = false
        for scalar in value.lowercased().unicodeScalars {
            if (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") {
                result.unicodeScalars.append(scalar)
                previousDash = false
            } else if !previousDash && !result.isEmpty {
                result.append("-")
                previousDash = true
            }
        }
        while result.hasSuffix("-") {
            result.removeLast()
        }
        return result.isEmpty ? "item" : result
    }
}
