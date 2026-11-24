import ArgumentParser
import DoctorCore

@main
struct SwiftDoctorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swift-doctor",
        abstract: "Diagnose health and build issues in Swift and Xcode projects.",
        discussion: """
        Reads a repository's project description and package manifests and reports what a \
        scheme compiles. Pre-release: rules are not implemented yet. Nothing is built, and \
        nothing is downloaded unless --fetch is passed.
        """,
        version: SwiftDoctor.version,
        subcommands: [AnalyzeCommand.self, ModelCommand.self],
        defaultSubcommand: AnalyzeCommand.self
    )
}
