import Foundation

/// Human-readable terminal report renderer following the locked section order and ANSI styling rules.
public enum TerminalReport {
    public struct Options: Sendable {
        public var verbose: Bool
        public var maxFindings: Int
        public var includeAccepted: Bool
        public var color: Bool
        public var isCodingAgent: Bool

        public init(
            verbose: Bool = false,
            maxFindings: Int = 3,
            includeAccepted: Bool = false,
            color: Bool = false,
            isCodingAgent: Bool = TerminalReport.detectCodingAgent()
        ) {
            self.verbose = verbose
            self.maxFindings = maxFindings
            self.includeAccepted = includeAccepted
            self.color = color
            self.isCodingAgent = isCodingAgent
        }
    }

    private struct Style {
        let enabled: Bool

        func bold(_ text: String) -> String { enabled ? "\u{001B}[1m\(text)\u{001B}[0m" : text }
        func dim(_ text: String) -> String { enabled ? "\u{001B}[2m\(text)\u{001B}[0m" : text }
        func red(_ text: String) -> String { enabled ? "\u{001B}[31m\(text)\u{001B}[0m" : text }
        func yellow(_ text: String) -> String { enabled ? "\u{001B}[33m\(text)\u{001B}[0m" : text }
        func green(_ text: String) -> String { enabled ? "\u{001B}[32m\(text)\u{001B}[0m" : text }
        func cyan(_ text: String) -> String { enabled ? "\u{001B}[36m\(text)\u{001B}[0m" : text }

        func scoreColor(_ label: ScoreLabel, text: String) -> String {
            switch label {
            case .good: return green(text)
            case .fair: return yellow(text)
            case .poor: return red(text)
            }
        }
    }

    public static func detectCodingAgent(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        let keys = ["CLAUDECODE", "CURSOR_AGENT", "CODEX_CI", "AIDER", "WINDSURF_AGENT"]
        return keys.contains { key in
            guard let val = environment[key] else { return false }
            return !val.isEmpty && val != "0" && val.lowercased() != "false"
        }
    }

