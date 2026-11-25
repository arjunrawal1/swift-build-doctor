import ArgumentParser
import DoctorCore
import Foundation

struct VersionCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "version",
        abstract: "Print swift-doctor version, platform, and architecture."
    )

    @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
    var color: Bool?

    func run() {
        #if os(macOS)
        let osName = "macOS"
        #elseif os(Linux)
        let osName = "Linux"
        #else
        let osName = "unknown"
        #endif

        #if arch(arm64)
        let archName = "arm64"
        #elseif arch(x86_64)
        let archName = "x86_64"
        #else
        let archName = "unknown"
        #endif

        print("swift-doctor \(SwiftDoctor.version) (\(osName) \(archName))")
    }
}
