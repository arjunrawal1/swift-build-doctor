import Foundation

/// Flags source files compiled directly by more than one target in the analyzed scheme.
public struct DuplicateCompilationRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/duplicate-compilation",
        title: "Source files compiled by multiple targets",
        category: .build,
        defaultSeverity: .warn,
        tags: ["xcode", "spm", "cold-build", "incremental"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["move-files-to-package"],
        recommendation: "Move shared source files into a single shared framework or local Swift package target so each file compiles once.",
        explanation: "Adding the same source file to multiple Xcode targets (for example an app target and an app extension) compiles and type-checks it separately for every target on every build, and risks subtle behavior divergence when target macros differ."
    )

    /// Skip trivial duplicate groups (such as tiny 1-3 line extension entry points) that add negligible work.
    public static let minExtraSwiftLines = 20

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        var ownersByPath = [String: (language: SourceLanguage, targets: Set<String>)]()
        for id in context.summary.scope.modules {
            guard let module = context.model.modules[id] else { continue }
            for source in module.sources {
                var entry = ownersByPath[source.path] ?? (source.language, [])
                entry.targets.insert(module.id.name)
                ownersByPath[source.path] = entry
            }
        }

        // Group duplicated files by their exact sorted target set.
        var groups = [[String]: [(path: String, language: SourceLanguage, lines: Int)]]()
        for (path, entry) in ownersByPath where entry.targets.count > 1 {
            let sortedTargets = entry.targets.sorted()
            let lines = entry.language == .swift ? (context.summary.swiftLinesByFile[path] ?? 0) : 0
            groups[sortedTargets, default: []].append((path, entry.language, lines))
        }

        guard !groups.isEmpty else {
            return RuleOutput(findings: [])
        }

        let totalLines = max(context.summary.totals.swiftLines, 1)
        let sortedGroups = groups.sorted { lhs, rhs in
            let lhsExtra = lhs.value.reduce(0) { $0 + $1.lines * (lhs.key.count - 1) }
            let rhsExtra = rhs.value.reduce(0) { $0 + $1.lines * (rhs.key.count - 1) }
            if lhsExtra != rhsExtra { return lhsExtra > rhsExtra }
            return lhs.key.lexicographicallyPrecedes(rhs.key)
        }

        let findings: [Finding] = sortedGroups.compactMap { targets, files in
            let sortedFiles = files.sorted { $0.path < $1.path }
            let extraLines = sortedFiles.reduce(0) { $0 + $1.lines * (targets.count - 1) }
            guard extraLines >= Self.minExtraSwiftLines else { return nil }
            let extraShare = Double(extraLines) / Double(totalLines)
            let relPaths = sortedFiles.map { relativePath($0.path, root: context.model.root) }
            let targetList = targets.joined(separator: ", ")
            let slug = FindingID.slug(targets.joined(separator: "-"))

            let evidence: JSONValue = .object([
                ("targets", .strings(targets)),
                ("duplicateFileCount", .integer(sortedFiles.count)),
                ("extraSwiftLines", .integer(extraLines)),
                ("extraShare", .fraction(extraShare)),
                ("sampleFiles", .strings(Array(relPaths.prefix(10)))),
            ])

            let (coldCost, coldTaskSeconds) = BuildCostCalibration.coldCost(
                share: extraShare,
                context: context,
                staticBasis: "duplicate-swift-lines",
                note: "Extra compilation copies across \(targets.count) targets"
            )

            let scoringInput = FindingScoringInput(
                coldWorkShare: extraShare,
                coldSeconds: coldTaskSeconds,
                position: .parallel,
                confidenceFactor: Confidence.high.scoreFactor
            )

            return Finding(
                id: "\(metadata.id)::\(slug)",
                rule: metadata.id,
                severity: .warn,
                category: .build,
                tags: metadata.tags,
                scopeKind: .wholeScheme,
                fileContext: .project,
                title: "\(sortedFiles.count) \(sortedFiles.count == 1 ? "file is" : "files are") compiled by \(targets.count) targets (\(targetList))",
                message: "\(sortedFiles.count) shared \(sortedFiles.count == 1 ? "file is" : "files are") compiled separately by \(targetList), adding \(extraLines) duplicate Swift lines (\(String(format: "%.1f%%", extraShare * 100.0)) of compiled Swift).",
                help: "Extract the shared files into a single local Swift package or framework target and link both targets against it.",
                confidence: .high,
                evidence: evidence,
                cost: FindingCost(
                    cold: coldCost,
                    incremental: IncrementalCost(note: "Editing any shared file recompiles it \(targets.count) times")
                ),
                scoringInput: scoringInput,
                fix: FindingFix(
                    kind: "move-files-to-package",
                    summary: "Move the \(sortedFiles.count) duplicated \(sortedFiles.count == 1 ? "file" : "files") into a shared local Swift package target.",
                    steps: [
                        "Create or choose a shared local Swift package target linked by \(targetList).",
                        "Move the duplicated source files into that target and remove them from individual target Compile Sources phases.",
                        "Import the shared module from each consuming target.",
                    ]
                ),
                docs: metadata.docs,
                locations: Array(relPaths.prefix(20)),
                totalLocationCount: relPaths.count
            )
        }

        return RuleOutput(findings: findings)
    }

    private func relativePath(_ path: String, root: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}
