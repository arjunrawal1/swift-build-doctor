import Foundation

/// Lightweight POSIX/gitignore-style path glob matcher supporting `*`, `**`, and `?`.
public enum GlobMatcher {
    public static func matches(pattern: String, path: String) -> Bool {
        let normalizedPath = normalize(path)
        let normalizedPattern = normalize(pattern)
        guard !normalizedPattern.isEmpty else { return false }

        if let regex = compile(pattern: normalizedPattern) {
            let range = NSRange(normalizedPath.startIndex..<normalizedPath.endIndex, in: normalizedPath)
            return regex.firstMatch(in: normalizedPath, options: [], range: range) != nil
        }
        return false
    }

    private static func normalize(_ value: String) -> String {
        var result = value.replacingOccurrences(of: "\\", with: "/")
        while result.hasPrefix("./") {
            result.removeFirst(2)
        }
        while result.hasPrefix("/") {
            result.removeFirst()
        }
        return result
    }

    private static func compile(pattern: String) -> NSRegularExpression? {
        var regex = "^"
        let chars = Array(pattern)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "*" {
                if i + 1 < chars.count && chars[i + 1] == "*" {
                    if i + 2 < chars.count && chars[i + 2] == "/" {
                        // `**/` matches zero or more directory segments.
                        regex += "(?:.*/)?"
                        i += 3
                    } else {
                        regex += ".*"
                        i += 2
                    }
                } else {
                    regex += "[^/]*"
                    i += 1
                }
            } else if c == "?" {
                regex += "[^/]"
                i += 1
            } else {
                regex += NSRegularExpression.escapedPattern(for: String(c))
                i += 1
            }
        }
        regex += "$"
        return try? NSRegularExpression(pattern: regex)
    }
}
