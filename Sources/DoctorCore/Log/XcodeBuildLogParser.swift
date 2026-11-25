import Foundation

/// Parses raw plain-text `xcodebuild` logs (local stdout or timestamped CI job logs such as
/// GitHub Actions). Fails soft on partial, truncated, or unfamiliar sections so rules can
/// report clean `skippedChecks` without crashing.
public enum XcodeBuildLogParser {
    private static let knownFlags = [
        "-showBuildTimingSummary",
        "-disableAutomaticPackageResolution",
        "-onlyUsePackageVersionsFromResolvedFile",
        "-clonedSourcePackagesDirPath",
        "-skipPackageUpdates",
        "-warn-long-function-bodies",
        "-warn-long-expression-type-checking",
    ]

    public static func parse(fileAt path: String) throws -> XcodeBuildLog {
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw DoctorError("Could not read build log at \(path): \(error.localizedDescription)")
        }
        let text = String(decoding: data, as: UTF8.self)
        return parse(text: text, sourcePath: path)
    }

    public static func parse(text: String, sourcePath: String? = nil) -> XcodeBuildLog {
        var commandLine: String?
        var commandLineFlags = Set<String>()
        var commandLineSettings = [String: String]()
        var buildSucceeded: Bool?

        var hasTimestamps = false
        var firstTimestamp: Double?
        var lastTimestamp: Double?
        var startMark: Double?
        var resolveStart: Double?
        var resolveEnd: Double?
        var graphMark: Double?
        var descriptionMark: Double?
        var firstTaskMark: Double?
        var endMark: Double?

        var inTimingSummary = false
        var timingSummary = [TimingSummaryEntry]()
        var typeCheckWarnings = [TypeCheckWarning]()
        var seenTypeCheck = Set<TypeCheckWarning>()
        var sawTypeCheckFlags = false
        var alwaysRunScripts = [LogAlwaysRunScript]()
        var seenScripts = Set<LogAlwaysRunScript>()
        var swiftFilesByTarget = [String: Set<String>]()
        var cFilesByTarget = [String: Set<String>]()
        var scriptExecCounts = [String: Int]()
        var parseWarnings = [String]()

        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return XcodeBuildLog(
                sourcePath: sourcePath,
                parseWarnings: ["Build log is empty."]
            )
        }

        // Compile regexes once per parse (fast and Sendable-safe).
        let summaryRegex = try! NSRegularExpression(pattern: #"^(.+?)\s+\((\d+)\s+tasks?\)\s*\|\s*([0-9.]+)\s+seconds"#)
        let typeCheckRegex = try! NSRegularExpression(pattern: #"^(.+?):(\d+):(\d+):\s*warning:\s*(.+?)\s+took\s+([0-9]+(?:\.[0-9]+)?)ms\s+to\s+type-check(.*)$"#)
        let everyBuildRegex = try! NSRegularExpression(pattern: #"Run script build phase '(.+?)' will be run during every build because (.+?)\."#)
        let inTargetRegex = try! NSRegularExpression(pattern: #"\(in target '(.+?)' from project '(.+?)'\)"#)
        let phaseScriptRegex = try! NSRegularExpression(pattern: #"^PhaseScriptExecution (.+?) /"#)

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let cleanedLine = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : String(rawLine)
            let (stamp, line) = splitTimestamp(cleanedLine)

            if let stamp {
                hasTimestamps = true
                if firstTimestamp == nil { firstTimestamp = stamp }
                lastTimestamp = stamp
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Detect xcodebuild command invocation and flags.
            if line.contains("xcodebuild ") {
                if commandLine == nil && (line.contains("/usr/bin/xcodebuild ") || trimmed.hasPrefix("xcodebuild ") || trimmed.hasPrefix("+ xcodebuild ")) {
                    commandLine = trimmed
                    if startMark == nil { startMark = stamp }
                }
                for flag in knownFlags where line.contains(flag) {
                    commandLineFlags.insert(flag)
                }
                if line.contains("-warn-long-function-bodies") || line.contains("-warn-long-expression-type-checking") {
                    sawTypeCheckFlags = true
                }
                extractCommandLineSettings(from: line, into: &commandLineSettings)
            } else if line.contains("-warn-long-function-bodies") || line.contains("-warn-long-expression-type-checking") {
                sawTypeCheckFlags = true
            }

            // Wall-clock phase milestones.
            if trimmed.hasPrefix("Resolve Package Graph") {
                if resolveStart == nil { resolveStart = stamp }
                if startMark == nil { startMark = stamp }
            } else if trimmed.hasPrefix("Resolved source packages") {
                if resolveEnd == nil { resolveEnd = stamp }
            } else if trimmed.hasPrefix("ComputeTargetDependencyGraph") {
                if graphMark == nil { graphMark = stamp }
            } else if trimmed.hasPrefix("CreateBuildDescription") {
                if descriptionMark == nil { descriptionMark = stamp }
            } else if trimmed.hasPrefix("** BUILD SUCCEEDED **") {
                buildSucceeded = true
                endMark = stamp ?? endMark
            } else if trimmed.hasPrefix("** BUILD FAILED **") {
                buildSucceeded = false
                endMark = stamp ?? endMark
            } else if trimmed.hasPrefix("** BUILD") {
                endMark = stamp ?? endMark
            } else if trimmed == "Build Timing Summary" || trimmed.hasPrefix("Build Timing Summary") {
                inTimingSummary = true
                continue
            }

            // First compile / build task timestamp.
            if firstTaskMark == nil, let stamp,
               (trimmed.hasPrefix("SwiftCompile ")
                || trimmed.hasPrefix("CompileSwift ")
                || trimmed.hasPrefix("SwiftDriver ")
                || trimmed.hasPrefix("CompileC ")
                || trimmed.hasPrefix("PhaseScriptExecution "))
            {
                firstTaskMark = stamp
            }

            // Build Timing Summary lines.
            if inTimingSummary {
                if let match = firstMatch(summaryRegex, in: trimmed),
                   let taskType = capture(match, 1, in: trimmed),
                   let countStr = capture(match, 2, in: trimmed),
                   let secStr = capture(match, 3, in: trimmed),
                   let count = Int(countStr),
                   let seconds = Double(secStr)
                {
                    timingSummary.append(TimingSummaryEntry(taskType: taskType, taskCount: count, seconds: seconds))
                    continue
                } else if !trimmed.isEmpty && !trimmed.hasPrefix("note:") && !trimmed.hasPrefix("warning:") {
                    inTimingSummary = false
                }
            }

            // Type-check timing warnings.
            if trimmed.contains("ms to type-check"),
               let match = firstMatch(typeCheckRegex, in: trimmed),
               let rawPath = capture(match, 1, in: trimmed),
               let lineStr = capture(match, 2, in: trimmed),
               let colStr = capture(match, 3, in: trimmed),
               let subject = capture(match, 4, in: trimmed),
               let msStr = capture(match, 5, in: trimmed),
               let lineNum = Int(lineStr),
               let colNum = Int(colStr),
               let durationMs = Double(msStr)
            {
                sawTypeCheckFlags = true
                let unescaped = unescapeXcodePath(rawPath)
                let kind: TypeCheckWarning.Kind = subject.lowercased() == "expression" ? .expression : .functionBody
                let warning = TypeCheckWarning(
                    filePath: unescaped,
                    line: lineNum,
                    column: colNum,
                    durationMs: durationMs,
                    kind: kind,
                    subject: subject
                )
                if seenTypeCheck.insert(warning).inserted {
                    typeCheckWarnings.append(warning)
                }
            }

            // Always-run script warnings.
            if trimmed.contains("will be run during every build because"),
               let match = firstMatch(everyBuildRegex, in: trimmed),
               let scriptName = capture(match, 1, in: trimmed),
               let reason = capture(match, 2, in: trimmed)
            {
                let targetName = firstMatch(inTargetRegex, in: trimmed).flatMap { capture($0, 1, in: trimmed) }
                let entry = LogAlwaysRunScript(name: scriptName, reason: reason, target: targetName)
                if seenScripts.insert(entry).inserted {
                    alwaysRunScripts.append(entry)
                }
            }

            // Script execution counts.
            if trimmed.hasPrefix("PhaseScriptExecution "),
               let match = firstMatch(phaseScriptRegex, in: trimmed),
               let rawName = capture(match, 1, in: trimmed)
            {
                let unescapedName = unescapeXcodePath(rawName)
                scriptExecCounts[unescapedName, default: 0] += 1
            }

            // Per-target compiled source files (with \ path unescaping).
            if let targetMatch = firstMatch(inTargetRegex, in: trimmed),
               let targetName = capture(targetMatch, 1, in: trimmed)
            {
                if trimmed.hasPrefix("SwiftCompile normal") || trimmed.hasPrefix("CompileSwift normal") {
                    for swiftPath in extractSourcePaths(from: trimmed, extensions: [".swift"]) {
                        swiftFilesByTarget[targetName, default: []].insert(unescapeXcodePath(swiftPath))
                    }
                } else if trimmed.hasPrefix("CompileC ") {
                    if let cPath = extractSourcePaths(from: trimmed, extensions: [".m", ".mm", ".c", ".cc", ".cpp", ".cxx"]).first {
                        cFilesByTarget[targetName, default: []].insert(unescapeXcodePath(cPath))
                    }
                }
            }
        }

        // Derive wall-clock phase durations.
        let effectiveStart = startMark ?? firstTimestamp
        let effectiveEnd = endMark ?? lastTimestamp
        let totalWall = delta(effectiveStart, effectiveEnd)
        let pkgResolution = delta(resolveStart, resolveEnd)
        let firstTaskOrDesc = firstTaskMark ?? descriptionMark
        let beforeFirstTask = delta(effectiveStart, firstTaskOrDesc)
        let planning: Double? = {
            if let planningStart = resolveEnd ?? graphMark, let planningEnd = firstTaskOrDesc {
                return delta(planningStart, planningEnd)
            }
            if let before = beforeFirstTask, let pkg = pkgResolution {
                return max(0.0, roundToTenth(before - pkg))
            }
            return nil
        }()
        let taskPhase = delta(firstTaskOrDesc, effectiveEnd)

        if buildSucceeded == nil {
            parseWarnings.append("Build log appears truncated (missing '** BUILD SUCCEEDED/FAILED **' marker).")
        }
        if timingSummary.isEmpty {
            parseWarnings.append("Build log does not contain a Build Timing Summary (pass -showBuildTimingSummary to xcodebuild).")
        }

        // Discard partial timestamp spans when the log is truncated (no completion marker and no timing summary).
        let isTruncated = buildSucceeded == nil && timingSummary.isEmpty
        let finalWall: WallClockPhases
        if isTruncated {
            finalWall = WallClockPhases()
        } else {
            finalWall = WallClockPhases(
                totalSeconds: totalWall,
                packageResolutionSeconds: pkgResolution,
                planningSeconds: planning,
                beforeFirstTaskSeconds: beforeFirstTask,
                taskPhaseSeconds: taskPhase
            )
        }

        return XcodeBuildLog(
            sourcePath: sourcePath,
            commandLine: commandLine,
            commandLineFlags: commandLineFlags,
            commandLineSettings: commandLineSettings,
            buildSucceeded: buildSucceeded,
            hasTimestamps: hasTimestamps,
            wall: finalWall,
            timingSummary: timingSummary,
            typeCheckWarnings: typeCheckWarnings,
            sawTypeCheckFlags: sawTypeCheckFlags,
            alwaysRunScripts: alwaysRunScripts,
            compiledSwiftFilesByTarget: swiftFilesByTarget,
            compiledCFamilyFilesByTarget: cFilesByTarget,
            scriptExecutionCountsByName: scriptExecCounts,
            parseWarnings: parseWarnings
        )
    }

    /// Unescapes shell-style path escapes that `xcodebuild` emits in raw text logs
    /// (notably `\ ` for spaces in directory/file names such as `Background\ Queue/Queue.swift`).
    public static func unescapeXcodePath(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        let chars = Array(raw)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                // Shell escapes emitted by xcodebuild in file paths.
                if next == " " || next == "(" || next == ")" || next == "'" || next == "\""
                    || next == "&" || next == "$" || next == "[" || next == "]" || next == "\\"
                {
                    result.append(next)
                    i += 2
                    continue
                }
            }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    /// Splits an optional ISO-8601 UTC timestamp (`YYYY-MM-DDTHH:MM:SS[.fff...]Z[ ]`)
    /// from the beginning of a log line (also tolerating leading `Job\tStep\t` prefixes from `gh run view --log`,
    /// as well as blank lines that carry only a timestamp).
    static func splitTimestamp(_ line: String) -> (Double?, String) {
        let prefix: Substring
        let remainder: String
        if let zRange = line.range(of: "Z ") {
            prefix = line[..<zRange.lowerBound]
            remainder = String(line[zRange.upperBound...])
        } else if line.hasSuffix("Z") {
            prefix = line.dropLast()
            remainder = ""
        } else {
            return (nil, line)
        }
        guard prefix.count >= 19 else {
            return (nil, line)
        }
        // Locate `YYYY-MM-DDT` immediately preceding `Z`.
        guard let tIndex = prefix.lastIndex(of: "T") else {
            return (nil, line)
        }
        let dateStartOffset = prefix.distance(from: prefix.startIndex, to: tIndex) - 10
        guard dateStartOffset >= 0 else {
            return (nil, line)
        }
        let dateStart = prefix.index(prefix.startIndex, offsetBy: dateStartOffset)
        let isoSlice = String(prefix[dateStart...])
        guard let epoch = parseISO8601UTC(isoSlice) else {
            return (nil, line)
        }
        return (epoch, remainder)
    }

    /// Pure-Swift ISO-8601 UTC timestamp parser (`YYYY-MM-DDTHH:MM:SS[.fractional]`)
    /// returning seconds since Unix epoch with fractional precision.
    static func parseISO8601UTC(_ text: String) -> Double? {
        let bytes = Array(text.utf8)
        guard bytes.count >= 19,
              bytes[4] == UInt8(ascii: "-"),
              bytes[7] == UInt8(ascii: "-"),
              bytes[10] == UInt8(ascii: "T"),
              bytes[13] == UInt8(ascii: ":"),
              bytes[16] == UInt8(ascii: ":")
        else { return nil }

        guard let year = parseInt(bytes, 0, 4),
              let month = parseInt(bytes, 5, 2),
              let day = parseInt(bytes, 8, 2),
              let hour = parseInt(bytes, 11, 2),
              let minute = parseInt(bytes, 14, 2),
              let second = parseInt(bytes, 17, 2)
        else { return nil }

        var fraction = 0.0
        if bytes.count > 19 {
            guard bytes[19] == UInt8(ascii: ".") else { return nil }
            var scale = 0.1
            for idx in 20..<bytes.count {
                let b = bytes[idx]
                guard b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9") else { return nil }
                fraction += Double(b - UInt8(ascii: "0")) * scale
                scale *= 0.1
            }
        }

        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        guard let date = comps.date else { return nil }
        return date.timeIntervalSince1970 + fraction
    }

    private static func parseInt(_ bytes: [UInt8], _ start: Int, _ length: Int) -> Int? {
        var value = 0
        for i in start..<(start + length) {
            let b = bytes[i]
            guard b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9") else { return nil }
            value = value * 10 + Int(b - UInt8(ascii: "0"))
        }
        return value
    }

    private static func extractCommandLineSettings(from line: String, into settings: inout [String: String]) {
        for token in line.split(whereSeparator: { $0.isWhitespace }) {
            let word = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"';"))
            guard let eq = word.firstIndex(of: "=") else { continue }
            let key = String(word[..<eq])
            let value = String(word[word.index(after: eq)...])
            guard !key.isEmpty, !value.isEmpty,
                  key.allSatisfy({ ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") || $0 == "_" }),
                  key.first?.isLetter == true
            else { continue }
            settings[key] = value
        }
    }

    /// Extracts absolute source paths matching `extensions` from a build command line
    /// (`SwiftCompile`, `CompileSwift`, `CompileC`), handling backslash-escaped spaces inside paths.
    private static func extractSourcePaths(from line: String, extensions: [String]) -> [String] {
        var tokens = [String]()
        var current = ""
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                current.append(chars[i])
                current.append(chars[i + 1])
                i += 2
            } else if chars[i] == " " {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                i += 1
            } else {
                current.append(chars[i])
                i += 1
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens.filter { token in
            token.hasPrefix("/") && extensions.contains(where: { token.hasSuffix($0) })
        }
    }

    private static func delta(_ start: Double?, _ end: Double?) -> Double? {
        guard let start, let end, end >= start else { return nil }
        return roundToTenth(end - start)
    }

    private static func roundToTenth(_ value: Double) -> Double {
        (value * 10.0).rounded() / 10.0
    }

    private static func firstMatch(_ regex: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range)
    }

    private static func capture(_ match: NSTextCheckingResult, _ group: Int, in text: String) -> String? {
        guard group < match.numberOfRanges else { return nil }
        let nsRange = match.range(at: group)
        guard nsRange.location != NSNotFound, let range = Range(nsRange, in: text) else { return nil }
        return String(text[range])
    }
}
