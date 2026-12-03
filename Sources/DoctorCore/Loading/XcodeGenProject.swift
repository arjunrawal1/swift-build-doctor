import Foundation
import PathKit
import ProjectSpec
import XcodeGenKit
import XcodeProj

/// Turns an XcodeGen spec into the Xcode project XcodeGen would write, without writing it.
enum XcodeGenProject {
    struct Generated {
        let xcodeproj: XcodeProj
        let name: String
        /// The directory the generated project would be in; its paths are relative to it.
        let directory: String
        /// The spec and every spec it includes.
        let specFiles: [String]
        let diagnostics: [Diagnostic]
    }

    static func generate(specPath: String, environment: [String: String]) throws -> Generated {
        var project: Project
        do {
            let spec = try SpecFile(path: Path(specPath), variables: environment)
            project = try Project(spec: spec)
        } catch {
            throw DoctorError("Could not read the XcodeGen spec \(specPath): \(describe(error))")
        }

        let diagnostics = try makeGeneratable(&project, specPath: specPath)
        do {
            let xcodeproj = try ProjectGenerator(project: project).generateXcodeProject(userName: "swift-build-doctor")
            return Generated(
                xcodeproj: xcodeproj,
                name: project.name,
                directory: Paths.normalize(project.basePath.absolute().string),
                specFiles: specFiles(from: specPath),
                diagnostics: diagnostics
            )
        } catch {
            throw DoctorError("Could not generate the project that \(specPath) describes: \(describe(error))")
        }
    }

    /// Checks the spec the way the `xcodegen` command does before generating, because the
    /// generator itself stops the process on an invalid spec.
    ///
    /// Paths that do not exist are a special case: files that a script creates before the
    /// project is generated are often not committed. They are taken out of the project and
    /// reported, instead of stopping the analysis.
    private static func makeGeneratable(_ project: inout Project, specPath: String) throws -> [Diagnostic] {
        var diagnostics = [Diagnostic]()
        let basePath = project.basePath

        project.targets = project.targets.map { target in
            var target = target
            for index in target.sources.indices where !target.sources[index].optional {
                if !(basePath + target.sources[index].path).exists {
                    target.sources[index].optional = true
                    diagnostics.append(Diagnostic("Target \(target.name) lists the source path \(target.sources[index].path), which does not exist. It is left out."))
                }
            }
            for (config, file) in target.configFiles where !(basePath + file).exists {
                target.configFiles[config] = nil
                diagnostics.append(Diagnostic("Target \(target.name) uses the configuration file \(file), which does not exist. Its settings are not read."))
            }
            return target
        }
        for (config, file) in project.configFiles where !(basePath + file).exists {
            project.configFiles[config] = nil
            diagnostics.append(Diagnostic("The project uses the configuration file \(file), which does not exist. Its settings are not read."))
        }
        project.fileGroups.removeAll { !(basePath + $0).exists }

        do {
            try project.validate()
        } catch let error as SpecValidationError {
            // Whatever the generator does not need to exist on disk is let through.
            let blocking = error.errors.filter { error in
                switch error {
                case .invalidBuildScriptPath, .invalidLocalPackage: return false
                default: return true
                }
            }
            if !blocking.isEmpty {
                let details = blocking.map(\.description).sorted().prefix(5).joined(separator: "; ")
                let more = blocking.count > 5 ? "; and \(blocking.count - 5) more" : ""
                throw DoctorError("\(specPath) is not a valid XcodeGen spec: \(details)\(more)")
            }
        }
        return diagnostics
    }

    private static func describe(_ error: Error) -> String {
        String(describing: error)
    }

    /// The spec at `path` followed by its includes, depth first, each listed once.
    private static func specFiles(from path: String) -> [String] {
        var files = [String]()
        func visit(_ path: String) {
            guard !files.contains(path) else { return }
            files.append(path)
            guard let dictionary = try? loadYamlDictionary(path: Path(path)) else { return }
            let includes: [Any]
            switch dictionary["include"] {
            case let list as [Any]: includes = list
            case let single?: includes = [single]
            case nil: includes = []
            }
            for include in includes {
                let relative = include as? String ?? (include as? [String: Any])?["path"] as? String
                if let relative {
                    let included = Paths.join(Paths.parent(path), relative)
                    if Paths.isFile(included) {
                        visit(included)
                    }
                }
            }
        }
        visit(path)
        return files
    }
}