    public static func render(_ report: AnalysisReport, options: Options = Options()) -> String {
        let style = Style(enabled: options.color)
        var lines = [String]()

        // 1. Optional concise Agent guidance block when running inside a coding agent.
        if options.isCodingAgent {
            lines.append(style.dim("Agent guidance: fix highest-impact scored errors first; run `swift-doctor why <id>` for full evidence and `swift-doctor --json` for structured output."))
            lines.append("")
        }

        // 2. Scan summary line.
        let elapsedSec = Double(report.elapsedMilliseconds) / 1000.0
        if let diffCount = report.scannedSwiftFileCount {
            lines.append(
                "\(style.green("✔")) Scanned \(formatCount(diffCount)) changed Swift \(diffCount == 1 ? "file" : "files") (scope: \(report.mode)) in \(String(format: "%.1fs", elapsedSec))"
            )
        } else {
            let totalFiles = report.schemes.map(\.summary.uniqueSwiftFiles).max() ?? 0
            let totalSwiftLines = report.schemes.map(\.summary.totals.swiftLines).max() ?? 0
            let totalModules = report.schemes.map(\.summary.modules.count).max() ?? 0
            lines.append(
                "\(style.green("✔")) Scanned \(formatCount(totalFiles)) Swift \(totalFiles == 1 ? "file" : "files") (\(formatCompactLines(totalSwiftLines)) lines, \(formatCount(totalModules)) \(totalModules == 1 ? "module" : "modules")) in \(String(format: "%.1fs", elapsedSec))"
            )
        }
        lines.append("")

        // 3. Per-scheme header, Score, pillar breakdown, and top-fix projection.
        for (index, scheme) in report.schemes.enumerated() {
            if index > 0 { lines.append("") }
            if let score = scheme.score, options.color && !options.isCodingAgent {
                lines.append(contentsOf: renderScoreCard(
                    projectName: report.projectName,
                    scheme: scheme,
                    score: score,
                    style: style
                ))
            } else {
                lines.append(style.bold("Swift Doctor — \(report.projectName) (scheme \"\(scheme.scheme)\", \(scheme.configuration))"))

                if let score = scheme.score {
                    let scoreText = "\(score.value) / 100 \(score.label.rawValue)"
                    lines.append("Score: \(style.scoreColor(score.label, text: style.bold(scoreText)))")

                    let pillarParts = formatPillarParts(score: score)
                    if !pillarParts.isEmpty {
                        lines.append("  \(pillarParts.joined(separator: " · "))")
                    }
                    if let timingSummary = formatTimingSummary(calibration: scheme.calibration) {
                        lines.append(style.dim("  Build timing: \(timingSummary)"))
                    }
                    if let projected = score.projected {
                        let count = projected.after.count
                        let label = count == 1 ? "Top fix" : "Top \(count) fixes"
                        lines.append("  \(label) would bring the score to \(projected.value).")
                    }
                    if score.acceptedPoints > 0 {
                        lines.append(style.dim("  Accepted findings hold \(String(format: "%.1f", score.acceptedPoints)) headline pts."))
                    }
                    for warning in score.warnings {
                        lines.append("  \(style.yellow("Note:")) \(warning)")
                    }
                } else if let reason = scheme.scoreOmittedReason {
                    lines.append("Score: \(style.dim("omitted (\(reason))"))")
                }
            }
        }

        lines.append("")

        // 4. Issue count and per-pillar error/warning tally.
        let visibleAll = options.includeAccepted
            ? report.diagnostics
            : report.diagnostics.filter { !$0.accepted }

        if visibleAll.isEmpty {
            lines.append(style.green("0 issues found."))
        } else {
            let total = report.summary.totalDiagnosticCount
            let scored = report.summary.scoredCount
            let notScored = report.summary.notScoredCount
            let acceptedSuffix = report.summary.acceptedCount > 0 ? ", \(report.summary.acceptedCount) accepted" : ""
            lines.append(style.bold("\(total) \(total == 1 ? "issue" : "issues") (\(scored) scored, \(notScored) not scored\(acceptedSuffix))"))

            for pillar in Pillar.allCases {
                guard let counts = report.summary.byCategory[pillar] else { continue }
                var parts = [String]()
                if counts.errors > 0 {
                    parts.append("\(counts.errors) \(counts.errors == 1 ? "error" : "errors")")
                }
                if counts.warnings > 0 {
                    parts.append("\(counts.warnings) \(counts.warnings == 1 ? "warning" : "warnings")")
                }
                if !parts.isEmpty {
                    lines.append("\(pillar.rawValue): \(parts.joined(separator: ", "))")
                }
            }

            // 5. Findings worst-first (top maxFindings by default; all with --verbose).
            let displayed = options.verbose ? visibleAll : Array(visibleAll.prefix(options.maxFindings))
            for item in displayed {
                lines.append("")
                let f = item.finding
                let symbol = f.severity == .error ? style.red("✖") : style.yellow("⚠")
                let acceptedTag = item.accepted ? style.dim(" [accepted]") : ""
                let schemePrefix = report.schemes.count > 1 ? style.dim("[\(item.scheme)] ") : ""
                lines.append("\(symbol) \(schemePrefix)\(style.bold(f.title))\(acceptedTag)")

                // Metadata + score line.
                var metaParts = [f.rule]
                if let impact = f.scoreImpact {
                    metaParts.append("-\(String(format: "%.1f", impact.headlinePoints)) headline pts")
                    var saveParts = [String]()
                    if let c = impact.coldSeconds, c > 0 {
                        let isUpTo = (f.cost?.cold?.wallSeconds?.low ?? 1.0) == 0.0
                        if isUpTo {
                            saveParts.append("up to \(String(format: "%.1f", c)) s cold")
                        } else {
                            saveParts.append("\(String(format: "%.1f", c)) s cold")
                        }
                    }
                    if let inc = impact.incrementalSeconds, inc > 0 {
                        saveParts.append("\(String(format: "%.1f", inc)) s incremental")
                    }
                    if !saveParts.isEmpty {
                        metaParts.append("saves \(saveParts.joined(separator: ", "))")
                    }
                } else if let reason = f.notScoredReason {
                    metaParts.append("not scored (\(reason))")
                }
                lines.append("  \(style.dim(metaParts.joined(separator: " · ")))")
                lines.append("  \(f.message)")

                if !f.locations.isEmpty {
                    let locLimit = options.verbose ? 10 : 3
                    let shownCount = min(f.locations.count, locLimit)
                    for loc in f.locations.prefix(locLimit) {
                        lines.append("  \(style.dim(loc))")
                    }
                    let totalLocations = max(f.totalLocationCount ?? f.locations.count, f.locations.count)
                    if totalLocations > shownCount {
                        lines.append("  \(style.dim("… and \(totalLocations - shownCount) more"))")
                    }
                }
                lines.append("  \(style.cyan("Fix:")) \(f.fix.summary)")
                if options.verbose, !f.fix.steps.isEmpty {
                    for (idx, step) in f.fix.steps.enumerated() {
                        lines.append("    \(idx + 1). \(step)")
                    }
                }
                if options.verbose {
                    lines.append("  \(style.dim("ID: \(f.id)"))")
                }
            }

            if !options.verbose && visibleAll.count > displayed.count {
                let hidden = visibleAll.count - displayed.count
                lines.append("")
                lines.append(style.dim("… and \(hidden) more \(hidden == 1 ? "issue" : "issues") (pass --verbose to show all)."))
            }
        }

        // 6. Skipped checks if incomplete.
        if !report.skippedChecks.isEmpty {
            lines.append("")
            lines.append(style.dim("Skipped checks (\(report.skippedChecks.count)):"))
            for skipped in report.skippedChecks {
                lines.append(style.dim("  - \(skipped.rule): \(skipped.reason)"))
            }
        }

        // 7. Separator + links & next commands.
        lines.append("")
        lines.append(style.dim("────────────────────────────────────────────────────────────"))
        var nextCommands = [String]()
        if !options.verbose && visibleAll.count > options.maxFindings {
            nextCommands.append("swift-doctor --verbose")
        }
        if visibleAll.first != nil {
            nextCommands.append("swift-doctor why 1")
        }
        nextCommands.append("swift-doctor rules list")
        nextCommands.append("swift-doctor --json")
        lines.append(style.dim("Next: \(nextCommands.joined(separator: "  ·  "))"))

        return lines.joined(separator: "\n") + "\n"
    }

