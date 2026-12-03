import ArgumentParser
import DoctorCore
import Foundation

struct InstallCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "install",
        abstract: "Install the self-contained coding-agent skill, optional hooks, and CI workflow.",
        discussion: """
        Writes a self-contained swift-doctor skill for Cursor, Claude Code, and Codex (.agents/skills) with zero network downloads. Optionally installs agent verification hooks, a staged git pre-commit hook, and the GitHub Actions CI workflow.

        Examples:
          swift-doctor install --yes
          swift-doctor install --yes --agent-hooks --staged-hook --ci
          swift-doctor install --dry-run --cwd ./MyApp
        """
    )

    @Flag(name: [.short, .long], help: "Non-interactive mode (accept defaults without prompting).")
    var yes = false

    @Flag(name: .long, help: "Preview files that would be created or updated without writing anything.")
    var dryRun = false

    @Flag(name: .long, help: "Also install agent verification hook scripts.")
    var agentHooks = false

    @Flag(name: [.customLong("staged-hook"), .customLong("pre-commit")], help: "Install a git pre-commit hook running `swift-doctor --staged --blocking error`.")
    var stagedHook = false

    @Flag(name: .long, help: "Also install `.github/workflows/swift-doctor.yml` for GitHub Actions CI.")
    var ci = false

    @Option(name: .long, help: ArgumentHelp("Target repository directory (defaults to current directory).", valueName: "dir"))
    var cwd: String?

    @Flag(name: .long, help: "Output installed paths as JSON.")
    var json = false

    @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
    var color: Bool?

    func run() throws {
        let dir = Paths.absolute(cwd ?? ".")
        do {
            if !yes && !dryRun && !json && isatty(STDIN_FILENO) == 1 && isatty(STDERR_FILENO) == 1 {
                var stderr = StandardError()
                print("Install swift-doctor coding-agent skill in \(dir)? [Y/n] ", terminator: "", to: &stderr)
                if let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !answer.isEmpty && answer != "y" && answer != "yes"
                {
                    print("Cancelled.", to: &stderr)
                    return
                }
            }

            let result = try InstallManager.run(InstallManager.Options(
                directory: dir,
                dryRun: dryRun,
                agentHooks: agentHooks,
                preCommitHook: stagedHook,
                installCI: ci
            ))

            if json {
                let doc: JSONValue = .object([
                    ("ok", .bool(true)),
                    ("directory", .string(result.directory)),
                    ("dryRun", .bool(result.dryRun)),
                    ("detectedAgents", .strings(result.detectedAgents)),
                    ("actions", .array(result.actions.map { action in
                        .object([
                            ("kind", .string(action.kind)),
                            ("path", .string(action.path)),
                            ("status", .string(action.status)),
                        ])
                    })),
                ])
                print(doc.serialized(), terminator: "")
                return
            }

            let prefix = result.dryRun ? "[dry-run] " : ""
            print("\(prefix)swift-doctor install in \(result.directory)")
            for action in result.actions {
                print("  \(action.status): \(action.path) (\(action.kind))")
            }
            if !ci {
                print("")
                print("Tip: run `swift-doctor ci install` to add an advisory GitHub Actions PR workflow.")
            }
        } catch let error as DoctorError {
            var stderr = StandardError()
            print("error: \(error.message)", to: &stderr)
            throw ExitCode(1)
        }
    }
}

/// Alias for `swift-doctor install`.
struct SetupCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup",
        abstract: "Alias for `install`: set up coding-agent skills, hooks, and CI workflow."
    )

    @Flag(name: [.short, .long], help: "Non-interactive mode.")
    var yes = false

    @Flag(name: .long, help: "Preview planned changes without writing files.")
    var dryRun = false

    @Flag(name: .long, help: "Also install agent verification hook scripts.")
    var agentHooks = false

    @Flag(name: [.customLong("staged-hook"), .customLong("pre-commit")], help: "Install a git pre-commit hook running `swift-doctor --staged`.")
    var stagedHook = false

    @Flag(name: .long, help: "Also install `.github/workflows/swift-doctor.yml`.")
    var ci = false

    @Option(name: .long, help: ArgumentHelp("Target repository directory.", valueName: "dir"))
    var cwd: String?

    @Flag(name: .long, help: "Output installed paths as JSON.")
    var json = false

    @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
    var color: Bool?

    func run() throws {
        var cmd = InstallCommand()
        cmd.yes = yes
        cmd.dryRun = dryRun
        cmd.agentHooks = agentHooks
        cmd.stagedHook = stagedHook
        cmd.ci = ci
        cmd.cwd = cwd
        cmd.json = json
        cmd.color = color
        try cmd.run()
    }
}
