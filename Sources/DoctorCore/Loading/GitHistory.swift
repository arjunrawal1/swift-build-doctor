import Foundation

/// Recent commit file paths from git history, used by `build/rebuild-fanout`.
public struct GitHistory: Sendable {
    /// Each element is the list of repository-relative file paths touched by one commit.
    public let commits: [[String]]

    public init(commits: [[String]]) {
        self.commits = commits
    }

    /// Reads commits from the last `months` months. Returns `nil` when `root` is not a git
    /// repository or `git` is unavailable.
    public static func load(
        root: String,
        months: Int = 6,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> GitHistory? {
        guard let git = Subprocess.find("git", environment: environment) else { return nil }
        var env = environment
        env["GIT_OPTIONAL_LOCKS"] = "0"
        guard let result = try? Subprocess.run(
            git,
            ["log", "--relative", "--since=\(months) months ago", "--name-only", "--pretty=format:__SWIFT_DOCTOR_COMMIT__", "--", "."],
            workingDirectory: root,
            environment: env,
            timeout: 30
        ), result.succeeded else {
            return nil
        }
        let text = String(decoding: result.standardOutput, as: UTF8.self)
        var commits = [[String]]()
        var current: [String]?
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "__SWIFT_DOCTOR_COMMIT__" {
                if let existing = current {
                    commits.append(existing)
                }
                current = []
            } else if !line.isEmpty {
                current?.append(line)
            }
        }
        if let existing = current {
            commits.append(existing)
        }
        return GitHistory(commits: commits)
    }
}
