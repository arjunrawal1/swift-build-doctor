import Foundation

/// Git diff scoping for `--scope files`, `--scope lines`, `--staged`, and `--include-untracked`.
public struct GitDiffScope: Sendable, Equatable {
    /// Repository-relative paths of changed `.swift` files (sorted).
    public let changedFiles: Set<String>
    /// 1-based changed line ranges in the new file per repository-relative path.
    /// When `nil` for a file (e.g. untracked new file or `--scope files`), all lines in that file are included.
    public let changedLinesByFile: [String: [ClosedRange<Int>]]

    public init(changedFiles: Set<String>, changedLinesByFile: [String: [ClosedRange<Int>]] = [:]) {
        self.changedFiles = changedFiles
        self.changedLinesByFile = changedLinesByFile
    }

    public func includes(relativePath: String, line: Int?, lineLevelOnly: Bool) -> Bool {
        guard changedFiles.contains(relativePath) else { return false }
        guard lineLevelOnly else { return true }
        guard let ranges = changedLinesByFile[relativePath] else {
            // Untracked or newly added file without hunk restriction: all lines match.
            return true
        }
        guard let line else { return false }
        return ranges.contains { $0.contains(line) }
    }

    public static func compute(
        root: String,
        staged: Bool,
        base: String?,
        includeUntracked: Bool,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> GitDiffScope {
        guard let git = Subprocess.find("git", environment: environment) else {
            throw DoctorError("git is required for scoped diff analysis (--scope files|lines or --staged).")
        }
        var env = environment
        env["GIT_OPTIONAL_LOCKS"] = "0"

        // Confirm we are inside a git repository.
        let check = try Subprocess.run(git, ["rev-parse", "--is-inside-work-tree"], workingDirectory: root, environment: env, timeout: 15)
        guard check.succeeded else {
            throw DoctorError("\(root) is not a git repository; --scope files|lines and --staged require git.")
        }

        var diffArgs = ["diff", "-U0", "--no-color", "--diff-filter=ACMR", "--relative"]
        if staged {
            diffArgs.append("--cached")
        } else if let base, !base.isEmpty {
            diffArgs.append(base)
        } else {
            // Working tree vs HEAD when HEAD exists, otherwise staged index.
            let hasHead = (try? Subprocess.run(git, ["rev-parse", "--verify", "HEAD"], workingDirectory: root, environment: env, timeout: 10))?.succeeded ?? false
            diffArgs.append(hasHead ? "HEAD" : "--cached")
        }
        diffArgs.append(contentsOf: ["--", "."])

        let diffRes = try Subprocess.run(git, diffArgs, workingDirectory: root, environment: env, timeout: 30)
        guard diffRes.succeeded else {
            let errText = String(decoding: diffRes.standardError, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw DoctorError("git diff failed: \(errText.isEmpty ? "exit \(diffRes.exitCode)" : errText)")
        }

        let diffText = String(decoding: diffRes.standardOutput, as: UTF8.self)
        var (files, linesByFile) = parseUnifiedDiff(diffText)

        if includeUntracked && !staged {
            let untrackedRes = try Subprocess.run(
                git,
                ["ls-files", "--others", "--exclude-standard"],
                workingDirectory: root,
                environment: env,
                timeout: 15
            )
            if untrackedRes.succeeded {
                let text = String(decoding: untrackedRes.standardOutput, as: UTF8.self)
                for rawLine in text.split(separator: "\n") {
                    let rel = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    if rel.hasSuffix(".swift") {
                        files.insert(rel)
                    }
                }
            }
        }

        return GitDiffScope(changedFiles: files, changedLinesByFile: linesByFile)
    }

    /// Parses `git diff -U0` unified diff output into changed `.swift` file paths and new-file line ranges.
    public static func parseUnifiedDiff(_ diff: String) -> (files: Set<String>, linesByFile: [String: [ClosedRange<Int>]]) {
        var files = Set<String>()
        var linesByFile = [String: [ClosedRange<Int>]]()
        var currentFile: String?

        for rawLine in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix("+++ b/") {
                let path = String(line.dropFirst("+++ b/".count))
                if path.hasSuffix(".swift") {
                    currentFile = path
                    files.insert(path)
                } else {
                    currentFile = nil
                }
            } else if line.hasPrefix("+++ /dev/null") {
                currentFile = nil
            } else if let file = currentFile, line.hasPrefix("@@ ") {
                if let range = parseHunkNewRange(line) {
                    linesByFile[file, default: []].append(range)
                }
            }
        }
        return (files, linesByFile)
    }

    /// Extracts `+start[,count]` from `@@ -a,b +start,count @@`.
    private static func parseHunkNewRange(_ header: String) -> ClosedRange<Int>? {
        guard let plusIdx = header.firstIndex(of: "+") else { return nil }
        let afterPlus = header[header.index(after: plusIdx)...]
        guard let endIdx = afterPlus.firstIndex(where: { $0 == " " || $0 == "@" }) else { return nil }
        let spec = String(afterPlus[..<endIdx])
        let parts = spec.split(separator: ",")
        guard let start = Int(parts[0]) else { return nil }
        let count: Int
        if parts.count > 1, let parsedCount = Int(parts[1]) {
            count = parsedCount
        } else {
            count = 1
        }
        if count <= 0 {
            return nil
        }
        return start...(start + count - 1)
    }
}
