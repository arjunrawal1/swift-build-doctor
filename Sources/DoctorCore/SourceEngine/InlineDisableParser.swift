import Foundation

/// Parsed inline suppression directives in a single Swift source file.
///
/// Supported directives (in `//` line comments):
/// - `// swift-doctor-disable-next-line [rule-id, ...] [-- reason]`
/// - `// swift-doctor-disable-line [rule-id, ...] [-- reason]`
/// - `// swift-doctor-disable [rule-id, ...] [-- reason]`
/// - `// swift-doctor-enable [rule-id, ...]`
///
/// Omitting rule IDs suppresses all `file-level` rules for that target line or region.
public struct InlineDisableMap: Sendable, Equatable {
    public struct Directive: Sendable, Equatable {
        /// Empty set means all file-level rules.
        public let rules: Set<String>
        public let reason: String?

        public func matches(ruleID: String) -> Bool {
            if rules.isEmpty { return true }
            let lowerID = ruleID.lowercased()
            if rules.contains(lowerID) { return true }
            if let short = lowerID.split(separator: "/", maxSplits: 1).last {
                return rules.contains(String(short))
            }
            return false
        }
    }

    public struct BlockRange: Sendable, Equatable {
        public let startLine: Int
        public let endLine: Int
        public let directive: Directive
    }

    public let lineDirectives: [Int: [Directive]]
    public let blockRanges: [BlockRange]

    public static let empty = InlineDisableMap(lineDirectives: [:], blockRanges: [])

    public init(lineDirectives: [Int: [Directive]], blockRanges: [BlockRange]) {
        self.lineDirectives = lineDirectives
        self.blockRanges = blockRanges
    }

    public var isEmpty: Bool {
        lineDirectives.isEmpty && blockRanges.isEmpty
    }

    /// Returns whether `ruleID` is suppressed at 1-based `line`, along with an optional reason.
    public func suppression(for ruleID: String, atLine line: Int) -> (suppressed: Bool, reason: String?) {
        if let list = lineDirectives[line] {
            for directive in list where directive.matches(ruleID: ruleID) {
                return (true, directive.reason ?? "inline disable comment")
            }
        }
        for block in blockRanges where line >= block.startLine && line <= block.endLine {
            if block.directive.matches(ruleID: ruleID) {
                return (true, block.directive.reason ?? "inline disable block")
            }
        }
        return (false, nil)
    }

    public static func parse(lines: [String]) -> InlineDisableMap {
        // Fast pre-check: skip files without the marker string completely.
        guard lines.contains(where: { $0.contains("swift-doctor-") }) else {
            return .empty
        }

        var lineDirectives = [Int: [Directive]]()
        var blockRanges = [BlockRange]()
        var activeBlocks = [(startLine: Int, directive: Directive)]()
        let totalLines = lines.count

        for (index, rawLine) in lines.enumerated() {
            let lineNumber = index + 1
            guard let comment = extractLineComment(from: rawLine) else { continue }
            let trimmed = comment.trimmingCharacters(in: .whitespaces)

            if let rest = stripPrefix(trimmed, prefix: "swift-doctor-disable-next-line") {
                let directive = parseDirective(rest)
                // Target the next non-blank line (or immediate next line if none).
                var target = lineNumber + 1
                while target <= totalLines && lines[target - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                    target += 1
                }
                if target <= totalLines {
                    lineDirectives[target, default: []].append(directive)
                }
            } else if let rest = stripPrefix(trimmed, prefix: "swift-doctor-disable-line") {
                let directive = parseDirective(rest)
                lineDirectives[lineNumber, default: []].append(directive)
            } else if let rest = stripPrefix(trimmed, prefix: "swift-doctor-disable") {
                let directive = parseDirective(rest)
                activeBlocks.append((startLine: lineNumber, directive: directive))
            } else if let rest = stripPrefix(trimmed, prefix: "swift-doctor-enable") {
                let enableDirective = parseDirective(rest)
                var remaining = [(startLine: Int, directive: Directive)]()
                for block in activeBlocks {
                    let closes: Bool
                    if enableDirective.rules.isEmpty {
                        closes = true
                    } else if block.directive.rules.isEmpty {
                        closes = true
                    } else {
                        closes = !block.directive.rules.isDisjoint(with: enableDirective.rules)
                    }
                    if closes {
                        blockRanges.append(BlockRange(startLine: block.startLine, endLine: lineNumber, directive: block.directive))
                    } else {
                        remaining.append(block)
                    }
                }
                activeBlocks = remaining
            }
        }

        // Unclosed disable blocks extend to EOF.
        for block in activeBlocks {
            blockRanges.append(BlockRange(startLine: block.startLine, endLine: max(totalLines, block.startLine), directive: block.directive))
        }

        return InlineDisableMap(lineDirectives: lineDirectives, blockRanges: blockRanges)
    }

    private static func extractLineComment(from line: String) -> String? {
        var inString = false
        var escaped = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                    return String(chars[(i + 2)...])
                }
            }
            i += 1
        }
        return nil
    }

    private static func stripPrefix(_ text: String, prefix: String) -> String? {
        guard text.hasPrefix(prefix) else { return nil }
        let rest = text.dropFirst(prefix.count)
        if let first = rest.first, !first.isWhitespace && first != ":" && first != "-" {
            return nil
        }
        return String(rest)
    }

    private static func parseDirective(_ raw: String) -> Directive {
        var working = raw.trimmingCharacters(in: .whitespaces)
        var reason: String? = nil

        if let range = working.range(of: " -- ") {
            reason = String(working[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            working = String(working[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        } else if working.hasPrefix("--") {
            reason = String(working.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            working = ""
        } else if let colonIdx = working.firstIndex(of: ":") {
            let before = String(working[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let after = String(working[working.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
            if before.isEmpty {
                working = after
            } else {
                // `rule-id: reason`
                working = before
                reason = after.isEmpty ? nil : after
            }
        }

        let tokens = working
            .split { $0 == "," || $0.isWhitespace }
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && $0 != "all" && $0 != "*" }

        return Directive(rules: Set(tokens), reason: (reason?.isEmpty == false) ? reason : nil)
    }
}
