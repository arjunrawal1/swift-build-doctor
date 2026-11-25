import ArgumentParser
import DoctorCore
import Foundation

struct WhyCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "why",
        abstract: "Show full evidence, source code frame, scoring math, and step-by-step fix guidance for one finding.",
        discussion: """
        Examples:
          swift-doctor why 1 ./MyApp --scheme App
          swift-doctor why Sources/App/FeedView.swift:42 ./MyApp --scheme App
          swift-doctor why build/third-party-source::lottie-ios ./MyApp
          swift-doctor why build/debug-settings::only-active-arch --json
        """
    )

    @Argument(help: "File:line location (e.g. Sources/App/View.swift:42), finding ID, fingerprint prefix, or 1-based rank index.")
    var identifier: String

    @Argument(help: "Repository directory, XcodeGen spec, or .xcodeproj path.")
    var path: String = "."

    @Option(name: .long, help: "Scheme(s) or target(s) to analyze.")
    var scheme: [String] = []

    @Option(name: .long, help: "Build configuration (default: Debug).")
    var configuration: String?

    @Option(name: .long, help: "Explicit XcodeGen spec or .xcodeproj path.")
    var project: String?

    @Option(name: .long, help: "Directory of SwiftPM checkouts.")
    var checkouts: String?

    @Flag(name: .long, help: "Output finding details as JSON.")
    var json = false

    @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
    var color: Bool?

    func run() throws {
        do {
            let (rootDir, explicitProject) = AnalyzeCommand.resolveProjectLocation(path: path, explicitProject: project)
            let config = try DoctorConfig.load(startingAt: rootDir)
            let effectiveConfigName = configuration ?? config.configuration ?? "Debug"

            var loaderOptions = ModelLoader.Options(root: rootDir)
            loaderOptions.project = explicitProject
            loaderOptions.configuration = effectiveConfigName
            loaderOptions.checkouts = checkouts.map { Paths.absolute($0) }
            let model = try ModelLoader.load(loaderOptions)

            let schemes: [String]
            if !scheme.isEmpty {
                schemes = scheme.flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            } else if let configured = config.schemes, !configured.isEmpty {
                schemes = configured
            } else if !model.schemeNames.isEmpty {
                schemes = model.schemeNames
            } else {
                throw DoctorError("\(model.project.name) has no schemes and no targets.")
            }

            let engine = AnalysisEngine(registry: .default)
            let report = try engine.analyze(
                model: model,
                schemes: schemes,
                configuration: effectiveConfigName,
                config: config,
                options: AnalysisEngine.Options(gitHistory: GitHistory.load(root: model.root))
            )

            let active = report.diagnostics.filter { !$0.accepted }
            let match: AnnotatedFinding?
            if let rank = Int(identifier), rank >= 1, rank <= active.count {
                match = active[rank - 1]
            } else if let (filePart, lineNum) = Self.parseFileLine(identifier) {
                match = report.diagnostics.first { item in
                    guard let path = item.finding.filePath, let line = item.finding.line else { return false }
                    let end = item.finding.endLine ?? line
                    let pathMatches = path == filePart || path.hasSuffix("/" + filePart)
                    return pathMatches && lineNum >= line && lineNum <= end
                } ?? report.diagnostics.first { item in
                    guard let path = item.finding.filePath, let line = item.finding.line else { return false }
                    return (path == filePart || path.hasSuffix("/" + filePart)) && abs(line - lineNum) <= 2
                }
            } else {
                match = report.diagnostics.first {
                    $0.finding.id == identifier
                        || $0.finding.fingerprint.hasPrefix(identifier)
                        || $0.finding.rule == identifier
                }
            }

            guard let found = match else {
                var stderr = StandardError()
                print("error: No finding matched '\(identifier)'.", to: &stderr)
                throw ExitCode(1)
            }

            if json {
                print(JSONReport.diagnosticJSON(found, includeScheme: true).serialized(), terminator: "")
                return
            }

            let f = found.finding
            print("\(f.title)")
            print("ID: \(f.id)  (fingerprint: \(f.fingerprint))")
            print("Rule: \(f.rule) | Pillar: \(f.category.rawValue) | Severity: \(f.severity.rawValue) | Confidence: \(f.confidence.rawValue)")
            if found.accepted {
                print("Status: accepted\(found.acceptedReason.map { " (\($0))" } ?? "")")
            }
            print("")
            print(f.message)
            if let filePath = f.filePath, let line = f.line,
               let frame = CodeFrameRenderer.render(
                   filePath: filePath,
                   line: line,
                   column: f.column,
                   endLine: f.endLine,
                   redactSecrets: f.rule == "security/hardcoded-secret",
                   projectRoot: model.root
               )
            {
                print("")
                print(frame)
            }
            print("")
            if let impact = f.scoreImpact {
                print("Score impact: -\(String(format: "%.1f", impact.headlinePoints)) headline pts (-\(String(format: "%.1f", impact.pillarPoints)) pillar pts, confidence factor \(String(format: "%.1f", impact.confidenceFactor)))")
            } else if let reason = f.notScoredReason {
                print("Score impact: not scored (\(reason))")
            }
            if let evidence = f.evidence {
                print("")
                print("Evidence:")
                print(evidence.serialized(), terminator: "")
            }
            if !f.locations.isEmpty {
                print("")
                print("Locations:")
                for loc in f.locations {
                    print("  - \(loc)")
                }
            }
            print("")
            print("Fix (\(f.fix.kind)): \(f.fix.summary)")
            for (idx, step) in f.fix.steps.enumerated() {
                print("  \(idx + 1). \(step)")
            }
            print("")
            print("Docs: \(f.docs)")
        } catch let exit as ExitCode {
            throw exit
        } catch let error as DoctorError {
            var stderr = StandardError()
            print("error: \(error.message)", to: &stderr)
            throw ExitCode(1)
        }
    }

    static func parseFileLine(_ input: String) -> (file: String, line: Int)? {
        guard !input.contains("::"), let colon = input.lastIndex(of: ":") else {
            return nil
        }
        let filePart = String(input[..<colon])
        let linePart = String(input[input.index(after: colon)...])
        guard !filePart.isEmpty, let lineNum = Int(linePart), lineNum >= 1 else {
            return nil
        }
        return (filePart, lineNum)
    }
}
