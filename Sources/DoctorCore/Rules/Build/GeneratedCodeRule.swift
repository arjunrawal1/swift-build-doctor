import Foundation

/// Flags large volumes of generated Swift code compiled inline within first-party modules.
public struct GeneratedCodeRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/generated-code",
        title: "Large generated Swift code compiled inline",
        category: .build,
        defaultSeverity: .warn,
        tags: ["codegen", "graphql", "protobuf", "cold-build"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: false,
        fixKinds: ["isolate-generated-code"],
        recommendation: "Isolate large generated Swift files (GraphQL, Protobuf, OpenAPI, SwiftGen) into dedicated modules or prune unused generated operations.",
        explanation: "Generated Swift files often contain tens of thousands of lines of repetitive structs and Codable conformances. Isolating them in dedicated modules keeps edits to hand-written app code from re-type-checking generated schemas."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        let minLines = context.config.thresholds.generatedCodeMinLines
        let totalLines = max(context.summary.totals.swiftLines, 1)

        var findings = [Finding]()
        let firstPartyModules = context.summary.scope.modules
            .compactMap { context.model.modules[$0] }
            .filter { $0.origin.isFirstParty }
            .sorted { $0.id < $1.id }

        for module in firstPartyModules {
            var generatedFiles = [(path: String, lines: Int)]()
            for source in module.sources where source.language == .swift {
                if GeneratedFileDetector.isGenerated(path: source.path) {
                    generatedFiles.append((source.path, context.summary.swiftLinesByFile[source.path] ?? 0))
                }
            }
            let generatedLines = generatedFiles.reduce(0) { $0 + $1.lines }
            guard generatedLines >= minLines else { continue }

            let share = Double(generatedLines) / Double(totalLines)
            let moduleTotalLines = max(context.summary.swiftLinesByModule[module.id] ?? generatedLines, 1)
            let moduleRatio = Double(generatedLines) / Double(moduleTotalLines)
            let relSample = generatedFiles
                .sorted { $0.lines > $1.lines }
                .prefix(8)
                .map { relativePath($0.path, root: context.model.root) }

            let evidence: JSONValue = .object([
                ("module", .string(module.id.description)),
                ("generatedFiles", .integer(generatedFiles.count)),
                ("generatedLines", .integer(generatedLines)),
                ("moduleTotalLines", .integer(moduleTotalLines)),
                ("moduleGeneratedRatio", .fraction(moduleRatio)),
                ("schemeShare", .fraction(share)),
                ("sampleFiles", .strings(Array(relSample))),
            ])

            let alreadyIsolated = moduleRatio >= 0.90
            let helpText: String
            let fix: FindingFix
            if alreadyIsolated {
                helpText = "Module \(module.id.name) is already dedicated to generated code; prune unused schema operations or split generated outputs by feature domain to shrink compile time."
                fix = FindingFix(
                    kind: "prune-generated-code",
                    summary: "Prune unused generated definitions in \(module.id.name) or split generated outputs by feature domain.",
                    steps: [
                        "Prune unused GraphQL operations/fragments, Protobuf messages, or asset entries from codegen inputs.",
                        "If unrelated targets depend on \(module.id.name), split generated outputs into narrower domain-specific targets.",
                        "Cache generated artifacts and skip re-running codegen when schema inputs are unchanged.",
                    ]
                )
            } else {
                helpText = "Keep generated code in its own stable package target, prune unused schema operations, and avoid re-running codegen when inputs have not changed."
                fix = FindingFix(
                    kind: "isolate-generated-code",
                    summary: "Isolate generated Swift files from \(module.id.name) or prune unused generated definitions.",
                    steps: [
                        "Move generated files into a dedicated local package target with minimal dependencies.",
                        "Prune unused GraphQL fragments, Protobuf messages, or asset entries from codegen inputs.",
                        "Cache generated artifacts when schema files are unchanged.",
                    ]
                )
            }

            findings.append(Finding(
                id: "\(metadata.id)::\(FindingID.slug(module.id.description))",
                rule: metadata.id,
                severity: .warn,
                category: .build,
                tags: metadata.tags,
                scopeKind: .wholeScheme,
                fileContext: .generated,
                target: module.id.name,
                title: "\(module.id.name) compiles \(generatedLines) lines of generated Swift (\(String(format: "%.1f%%", share * 100.0)) of scheme)",
                message: "Module \(module.id.description) contains \(generatedFiles.count) generated Swift files totaling \(generatedLines) lines (\(String(format: "%.0f%%", moduleRatio * 100.0)) of the module, \(String(format: "%.1f%%", share * 100.0)) of the scheme).",
                help: helpText,
                confidence: .high,
                evidence: evidence,
                cost: FindingCost(
                    cold: ColdCost(workShare: share, basis: "generated-swift-lines", note: "Structural hotspot")
                ),
                notScoredReason: "structural hotspot; reducing or isolating generated code is an architectural trade-off",
                fix: fix,
                docs: metadata.docs,
                locations: Array(relSample),
                totalLocationCount: generatedFiles.count
            ))
        }

        findings.sort { lhs, rhs in
            let lShare = lhs.cost?.cold?.workShare ?? 0
            let rShare = rhs.cost?.cold?.workShare ?? 0
            if lShare != rShare { return lShare > rShare }
            return lhs.id < rhs.id
        }

        return RuleOutput(findings: findings)
    }

    private func relativePath(_ path: String, root: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}
