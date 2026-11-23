import ArgumentParser
import DoctorCore

@main
struct SwiftBuildDoctorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swift-build-doctor",
        abstract: "Finds what makes a Swift or Xcode build slow.",
        discussion: "Pre-release. The analysis commands are not implemented yet.",
        version: SwiftBuildDoctor.version
    )

    func run() throws {
        print(Self.helpMessage())
    }
}
