import ArgumentParser
import DoctorCore
import Foundation

enum OutputFormat: String, ExpressibleByArgument, CaseIterable {
    case terminal
    case json
}

/// The options that say what to read. Shared by every command that analyses a repository.
struct InputOptions: ParsableArguments {
    @Argument(help: "The repository to read. An XcodeGen spec or an .xcodeproj can be named directly.")
    var path: String = "."

    @Option(help: "The scheme whose build is analysed. A target name works too.")
    var scheme: String?

    @Option(help: "The build configuration.")
    var configuration: String = "Debug"

    @Option(help: ArgumentHelp("The XcodeGen spec or .xcodeproj to read, when the repository has several.", valueName: "path"))
    var project: String?

    @Option(help: ArgumentHelp("A directory of package checkouts, such as SourcePackages/checkouts.", valueName: "dir"))
    var checkouts: String?

    @Flag(help: "Download the packages pinned in Package.resolved. With --checkouts, into that directory.")
    var fetch = false

    @Option(help: "The output format.")
    var format: OutputFormat = .terminal

    /// Reads the repository and narrows it to the chosen scheme.
    func load() throws -> (model: BuildModel, summary: ScopeSummary) {
        var location = Paths.absolute(path)
        var explicitProject = project.map { Paths.absolute($0) }

        // `swift-doctor App.xcodeproj` and `swift-doctor project.yml` name the
        // project; the repository is the directory around it.
        let fileExtension = location.split(separator: ".").last.map(String.init) ?? ""
        let isPackageManifest = Paths.lastComponent(location) == "Package.swift"
        if (["xcodeproj", "yml", "yaml"].contains(fileExtension) || isPackageManifest),
           FileManager.default.fileExists(atPath: location)
        {
            if explicitProject == nil {
                explicitProject = location
            }
            location = Paths.parent(location)
        }

        // A relative --project is looked up from the working directory first, then from the
        // repository.
        if let project, !project.hasPrefix("/"), let absolute = explicitProject,
           !FileManager.default.fileExists(atPath: absolute) {
            let inRepository = Paths.join(location, project)
            if FileManager.default.fileExists(atPath: inRepository) {
                explicitProject = inRepository
            }
        }

        var options = ModelLoader.Options(root: location)
        options.project = explicitProject
        options.configuration = configuration
        options.checkouts = checkouts.map { Paths.absolute($0) }
        options.fetch = fetch
        let model = try ModelLoader.load(options)

        let schemeName = try scheme ?? chooseScheme(from: model)
        let scope = try model.scope(scheme: schemeName, configuration: configuration)
        return (model, ScopeSummary(model: model, scope: scope))
    }

    private func chooseScheme(from model: BuildModel) throws -> String {
        let names = model.schemeNames
        if names.count == 1 {
            return names[0]
        }
        guard !names.isEmpty else {
            throw DoctorError("\(model.project.name) has no schemes and no targets.")
        }
        guard format == .terminal, isatty(STDIN_FILENO) == 1, isatty(STDERR_FILENO) == 1 else {
            throw DoctorError("Choose a scheme with --scheme. Available: \(names.joined(separator: ", ")).")
        }
        var standardError = StandardError()
        print("Schemes in \(model.project.name):", to: &standardError)
        for (index, name) in names.enumerated() {
            print("  \(index + 1). \(name)", to: &standardError)
        }
        print("Scheme number or name: ", terminator: "", to: &standardError)
        guard let answer = readLine()?.trimmingCharacters(in: .whitespaces), !answer.isEmpty else {
            throw DoctorError("No scheme was chosen.")
        }
        if let number = Int(answer), names.indices.contains(number - 1) {
            return names[number - 1]
        }
        return answer
    }
}

struct StandardError: TextOutputStream {
    mutating func write(_ string: String) {
        FileHandle.standardError.write(Data(string.utf8))
    }
}

/// Runs a command body and turns a `DoctorError` into the tool's error output and exit code:
/// a message on standard error, or a JSON document on standard output, and exit code 2.
func reportingErrors(format: OutputFormat, _ body: () throws -> Void) throws {
    do {
        try body()
    } catch let error as DoctorError {
        switch format {
        case .terminal:
            var standardError = StandardError()
            print("error: \(error.message)", to: &standardError)
        case .json:
            print(ScopeReport.errorJSON(message: error.message, toolVersion: SwiftDoctor.version).serialized(), terminator: "")
        }
        throw ExitCode(2)
    }
}
