import ArgumentParser
import DoctorCore
import Foundation

extension RuleSetting: ExpressibleByArgument {}
extension Severity: ExpressibleByArgument {}

struct RulesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "rules",
        abstract: "List, explain, or configure diagnostic rules in doctor.config.json.",
        discussion: """
        Examples:
          swift-doctor rules list
          swift-doctor rules list --category Build --tag spm
          swift-doctor rules explain build/third-party-source
          swift-doctor rules set build/oversized-module off
          swift-doctor rules category Build error
          swift-doctor rules ignore-tag macros
        """,
        subcommands: [
            ListRules.self,
            ExplainRule.self,
            SetRule.self,
            EnableRule.self,
            DisableRule.self,
            SetCategory.self,
            IgnoreTag.self,
            UnignoreTag.self,
            ExportDocs.self,
        ],
        defaultSubcommand: ListRules.self
    )

    struct ListRules: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "list",
            abstract: "List registered rules with their pillar, default severity, tags, and configured state."
        )

        @Argument(help: "Optional project directory to inspect effective configuration from.")
        var path: String = "."

        @Option(name: .long, help: "Filter by pillar (Build, Performance, Correctness, Architecture, Security, Accessibility).")
        var category: String?

        @Option(name: .long, help: "Filter by domain tag (e.g. spm, xcode, ci, incremental).")
        var tag: String?

        @Flag(name: .long, help: "Show only rules whose state is overridden by doctor.config.json.")
        var configured = false

        @Flag(name: .long, help: "Output rule metadata as JSON.")
        var json = false

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            let registry = RuleRegistry.default
            let pillarFilter: Pillar?
            if let category {
                guard let parsed = Pillar.parse(category) else {
                    let valid = Pillar.allCases.map(\.rawValue).joined(separator: ", ")
                    var stderr = StandardError()
                    print("error: Unknown category '\(category)'. Valid categories: \(valid).", to: &stderr)
                    throw ExitCode(1)
                }
                pillarFilter = parsed
            } else {
                pillarFilter = nil
            }

            let config = try DoctorConfig.load(startingAt: Paths.absolute(path))
            var rules = registry.filtered(category: pillarFilter, tag: tag)
            if configured {
                rules = rules.filter { rule in
                    let effective = config.effectiveSetting(for: rule.metadata, registry: registry)
                    let defaultSetting: RuleSetting = rule.metadata.defaultEnabled
                        ? (rule.metadata.defaultSeverity == .error ? .error : .warn)
                        : .off
                    return effective != defaultSetting
                }
            }

            if json {
                let items: [JSONValue] = rules.map { rule in
                    let m = rule.metadata
                    let effective = config.effectiveSetting(for: m, registry: registry)
                    return .object([
                        ("id", .string(m.id)),
                        ("title", .string(m.title)),
                        ("category", .string(m.category.rawValue)),
                        ("defaultSeverity", .string(m.defaultSeverity.rawValue)),
                        ("effectiveSetting", .string(effective.rawValue)),
                        ("scored", .bool(m.scored)),
                        ("confidence", .string(m.confidence.rawValue)),
                        ("scopeSupport", .string(m.scopeSupport.rawValue)),
                        ("tags", .strings(m.tags)),
                        ("needs", .strings(m.needs.map(\.rawValue))),
                        ("docs", .string(m.docs)),
                    ])
                }
                print(JSONValue.object([("rules", .array(items))]).serialized(), terminator: "")
                return
            }

            if rules.isEmpty {
                print("No rules matched.")
                return
            }

            for rule in rules {
                let m = rule.metadata
                let effective = config.effectiveSetting(for: m, registry: registry)
                let scoredLabel = m.scored ? "scored" : "unscored"
                let tagsText = m.tags.joined(separator: ", ")
                print("\(m.id)  [\(m.category.rawValue) · \(effective.rawValue) · \(scoredLabel)]")
                print("  \(m.title) (tags: \(tagsText))")
            }
        }
    }

    struct ExplainRule: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "explain",
            abstract: "Explain a single rule's rationale, scoring behavior, inputs, and remediation."
        )

        @Argument(help: "Rule ID (e.g. build/third-party-source or third-party-source).")
        var rule: String

        @Flag(name: .long, help: "Output rule explanation as JSON.")
        var json = false

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            let registry = RuleRegistry.default
            guard let resolved = registry.rule(matching: rule) else {
                var stderr = StandardError()
                print("error: Unknown rule '\(rule)'. Run `swift-doctor rules list` to see available rules.", to: &stderr)
                throw ExitCode(1)
            }
            let m = resolved.metadata
            if json {
                let doc: JSONValue = .object([
                    ("id", .string(m.id)),
                    ("title", .string(m.title)),
                    ("category", .string(m.category.rawValue)),
                    ("defaultSeverity", .string(m.defaultSeverity.rawValue)),
                    ("scored", .bool(m.scored)),
                    ("confidence", .string(m.confidence.rawValue)),
                    ("scopeSupport", .string(m.scopeSupport.rawValue)),
                    ("tags", .strings(m.tags)),
                    ("needs", .strings(m.needs.map(\.rawValue))),
                    ("fixKinds", .strings(m.fixKinds)),
                    ("recommendation", .string(m.recommendation)),
                    ("explanation", .string(m.explanation)),
                    ("docs", .string(m.docs)),
                ])
                print(doc.serialized(), terminator: "")
                return
            }

            print("\(m.id) — \(m.title)")
            print("Pillar: \(m.category.rawValue) | Default: \(m.defaultSeverity.rawValue) | Confidence: \(m.confidence.rawValue) | Scored: \(m.scored ? "yes" : "no")")
            print("Scope: \(m.scopeSupport.rawValue) | Needs: \(m.needs.map(\.rawValue).joined(separator: ", ")) | Tags: \(m.tags.joined(separator: ", "))")
            print("")
            print(m.explanation)
            print("")
            print("Recommendation: \(m.recommendation)")
            print("Docs: \(m.docs)")
        }
    }

    struct SetRule: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "set",
            abstract: "Set a rule to off, warn, or error in doctor.config.json."
        )

        @Argument(help: "Rule ID (full or short name).")
        var rule: String

        @Argument(help: "Desired setting: off, warn, or error.")
        var setting: RuleSetting

        @Argument(help: "Project directory (defaults to current directory).")
        var path: String = "."

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            let registry = RuleRegistry.default
            guard let resolvedID = registry.resolveRuleID(rule) else {
                var stderr = StandardError()
                print("error: Unknown rule '\(rule)'. Run `swift-doctor rules list` to see available rules.", to: &stderr)
                throw ExitCode(1)
            }
            let updatedPath = try DoctorConfigEditor.setRule(resolvedID, setting: setting, in: Paths.absolute(path))
            print("Set \(resolvedID) = \(setting.rawValue) in \(updatedPath)")
        }
    }

    struct EnableRule: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "enable",
            abstract: "Enable a rule in doctor.config.json."
        )

        @Argument(help: "Rule ID (full or short name).")
        var rule: String

        @Option(name: .long, help: "Severity when enabling: warn or error (defaults to the rule's default severity).")
        var severity: Severity?

        @Argument(help: "Project directory (defaults to current directory).")
        var path: String = "."

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            let registry = RuleRegistry.default
            guard let resolved = registry.rule(matching: rule) else {
                var stderr = StandardError()
                print("error: Unknown rule '\(rule)'.", to: &stderr)
                throw ExitCode(1)
            }
            let effective = severity ?? resolved.metadata.defaultSeverity
            let setting: RuleSetting = effective == .error ? .error : .warn
            let updatedPath = try DoctorConfigEditor.setRule(resolved.metadata.id, setting: setting, in: Paths.absolute(path))
            print("Enabled \(resolved.metadata.id) (\(setting.rawValue)) in \(updatedPath)")
        }
    }

    struct DisableRule: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "disable",
            abstract: "Disable a rule (set to off) in doctor.config.json."
        )

        @Argument(help: "Rule ID (full or short name).")
        var rule: String

        @Argument(help: "Project directory (defaults to current directory).")
        var path: String = "."

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            let registry = RuleRegistry.default
            guard let resolvedID = registry.resolveRuleID(rule) else {
                var stderr = StandardError()
                print("error: Unknown rule '\(rule)'.", to: &stderr)
                throw ExitCode(1)
            }
            let updatedPath = try DoctorConfigEditor.setRule(resolvedID, setting: .off, in: Paths.absolute(path))
            print("Disabled \(resolvedID) in \(updatedPath)")
        }
    }

    struct SetCategory: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "category",
            abstract: "Set an entire pillar's default severity or disable it in doctor.config.json."
        )

        @Argument(help: "Pillar name (Build, Performance, Correctness, Architecture, Security, Accessibility).")
        var category: String

        @Argument(help: "Desired setting: off, warn, or error.")
        var setting: RuleSetting

        @Argument(help: "Project directory (defaults to current directory).")
        var path: String = "."

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            guard let pillar = Pillar.parse(category) else {
                let valid = Pillar.allCases.map(\.rawValue).joined(separator: ", ")
                var stderr = StandardError()
                print("error: Unknown category '\(category)'. Valid categories: \(valid).", to: &stderr)
                throw ExitCode(1)
            }
            let updatedPath = try DoctorConfigEditor.setCategory(pillar, setting: setting, in: Paths.absolute(path))
            print("Set category \(pillar.rawValue) = \(setting.rawValue) in \(updatedPath)")
        }
    }

    struct IgnoreTag: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "ignore-tag",
            abstract: "Add a tag to ignore.tags in doctor.config.json."
        )

        @Argument(help: "Domain tag to ignore (e.g. macros, codegen, swiftui).")
        var tag: String

        @Argument(help: "Project directory (defaults to current directory).")
        var path: String = "."

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            let updatedPath = try DoctorConfigEditor.ignoreTag(tag, in: Paths.absolute(path))
            print("Added tag '\(tag)' to ignore.tags in \(updatedPath)")
        }
    }

    struct UnignoreTag: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "unignore-tag",
            abstract: "Remove a tag from ignore.tags in doctor.config.json."
        )

        @Argument(help: "Domain tag to re-enable.")
        var tag: String

        @Argument(help: "Project directory (defaults to current directory).")
        var path: String = "."

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            let updatedPath = try DoctorConfigEditor.unignoreTag(tag, in: Paths.absolute(path))
            print("Removed tag '\(tag)' from ignore.tags in \(updatedPath)")
        }
    }

    struct ExportDocs: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "export-docs",
            abstract: "Generate the static documentation site (all 54 rule pages, schemas, corpus table, and llms.txt).",
            shouldDisplay: false
        )

        @Option(name: .long, help: ArgumentHelp("Output directory for generated docs.", valueName: "dir"))
        var out: String = "docs"

        @Option(name: .long, help: ArgumentHelp("Optional directory containing JSON Schema files.", valueName: "dir"))
        var schemas: String?

        @Flag(name: .long, inversion: .prefixedNo, help: "Force ANSI colors on or off.")
        var color: Bool?

        func run() throws {
            let output = try DocsGenerator.generate(
                into: Paths.absolute(out),
                registry: .default,
                schemasDirectory: schemas.map { Paths.absolute($0) }
            )
            print("Generated \(output.totalFileCount) files (\(output.rulePageCount) rule pages + llms.txt) in \(output.outputDirectory)")
        }
    }
}
