import ArgumentParser
import DoctorCore

extension ModelListing.Kind: ExpressibleByArgument {}

struct ModelCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "model",
        abstract: "List the modules, packages or files that a scheme builds.",
        discussion: "With --format json, prints everything at once: schemes, packages, and every module with its dependencies and source files."
    )

    @OptionGroup var input: InputOptions

    @Option(help: "What to list.")
    var list: ModelListing.Kind = .modules

    @Flag(name: .long, help: "Emit JSON output (alias for --format json).")
    var json = false

    @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
    var color: Bool?

    func run() throws {
        let effectiveFormat: OutputFormat = json ? .json : input.format
        try reportingErrors(format: effectiveFormat) {
            let (model, summary) = try input.load()
            switch effectiveFormat {
            case .terminal:
                print(ModelListing.text(list, model: model, summary: summary), terminator: "")
            case .json:
                print(ModelListing.json(model: model, summary: summary, toolVersion: SwiftDoctor.version).serialized(), terminator: "")
            }
        }
    }
}
