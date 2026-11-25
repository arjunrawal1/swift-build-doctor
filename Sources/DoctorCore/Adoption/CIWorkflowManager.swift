import Foundation

/// Installs and updates `.github/workflows/swift-doctor.yml` for GitHub Actions CI integration.
public enum CIWorkflowManager {
    public static let relativeWorkflowPath = ".github/workflows/swift-doctor.yml"
    public static let defaultActionVersion = "v1"

    public struct Config: Sendable, Equatable {
        public var actionVersion: String
        public var blocking: BlockingLevel
        public var scope: String
        public var comment: Bool
        public var reviewComments: Bool
        public var commitStatus: Bool

        public init(
            actionVersion: String = CIWorkflowManager.defaultActionVersion,
            blocking: BlockingLevel = .none,
            scope: String = "lines",
            comment: Bool = true,
            reviewComments: Bool = true,
            commitStatus: Bool = true
        ) {
            self.actionVersion = actionVersion
            self.blocking = blocking
            self.scope = scope
            self.comment = comment
            self.reviewComments = reviewComments
            self.commitStatus = commitStatus
        }
    }

    public struct Result: Sendable, Equatable {
        public let path: String
        public let action: String
        public let config: Config
        public let content: String
    }

    public static func renderWorkflow(_ config: Config) -> String {
        """
        name: Swift Doctor

        on:
          pull_request:
          push:
            branches: [main]

        permissions:
          contents: read
          pull-requests: write
          statuses: write

        jobs:
          swift-doctor:
            name: Swift Doctor
            runs-on: ubuntu-latest
            steps:
              - uses: actions/checkout@v4
                with:
                  fetch-depth: 0
              - uses: arjunrawal1/swift-doctor@\(config.actionVersion)
                with:
                  blocking: \(config.blocking.rawValue)
                  scope: \(config.scope)
                  comment: \(config.comment ? "true" : "false")
                  review-comments: \(config.reviewComments ? "true" : "false")
                  commit-status: \(config.commitStatus ? "true" : "false")
        """
    }

    public static func install(
        in directory: String,
        config: Config = Config(),
        dryRun: Bool = false
    ) throws -> Result {
        let path = Paths.join(directory, relativeWorkflowPath)
        let content = renderWorkflow(config) + "\n"
        let existed = FileManager.default.fileExists(atPath: path)
        if !dryRun {
            try FileManager.default.createDirectory(atPath: Paths.parent(path), withIntermediateDirectories: true)
            try content.write(toFile: path, atomically: true, encoding: .utf8)
        }
        return Result(
            path: path,
            action: existed ? "updated" : "created",
            config: config,
            content: content
        )
    }

    public static func parseExisting(in directory: String) throws -> Config {
        let path = Paths.join(directory, relativeWorkflowPath)
        guard FileManager.default.fileExists(atPath: path) else {
            throw DoctorError("No workflow found at \(path). Run `swift-doctor ci install` first.")
        }
        let text = try String(contentsOfFile: path, encoding: .utf8)
        var config = Config()

        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if let range = trimmed.range(of: "arjunrawal1/swift-doctor@") {
                let ver = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !ver.isEmpty { config.actionVersion = ver }
            } else if trimmed.hasPrefix("blocking:") {
                let val = trimmed.dropFirst("blocking:".count).trimmingCharacters(in: .whitespaces).lowercased()
                if let parsed = BlockingLevel(rawValue: val) { config.blocking = parsed }
            } else if trimmed.hasPrefix("scope:") {
                let val = trimmed.dropFirst("scope:".count).trimmingCharacters(in: .whitespaces).lowercased()
                if !val.isEmpty { config.scope = val }
            } else if trimmed.hasPrefix("comment:") {
                let val = trimmed.dropFirst("comment:".count).trimmingCharacters(in: .whitespaces).lowercased()
                config.comment = (val == "true")
            } else if trimmed.hasPrefix("review-comments:") {
                let val = trimmed.dropFirst("review-comments:".count).trimmingCharacters(in: .whitespaces).lowercased()
                config.reviewComments = (val == "true")
            } else if trimmed.hasPrefix("commit-status:") {
                let val = trimmed.dropFirst("commit-status:".count).trimmingCharacters(in: .whitespaces).lowercased()
                config.commitStatus = (val == "true")
            }
        }
        return config
    }

    public static func updateConfig(
        in directory: String,
        blocking: BlockingLevel? = nil,
        scope: String? = nil,
        comment: Bool? = nil,
        reviewComments: Bool? = nil,
        commitStatus: Bool? = nil,
        dryRun: Bool = false
    ) throws -> Result {
        var config = try parseExisting(in: directory)
        if let blocking { config.blocking = blocking }
        if let scope {
            let valid: Set<String> = ["full", "files", "lines"]
            guard valid.contains(scope.lowercased()) else {
                throw DoctorError("Invalid CI scope '\(scope)'. Expected full, files, or lines.")
            }
            config.scope = scope.lowercased()
        }
        if let comment { config.comment = comment }
        if let reviewComments { config.reviewComments = reviewComments }
        if let commitStatus { config.commitStatus = commitStatus }
        return try install(in: directory, config: config, dryRun: dryRun)
    }

    public static func upgrade(
        in directory: String,
        toVersion version: String = CIWorkflowManager.defaultActionVersion,
        dryRun: Bool = false
    ) throws -> Result {
        var config = try parseExisting(in: directory)
        config.actionVersion = version
        return try install(in: directory, config: config, dryRun: dryRun)
    }
}
