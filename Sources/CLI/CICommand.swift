import ArgumentParser
import DoctorCore
import Foundation

struct CICommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ci",
        abstract: "Install, configure, or upgrade the GitHub Actions workflow for swift-doctor.",
        discussion: """
        Manages `.github/workflows/swift-doctor.yml` invoking the composite GitHub Action with
        advisory defaults (`blocking: none`, diff-scoped PR checks, sticky PR summary comment,
        inline review comments, and commit status).

        Examples:
          swift-doctor ci install
          swift-doctor ci config --blocking error --scope lines
          swift-doctor ci upgrade
        """,
        subcommands: [
            CIInstall.self,
            CIConfig.self,
            CIUpgrade.self,
        ],
        defaultSubcommand: CIInstall.self
    )

    struct CIInstall: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "install",
            abstract: "Write `.github/workflows/swift-doctor.yml` with advisory defaults."
        )

        @Option(name: .long, help: "CI provider (default: github).")
        var provider: String = "github"

        @Option(name: .long, help: "Blocking level: none (default advisory), error, or warning.")
        var blocking: BlockingLevel = .none

        @Option(name: .long, help: "Scan scope on PRs: lines (default), files, or full.")
        var scope: String = "lines"

        @Flag(name: .long, inversion: .prefixedNo, help: "Post/update a sticky PR summary comment.")
        var comment = true

        @Flag(name: .long, inversion: .prefixedNo, help: "Post inline PR review comments on changed lines.")
        var reviewComments = true

        @Flag(name: .long, inversion: .prefixedNo, help: "Set a GitHub commit status with the score.")
        var commitStatus = true

        @Option(name: .long, help: ArgumentHelp("Target repository directory (defaults to current directory).", valueName: "dir"))
        var cwd: String?

        @Flag(name: [.short, .long], help: "Non-interactive mode.")
        var yes = false

        @Flag(name: .long, help: "Preview the workflow without writing it.")
        var dryRun = false

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            do {
                guard provider.lowercased() == "github" else {
                    throw DoctorError("Unsupported CI provider '\(provider)'. Supported provider: github.")
                }
                let validScopes: Set<String> = ["full", "files", "lines"]
                guard validScopes.contains(scope.lowercased()) else {
                    throw DoctorError("Invalid CI scope '\(scope)'. Expected full, files, or lines.")
                }
                let dir = Paths.absolute(cwd ?? ".")
                let cfg = CIWorkflowManager.Config(
                    blocking: blocking,
                    scope: scope.lowercased(),
                    comment: comment,
                    reviewComments: reviewComments,
                    commitStatus: commitStatus
                )
                let res = try CIWorkflowManager.install(in: dir, config: cfg, dryRun: dryRun)
                let prefix = dryRun ? "[dry-run] " : ""
                print("\(prefix)\(res.action) \(res.path) (blocking: \(cfg.blocking.rawValue), scope: \(cfg.scope))")
            } catch let error as DoctorError {
                var stderr = StandardError()
                print("error: \(error.message)", to: &stderr)
                throw ExitCode(1)
            }
        }
    }

    struct CIConfig: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "config",
            abstract: "Update blocking level, scope, or PR reporting toggles in `.github/workflows/swift-doctor.yml`."
        )

        @Option(name: .long, help: "Blocking level: none, error, or warning.")
        var blocking: BlockingLevel?

        @Option(name: .long, help: "Scan scope: full, files, or lines.")
        var scope: String?

        @Flag(name: .long, inversion: .prefixedNo, help: "Enable or disable sticky PR summary comment.")
        var comment: Bool?

        @Flag(name: .long, inversion: .prefixedNo, help: "Enable or disable inline PR review comments.")
        var reviewComments: Bool?

        @Flag(name: .long, inversion: .prefixedNo, help: "Enable or disable commit status check.")
        var commitStatus: Bool?

        @Option(name: .long, help: ArgumentHelp("Target repository directory (defaults to current directory).", valueName: "dir"))
        var cwd: String?

        @Flag(name: .long, help: "Preview updated workflow without writing.")
        var dryRun = false

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            do {
                let dir = Paths.absolute(cwd ?? ".")
                let res = try CIWorkflowManager.updateConfig(
                    in: dir,
                    blocking: blocking,
                    scope: scope,
                    comment: comment,
                    reviewComments: reviewComments,
                    commitStatus: commitStatus,
                    dryRun: dryRun
                )
                let prefix = dryRun ? "[dry-run] " : ""
                print("\(prefix)\(res.action) \(res.path) (blocking: \(res.config.blocking.rawValue), scope: \(res.config.scope))")
            } catch let error as DoctorError {
                var stderr = StandardError()
                print("error: \(error.message)", to: &stderr)
                throw ExitCode(1)
            }
        }
    }

    struct CIUpgrade: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "upgrade",
            abstract: "Upgrade the pinned swift-doctor GitHub Action major version in `.github/workflows/swift-doctor.yml`."
        )

        @Option(name: .long, help: "Target Action version ref (default: v0).")
        var targetVersion: String = CIWorkflowManager.defaultActionVersion

        @Option(name: .long, help: ArgumentHelp("Target repository directory (defaults to current directory).", valueName: "dir"))
        var cwd: String?

        @Flag(name: .long, help: "Preview upgrade without writing.")
        var dryRun = false

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            do {
                let dir = Paths.absolute(cwd ?? ".")
                let res = try CIWorkflowManager.upgrade(in: dir, toVersion: targetVersion, dryRun: dryRun)
                let prefix = dryRun ? "[dry-run] " : ""
                print("\(prefix)\(res.action) \(res.path) to arjunrawal1/swift-doctor@\(res.config.actionVersion)")
            } catch let error as DoctorError {
                var stderr = StandardError()
                print("error: \(error.message)", to: &stderr)
                throw ExitCode(1)
            }
        }
    }
}
