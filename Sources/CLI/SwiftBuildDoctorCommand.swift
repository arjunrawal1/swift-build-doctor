import ArgumentParser
import DoctorCore

@main
struct SwiftBuildDoctorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swift-build-doctor",
        abstract: "Finds what makes a Swift or Xcode build slow.",
        discussion: """
        Reads a repository's project description and package manifests and reports what a \
        scheme compiles. Pre-release: no rules are implemented yet. Nothing is built, and \
        nothing is downloaded unless --fetch is passed.
        """,
        version: SwiftBuildDoctor.version,
        subcommands: [AnalyzeCommand.self, ModelCommand.self],
        defaultSubcommand: AnalyzeCommand.self
    )
}
