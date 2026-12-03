import ArgumentParser
import DoctorCore

@main
struct SwiftDoctorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swift-doctor",
        abstract: "Diagnose build, performance, correctness, architecture, security, and accessibility issues in Swift and Xcode projects.",
        discussion: """
        Local, deterministic, offline-by-default health scanner for Swift and Xcode repositories. Computes a unified 0-100 health score and ranked, actionable findings without building the project or making network calls unless --fetch or --online is passed.

        Common scan flags (default `analyze` command):
          --scheme <name>       Scheme(s) or target(s) to analyze (comma-separated)
          --verbose             Show all findings, full locations, and fix steps
          --json                Emit deterministic camelCase JSON to stdout
          --score               Print only the numeric 0-100 health score
          --scope <mode>        Scan full, files, or lines (diff-scoped)
          --build-log <file>    Calibrate Build timings from an xcodebuild text log
          --blocking <level>    Fail with exit 1 on error (default), warning, or none

        Examples:
          swift-doctor
          swift-doctor ./MyApp --scheme App --verbose
          swift-doctor ./MyApp --scheme App --build-log ci-build.log
          swift-doctor measure ./MyApp --scheme App --print
          swift-doctor rules list --category Build
          swift-doctor why 1
          swift-doctor why Sources/App/FeedView.swift:42
          swift-doctor install --yes
          swift-doctor ci install
        """,
        version: SwiftDoctor.version,
        subcommands: [
            AnalyzeCommand.self,
            MeasureCommand.self,
            RulesCommand.self,
            WhyCommand.self,
            InstallCommand.self,
            SetupCommand.self,
            CICommand.self,
            ModelCommand.self,
            VersionCommand.self,
        ],
        defaultSubcommand: AnalyzeCommand.self
    )
}
