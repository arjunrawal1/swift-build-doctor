import Foundation

/// Deterministic plan for `swift-doctor measure` clean + one-file-edit `xcodebuild` runs.
/// Lives in `DoctorCore` so command generation and edit-target selection are unit-testable on Linux and macOS.
public struct MeasurePlan: Sendable, Equatable {
    public let scheme: String
    public let configuration: String
    public let projectFlag: [String]
    public let derivedDataPath: String
    public let destination: String?
    public let thresholdMs: Int
    public let runIncremental: Bool
    /// Repository-relative path of the first-party Swift file selected for the deterministic one-file edit.
    public let editFileRelativePath: String?
    /// Absolute path of the file to touch for the incremental build.
    public let editFileAbsolutePath: String?

    public init(
        scheme: String,
        configuration: String,
        projectFlag: [String],
        derivedDataPath: String,
        destination: String?,
        thresholdMs: Int,
        runIncremental: Bool,
        editFileRelativePath: String?,
        editFileAbsolutePath: String?
    ) {
        self.scheme = scheme
        self.configuration = configuration
        self.projectFlag = projectFlag
        self.derivedDataPath = derivedDataPath
        self.destination = destination
        self.thresholdMs = thresholdMs
        self.runIncremental = runIncremental
        self.editFileRelativePath = editFileRelativePath
        self.editFileAbsolutePath = editFileAbsolutePath
    }

    public var otherSwiftFlagsSetting: String {
        "OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -warn-long-function-bodies=\(thresholdMs) -Xfrontend -warn-long-expression-type-checking=\(thresholdMs)"
    }

    /// Arguments to pass to `xcodebuild` for the clean cold build.
    public var cleanBuildArguments: [String] {
        baseArguments(actions: ["clean", "build"])
    }

    /// Arguments to pass to `xcodebuild` for the incremental one-file-edit build.
    public var incrementalBuildArguments: [String] {
        baseArguments(actions: ["build"])
    }

    private func baseArguments(actions: [String]) -> [String] {
        var args = [String]()
        args.append(contentsOf: projectFlag)
        args.append(contentsOf: ["-scheme", scheme, "-configuration", configuration])
        if let destination, !destination.isEmpty {
            args.append(contentsOf: ["-destination", destination])
        }
        args.append(contentsOf: ["-derivedDataPath", derivedDataPath])
        args.append("-showBuildTimingSummary")
        args.append(otherSwiftFlagsSetting)
        args.append(contentsOf: actions)
        return args
    }

    /// Shell-escaped printable command string for `--print`.
    public static func formatCommand(_ arguments: [String]) -> String {
        (["xcodebuild"] + arguments).map { shellQuote($0) }.joined(separator: " ")
    }

    /// Builds a deterministic `MeasurePlan` for the given model and scheme.
    public static func make(
        model: BuildModel,
        summary: ScopeSummary,
        derivedDataPath: String,
        destination: String? = nil,
        thresholdMs: Int = 300,
        runIncremental: Bool = true,
        gitHistory: GitHistory? = nil
    ) -> MeasurePlan {
        let projectFlag: [String]
        if model.project.kind == .xcodeproj {
            projectFlag = ["-project", model.project.path]
        } else {
            // Look for a generated .xcodeproj sibling if one exists alongside project.yml.
            let siblingProj = Paths.join(model.root, "\(model.project.name).xcodeproj")
            if FileManager.default.fileExists(atPath: siblingProj) {
                projectFlag = ["-project", siblingProj]
            } else {
                projectFlag = []
            }
        }

        let editAbs = runIncremental ? chooseEditTarget(model: model, summary: summary, gitHistory: gitHistory) : nil
        let rootPrefix = model.root.hasSuffix("/") ? model.root : model.root + "/"
        let editRel = editAbs.map { $0.hasPrefix(rootPrefix) ? String($0.dropFirst(rootPrefix.count)) : $0 }

        return MeasurePlan(
            scheme: summary.scope.scheme.name,
            configuration: summary.scope.configuration,
            projectFlag: projectFlag,
            derivedDataPath: derivedDataPath,
            destination: destination,
            thresholdMs: thresholdMs,
            runIncremental: runIncremental,
            editFileRelativePath: editRel,
            editFileAbsolutePath: editAbs
        )
    }

    /// Selects the most frequently committed non-test, non-generated first-party Swift file
    /// in the last 6 months (falling back to the lexicographically first production Swift file).
    public static func chooseEditTarget(
        model: BuildModel,
        summary: ScopeSummary,
        gitHistory: GitHistory?
    ) -> String? {
        let rootPrefix = model.root.hasSuffix("/") ? model.root : model.root + "/"
        var candidatesByRel = [String: String]()

        for id in summary.scope.modules {
            guard let module = model.modules[id],
                  module.origin.isFirstParty,
                  module.kind != .tests
            else { continue }
            for source in module.sources where source.language == .swift {
                guard !GeneratedFileDetector.isGenerated(path: source.path) else { continue }
                let rel = source.path.hasPrefix(rootPrefix) ? String(source.path.dropFirst(rootPrefix.count)) : source.path
                candidatesByRel[rel] = source.path
            }
        }

        guard !candidatesByRel.isEmpty else { return nil }

        if let history = gitHistory {
            var counts = [String: Int]()
            for commitFiles in history.commits {
                for file in Set(commitFiles) where candidatesByRel[file] != nil {
                    counts[file, default: 0] += 1
                }
            }
            if let best = counts.max(by: { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value < rhs.value }
                return lhs.key > rhs.key
            }) {
                return candidatesByRel[best.key]
            }
        }

        let firstRel = candidatesByRel.keys.sorted()[0]
        return candidatesByRel[firstRel]
    }

    private static func shellQuote(_ value: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-=:+@"))
        if !value.isEmpty && value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
