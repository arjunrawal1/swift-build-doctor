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
        let hasOpenCode = Paths.isDirectory(Paths.join(root, ".opencode"))

        var detected = [String]()
        if hasCursor { detected.append("cursor") }
        if hasClaude { detected.append("claude") }
        if hasAgents { detected.append("agents") }
        if hasOpenCode { detected.append("opencode") }

        // If no agent config directory exists yet, install for Cursor, Claude Code, and Codex/OpenCode (.agents) so any agent discovers the skill immediately.
        let noneDetected = detected.isEmpty
        let installCursor = hasCursor || noneDetected
        let installClaude = hasClaude || noneDetected
        let installAgents = hasAgents || hasOpenCode || noneDetected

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
                let relativeScript = ".cursor/hooks/swift-doctor-check.sh"
                let hookPath = Paths.join(root, relativeScript)
                let status = try writeFile(script + "\n", to: hookPath, executable: true, dryRun: options.dryRun)
                actions.append(ActionRecord(kind: "agent-hook:cursor", path: hookPath, status: status))

                let configPath = Paths.join(root, ".cursor/hooks.json")
                let configStatus = try upsertCursorHooksConfig(at: configPath, command: relativeScript, dryRun: options.dryRun)
                actions.append(ActionRecord(kind: "agent-hook-config:cursor", path: configPath, status: configStatus))
            }
            if installClaude {
                let relativeScript = ".claude/hooks/swift-doctor-check.sh"
                let hookPath = Paths.join(root, relativeScript)
                let status = try writeFile(script + "\n", to: hookPath, executable: true, dryRun: options.dryRun)
                actions.append(ActionRecord(kind: "agent-hook:claude", path: hookPath, status: status))

                let configPath = Paths.join(root, ".claude/settings.json")
                let configStatus = try upsertClaudeHooksConfig(at: configPath, command: relativeScript, dryRun: options.dryRun)
                actions.append(ActionRecord(kind: "agent-hook-config:claude", path: configPath, status: configStatus))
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

    private static func upsertCursorHooksConfig(at path: String, command: String, dryRun: Bool) throws -> String {
        let fm = FileManager.default
        let existed = fm.fileExists(atPath: path)
        var root: [String: Any]
        if existed {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            root = try parseJSONObject(text, path: path)
        } else {
            root = ["version": 1]
        }
        if root["version"] == nil { root["version"] = 1 }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        var afterFileEdit = (hooks["afterFileEdit"] as? [[String: Any]]) ?? []
        if afterFileEdit.contains(where: { ($0["command"] as? String) == command }) {
            return dryRun ? "already configured" : "unchanged"
        }
        afterFileEdit.append(["command": command])
        hooks["afterFileEdit"] = afterFileEdit
        root["hooks"] = hooks
        if dryRun { return existed ? "would update" : "would create" }
        try writeJSONObject(root, to: path)
        return existed ? "updated" : "created"
    }

    private static func upsertClaudeHooksConfig(at path: String, command: String, dryRun: Bool) throws -> String {
        let fm = FileManager.default
        let existed = fm.fileExists(atPath: path)
        var root: [String: Any]
        if existed {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            root = try parseJSONObject(text, path: path)
        } else {
            root = [:]
        }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        var postToolUse = (hooks["PostToolUse"] as? [[String: Any]]) ?? []
        let alreadyRegistered = postToolUse.contains { entry in
            guard let nested = entry["hooks"] as? [[String: Any]] else { return false }
            return nested.contains { ($0["command"] as? String) == command }
        }
        if alreadyRegistered {
            return dryRun ? "already configured" : "unchanged"
        }
        postToolUse.append([
            "matcher": "Edit|Write|MultiEdit",
            "hooks": [
                ["type": "command", "command": command],
            ],
        ])
        hooks["PostToolUse"] = postToolUse
        root["hooks"] = hooks
        if dryRun { return existed ? "would update" : "would create" }
        try writeJSONObject(root, to: path)
        return existed ? "updated" : "created"
    }

    private static func parseJSONObject(_ text: String, path: String) throws -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let dict = raw as? [String: Any]
        else {
            throw DoctorError("Existing hook config at \(path) is not a valid JSON object.")
        }
        return dict
    }

    private static func writeJSONObject(_ object: [String: Any], to path: String) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard var string = String(data: data, encoding: .utf8) else {
            throw DoctorError("Failed to encode JSON config for \(path).")
        }
        if !string.hasSuffix("\n") { string.append("\n") }
        try FileManager.default.createDirectory(atPath: Paths.parent(path), withIntermediateDirectories: true)
        try string.write(toFile: path, atomically: true, encoding: .utf8)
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