    private static func doctorFace(for label: ScoreLabel) -> (eyes: String, mouth: String) {
        switch label {
        case .good: return ("◠ ◠", " ▽ ")
        case .fair: return ("• •", " ─ ")
        case .poor: return ("x x", " ▽ ")
        }
    }

    private static func formatPillarParts(score: HealthScore) -> [String] {
        Pillar.allCases.compactMap { pillar in
            guard let ps = score.pillars[pillar] else { return nil }
            guard ps.applicable, let val = ps.value else {
                return "\(pillar.rawValue) n/a"
            }
            if let basis = ps.basis {
                return "\(pillar.rawValue) \(val) (\(basis.rawValue))"
            }
            return "\(pillar.rawValue) \(val)"
        }
    }

    private static func formatTimingSummary(calibration: BuildCalibration) -> String? {
        guard !calibration.isEmpty else { return nil }
        var timingParts = [String]()
        if let cold = calibration.coldSeconds {
            timingParts.append("\(String(format: "%.1f", cold))s cold")
        }
        if let task = calibration.taskSeconds {
            if let par = calibration.parallelism {
                timingParts.append("\(String(format: "%.1f", task))s task (\(String(format: "%.1f", par))× parallelism)")
            } else {
                timingParts.append("\(String(format: "%.1f", task))s task")
            }
        }
        if let inc = calibration.incrementalSeconds {
            timingParts.append("\(String(format: "%.1f", inc))s incremental")
        }
        return timingParts.isEmpty ? nil : timingParts.joined(separator: " · ")
    }

    private static func renderScoreCard(
        projectName: String,
        scheme: SchemeAnalysis,
        score: HealthScore,
        style: Style
    ) -> [String] {
        let face = doctorFace(for: score.label)
        let barWidth = 30
        let filledWidth = max(0, min(barWidth, Int((Double(score.value) / 100.0 * Double(barWidth)).rounded())))
        let projectedTarget = score.projected?.value ?? score.value
        let projectedWidth = max(filledWidth, min(barWidth, Int((Double(projectedTarget) / 100.0 * Double(barWidth)).rounded())))
        let gainWidth = max(0, projectedWidth - filledWidth)
        let emptyWidth = max(0, barWidth - filledWidth - gainWidth)

        let bar = style.scoreColor(score.label, text: String(repeating: "█", count: filledWidth))
            + style.dim(style.scoreColor(score.label, text: String(repeating: "▓", count: gainWidth)))
            + style.dim(String(repeating: "░", count: emptyWidth))

        var gainSuffix = ""
        if let projected = score.projected, projected.value > score.value {
            let delta = projected.value - score.value
            let count = projected.after.count
            let fixLabel = count == 1 ? "top fix" : "top \(count) fixes"
            let projectedLabel = ScoreLabel.from(score: projected.value)
            gainSuffix = "  " + style.scoreColor(projectedLabel, text: "+\(delta)") + style.dim(" after \(fixLabel) → \(projected.value)")
        }

        let scoreHeadline = style.scoreColor(score.label, text: style.bold("\(score.value)"))
            + style.dim(" / 100 ")
            + style.scoreColor(score.label, text: style.bold(score.label.rawValue))
            + style.dim("  ·  ")
            + style.bold(projectName)
            + style.dim(" (scheme \"\(scheme.scheme)\", \(scheme.configuration))")

        let pillarLine = formatPillarParts(score: score).joined(separator: " · ")

        var out = [
            "\(style.scoreColor(score.label, text: "┌─────┐"))  \(scoreHeadline)",
            "\(style.scoreColor(score.label, text: "│ \(face.eyes) │"))  \(bar)\(gainSuffix)",
            "\(style.scoreColor(score.label, text: "│ \(face.mouth) │"))  \(style.dim(pillarLine))",
            "\(style.scoreColor(score.label, text: "└─────┘"))" + (formatTimingSummary(calibration: scheme.calibration).map { "  \(style.dim("Build timing: \($0)"))" } ?? ""),
        ]
        if score.acceptedPoints > 0 {
            out.append(style.dim("  Accepted findings hold \(String(format: "%.1f", score.acceptedPoints)) headline pts."))
        }
        for warning in score.warnings {
            out.append("  \(style.yellow("Note:")) \(warning)")
        }
        return out
    }

    private static func formatCount(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func formatCompactLines(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 10_000 {
            let roundedK = Int((Double(count) / 1000.0).rounded())
            if roundedK >= 1_000 {
                return String(format: "%.1fM", Double(count) / 1_000_000.0)
            }
            return "\(roundedK)k"
        }
        if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1000.0)
        }
        return "\(count)"
    }
}
