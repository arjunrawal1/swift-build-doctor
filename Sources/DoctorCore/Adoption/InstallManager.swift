import Foundation

/// Installs the self-contained `swift-doctor` coding-agent skill, optional agent hooks,
/// optional staged git pre-commit hook, and optional GitHub Actions CI workflow.
public enum InstallManager {
    public struct Options: Sendable {
        public var directory: String
        public var dryRun: Bool
        public var agentHooks: Bool
        public var preCommitHook: Bool
        public var installCI: Bool

        public init(
            directory: String,
            dryRun: Bool = false,
            agentHooks: Bool = false,
            preCommitHook: Bool = false,
            installCI: Bool = false
        ) {
            self.directory = directory
            self.dryRun = dryRun
            self.agentHooks = agentHooks
            self.preCommitHook = preCommitHook
            self.installCI = installCI
        }
    }

    public struct ActionRecord: Sendable, Equatable {
        public let kind: String
        public let path: String
        public let status: String

        public init(kind: String, path: String, status: String) {
            self.kind = kind
            self.path = path
            self.status = status
        }
    }

    public struct Result: Sendable, Equatable {
        public let directory: String
        public let dryRun: Bool
        public let detectedAgents: [String]
        public let actions: [ActionRecord]
    }

    public static let preCommitMarkerStart = "# >>> swift-doctor pre-commit hook >>>"
    public static let preCommitMarkerEnd = "# <<< swift-doctor pre-commit hook <<<"

    public static func run(_ options: Options) throws -> Result {
        let root = Paths.normalize(options.directory)
        guard Paths.isDirectory(root) else {
            throw DoctorError("\(root) is not a directory.")
        }

        let hasCursor = Paths.isDirectory(Paths.join(root, ".cursor"))
        let hasClaude = Paths.isDirectory(Paths.join(root, ".claude"))
        let hasAgents = Paths.isDirectory(Paths.join(root, ".agents"))

        var detected = [String]()
        if hasCursor { detected.append("cursor") }
        if hasClaude { detected.append("claude") }
        if hasAgents { detected.append("agents") }

        // If no agent config directory exists yet, install for Cursor, Claude Code, and Codex (.agents) so any agent discovers the skill immediately.
        let noneDetected = !hasCursor && !hasClaude && !hasAgents
        let installCursor = hasCursor || noneDetected
        let installClaude = hasClaude || noneDetected
        let installAgents = hasAgents || noneDetected

        var actions = [ActionRecord]()

        if installCursor {
            let path = Paths.join(root, AgentSkillContent.relativeCursorPath)
            let status = try writeFile(AgentSkillContent.markdown, to: path, dryRun: options.dryRun)
            actions.append(ActionRecord(kind: "skill:cursor", path: path, status: status))
        }

        if installClaude {
            let path = Paths.join(root, AgentSkillContent.relativeClaudePath)
            let status = try writeFile(AgentSkillContent.markdown, to: path, dryRun: options.dryRun)
            actions.append(ActionRecord(kind: "skill:claude", path: path, status: status))
        }

        if installAgents {
            let path = Paths.join(root, AgentSkillContent.relativeAgentsPath)
            let status = try writeFile(AgentSkillContent.markdown, to: path, dryRun: options.dryRun)
            actions.append(ActionRecord(kind: "skill:agents", path: path, status: status))
        }

        if options.agentHooks {
            let script = """
            #!/bin/bash
            # swift-doctor agent verification hook (runs offline on staged/changed Swift lines)
            set -euo pipefail
            if command -v swift-doctor >/dev/null 2>&1; then
              swift-doctor --scope lines --blocking error --no-color
            fi
            """
            if installCursor {
                let hookPath = Paths.join(root, ".cursor/hooks/swift-doctor-check.sh")
                let status = try writeFile(script + "\n", to: hookPath, executable: true, dryRun: options.dryRun)
                actions.append(ActionRecord(kind: "agent-hook:cursor", path: hookPath, status: status))
            }
            if installClaude {
                let hookPath = Paths.join(root, ".claude/hooks/swift-doctor-check.sh")
                let status = try writeFile(script + "\n", to: hookPath, executable: true, dryRun: options.dryRun)
                actions.append(ActionRecord(kind: "agent-hook:claude", path: hookPath, status: status))
            }
        }

        if options.preCommitHook {
            let gitDir = Paths.join(root, ".git")
            guard Paths.isDirectory(gitDir) else {
                throw DoctorError("Cannot install git pre-commit hook: \(root) is not a git repository.")
            }
            let hookPath = Paths.join(gitDir, "hooks/pre-commit")
            let block = """
            \(preCommitMarkerStart)
            if command -v swift-doctor >/dev/null 2>&1; then
              swift-doctor --staged --blocking error --no-color
            fi
            \(preCommitMarkerEnd)
            """
            let status = try upsertPreCommitHook(at: hookPath, block: block, dryRun: options.dryRun)
            actions.append(ActionRecord(kind: "git-hook:pre-commit", path: hookPath, status: status))
        }

        if options.installCI {
            let ciRes = try CIWorkflowManager.install(in: root, dryRun: options.dryRun)
            actions.append(ActionRecord(kind: "ci:github-actions", path: ciRes.path, status: options.dryRun ? "would \(ciRes.action)" : ciRes.action))
        }

        return Result(
            directory: root,
            dryRun: options.dryRun,
            detectedAgents: detected,
            actions: actions
        )
    }

    private static func writeFile(
        _ content: String,
        to path: String,
        executable: Bool = false,
        dryRun: Bool
    ) throws -> String {
        let existed = FileManager.default.fileExists(atPath: path)
        if dryRun {
            return existed ? "would update" : "would create"
        }
        try FileManager.default.createDirectory(atPath: Paths.parent(path), withIntermediateDirectories: true)
        try content.write(toFile: path, atomically: true, encoding: .utf8)
        if executable {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }
        return existed ? "updated" : "created"
    }

    private static func upsertPreCommitHook(at path: String, block: String, dryRun: Bool) throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: path), let existing = try? String(contentsOfFile: path, encoding: .utf8) {
            if existing.contains(preCommitMarkerStart) {
                return dryRun ? "already installed" : "unchanged"
            }
            let updated = existing.hasSuffix("\n") ? (existing + "\n" + block + "\n") : (existing + "\n\n" + block + "\n")
            if !dryRun {
                try updated.write(toFile: path, atomically: true, encoding: .utf8)
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            }
            return dryRun ? "would append" : "updated"
        }
        let fresh = "#!/bin/bash\nset -euo pipefail\n\n\(block)\n"
        if !dryRun {
            try fm.createDirectory(atPath: Paths.parent(path), withIntermediateDirectories: true)
            try fresh.write(toFile: path, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }
        return dryRun ? "would create" : "created"
    }
}
