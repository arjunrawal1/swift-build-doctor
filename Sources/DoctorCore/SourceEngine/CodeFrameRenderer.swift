import Foundation

/// Renders a highlighted source code frame around a `file:line` location for `swift-doctor why`.
public enum CodeFrameRenderer {
    public static func render(
        filePath: String,
        line: Int,
        column: Int? = nil,
        endLine: Int? = nil,
        contextLines: Int = 2,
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
        let finish = min(allLines.count, effectiveEnd + contextLines)
        let gutterWidth = String(finish).count

        var out = [String]()
        out.append("  \(filePath):\(line)\(column.map { ":\($0)" } ?? "")")
        out.append("  \(String(repeating: " ", count: gutterWidth)) │")

        for current in start...finish {
            let isTarget = current >= line && current <= effectiveEnd
            let marker = isTarget ? ">" : " "
            let num = String(current)
            let padded = String(repeating: " ", count: max(0, gutterWidth - num.count)) + num
            let text = allLines[current - 1]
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
        out.append("  \(String(repeating: " ", count: gutterWidth)) │")
        return out.joined(separator: "\n")
    }
}
