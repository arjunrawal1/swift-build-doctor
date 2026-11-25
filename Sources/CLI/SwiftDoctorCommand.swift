import ArgumentParser
import DoctorCore

@main
struct SwiftDoctorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swift-doctor",
        abstract: "Diagnose build, performance, correctness, architecture, security, and accessibility issues in Swift and Xcode projects.",
        discussion: """
        Local, deterministic, offline-by-default health scanner for Swift and Xcode repositories.
        Computes a unified 0-100 health score and ranked, actionable findings without building the project
        or downloading anything unless --fetch or --online is passed.

        Examples:
          swift-doctor
          swift-doctor ./MyApp --scheme App --verbose
          swift-doctor ./MyApp --scheme App --build-log ci-build.log
          swift-doctor measure ./MyApp --scheme App --print
          swift-doctor rules list --category Build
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
