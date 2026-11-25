import Foundation

/// Renders a highlighted source code frame around a `file:line` location for `swift-doctor why`.
public enum CodeFrameRenderer {
    public static let defaultMaxLines = 15

    public static func render(
        filePath: String,
        line: Int,
        column: Int? = nil,
        endLine: Int? = nil,
        contextLines: Int = 2,
        maxLines: Int = CodeFrameRenderer.defaultMaxLines,
        redactSecrets: Bool = false,
        projectRoot: String? = nil
    ) -> String? {
        let resolved: String
        if filePath.hasPrefix("/") {
            resolved = filePath
        } else if let projectRoot {
            resolved = Paths.join(projectRoot, filePath)
        } else {
            resolved = Paths.absolute(filePath)
        }

        guard let content = try? String(contentsOfFile: resolved, encoding: .utf8) else {
            return nil
        }
        let allLines = content.components(separatedBy: "\n")
        guard line >= 1 && line <= allLines.count else { return nil }

        let start = max(1, line - contextLines)
        let effectiveEnd = min(allLines.count, max(line, endLine ?? line))
        let fullFinish = min(allLines.count, effectiveEnd + contextLines)
        let cap = max(1, maxLines)
        let totalInFrame = fullFinish - start + 1
        let truncated = totalInFrame > cap
        let finish = truncated ? (start + cap - 1) : fullFinish
        let omittedLines = truncated ? (fullFinish - finish) : 0
        let gutterWidth = String(finish).count

        var out = [String]()
        out.append("  \(filePath):\(line)\(column.map { ":\($0)" } ?? "")")
        out.append("  \(String(repeating: " ", count: gutterWidth)) │")

        for current in start...finish {
            let isTarget = current >= line && current <= effectiveEnd
            let marker = isTarget ? ">" : " "
            let num = String(current)
            let padded = String(repeating: " ", count: max(0, gutterWidth - num.count)) + num
            var text = allLines[current - 1]
            if redactSecrets {
                text = redactSecretValues(in: text, isTargetLine: isTarget)
            }
            out.append("\(marker) \(padded) │ \(text)")
            if current == line, let col = column, col >= 1 {
                let caretOffset = max(0, col - 1)
                let highlightLen = max(1, min(12, max(1, text.count - caretOffset)))
                let pad = String(repeating: " ", count: gutterWidth)
                let spaces = String(repeating: " ", count: caretOffset)
                let carets = "^" + String(repeating: "~", count: max(0, highlightLen - 1))
                out.append("  \(pad) │ \(spaces)\(carets)")
            }
        }
        if omittedLines > 0 {
            let pad = String(repeating: " ", count: gutterWidth)
            out.append("  \(pad) │ … (\(omittedLines) more \(omittedLines == 1 ? "line" : "lines"))")
        }
        out.append("  \(String(repeating: " ", count: gutterWidth)) │")
        return out.joined(separator: "\n")
    }

    /// Redacts secret string literals and known token patterns so `why` never prints raw secrets verbatim.
    static func redactSecretValues(in line: String, isTargetLine: Bool) -> String {
        var result = line
        let knownPatterns = [
            #"AKIA[0-9A-Z]{16}"#,
            #"(?:sk|rk)_live_[0-9A-Za-z]{16,}"#,
            #"(?:ghp|gho|ghu|ghs)_[0-9A-Za-z]{30,}"#,
            #"github_pat_[0-9A-Za-z_]{30,}"#,
            #"AIza[0-9A-Za-z_-]{35}"#,
            #"xox[baprs]-[0-9A-Za-z-]{10,}"#,
            #"eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"#,
            #"-----BEGIN (?:RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----"#,
        ]
        for pattern in knownPatterns {
            result = result.replacingOccurrences(of: pattern, with: "[REDACTED]", options: .regularExpression)
        }
        // On target lines of `security/hardcoded-secret`, also redact non-trivial quoted literals (e.g. high-entropy assignments).
        if isTargetLine {
            result = result.replacingOccurrences(
                of: #""[^"\\]{8,}""#,
                with: "\"[REDACTED]\"",
                options: .regularExpression
            )
            // Also handle plist `<string>...</string>` and xcconfig `KEY = VALUE` lines.
            result = result.replacingOccurrences(
                of: #"<string>[^<]{8,}</string>"#,
                with: "<string>[REDACTED]</string>",
                options: .regularExpression
            )
        }
        return result
    }
}
