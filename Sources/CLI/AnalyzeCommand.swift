import ArgumentParser
import DoctorCore

struct AnalyzeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "analyze",
        abstract: "Report what a scheme compiles. This is the default command."
    )

    @OptionGroup var input: InputOptions

    func run() throws {
        try reportingErrors(format: input.format) {
            let (model, summary) = try input.load()
            switch input.format {
            case .terminal:
                print(ScopeReport.terminal(model: model, summary: summary), terminator: "")
            case .json:
                print(ScopeReport.json(model: model, summary: summary, toolVersion: SwiftBuildDoctor.version).serialized(), terminator: "")
            }
        }
    }
}
