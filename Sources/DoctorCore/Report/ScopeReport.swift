import Foundation

/// The report of the default command: what was read and what the scheme compiles.
public enum ScopeReport {
    public static let schemaVersion = 1

    // MARK: Terminal

    public static func terminal(model: BuildModel, summary: ScopeSummary) -> String {
        var lines = [String]()
        lines.append("swift-build-doctor · \(model.project.name) · scheme \"\(summary.scope.scheme.name)\" · \(summary.scope.configuration)")
        lines.append("")

        var rows = [[String]]()
        rows.append(["Read", readLine(model: model, summary: summary)])
        rows.append(["Compiles", compilesLine(summary: summary)])
        for note in notes(model: model, summary: summary) {
            rows.append(["Note", note])
        }
        lines.append(Formatting.table(rows))
        lines.append("")
        lines.append("No rules are implemented yet. `swift-build-doctor model` lists the modules and files behind these numbers.")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func readLine(model: BuildModel, summary: ScopeSummary) -> String {
        var parts = [String]()
        let main = model.displayPath(model.project.path)
        let includes = model.project.files.count - 1
        parts.append(includes > 0 ? "\(main) and \(Formatting.count(includes, "include"))" : main)

        let local = model.packages.filter { $0.origin == .localPackage }.count
        let remote = model.packages.filter { $0.origin == .remotePackage }.count
        if local > 0 {
            parts.append(Formatting.count(local, "local package"))
        }
        if remote > 0 {
            parts.append(Formatting.count(remote, "remote package"))
        }
        return parts.joined(separator: ", ")
    }

    private static func compilesLine(summary: ScopeSummary) -> String {
        var line = "\(Formatting.count(summary.totals.swiftFiles, "Swift file")), \(Formatting.lines(summary.totals.swiftLines)) \(summary.totals.swiftLines == 1 ? "line" : "lines"), \(Formatting.count(summary.modules.count, "module"))"
        if summary.totals.cFamilyFiles > 0 {
            line += ", plus \(Formatting.count(summary.totals.cFamilyFiles, "C-family file"))"
        }
        if (summary.byOrigin[.remotePackage]?.swiftLines ?? 0) > 0 {
            line += "; \(Formatting.percent(summary.thirdPartyShareOfSwiftLines)) of lines are third-party"
        }
        return line
    }

    /// Things that make the numbers above incomplete, most important first.
    static func notes(model: BuildModel, summary: ScopeSummary) -> [String] {
        var notes = [String]()
        let missing = summary.missingPackages
        if !missing.isEmpty {
            let names = missing.prefix(5).joined(separator: ", ") + (missing.count > 5 ? ", ..." : "")
            notes.append("\(Formatting.count(missing.count, "package")) this scheme uses \(missing.count == 1 ? "has" : "have") no sources on disk and \(missing.count == 1 ? "is" : "are") not counted: \(names). Pass --checkouts or --fetch.")
        }
        let unmatched = summary.unresolvedDependencies.filter { dependency in
            dependency.dependency.package.map { !missing.contains($0) } ?? true
        }
        if !unmatched.isEmpty {
            notes.append("\(Formatting.count(unmatched.count, "dependency", "dependencies")) could not be matched to a module. `swift-build-doctor model --list unresolved` lists them.")
        }
        let unknown = summary.scope.scheme.unknownTargets
        if !unknown.isEmpty {
            notes.append("The scheme also builds \(unknown.joined(separator: ", ")), which \(unknown.count == 1 ? "is not a target" : "are not targets") of this project and \(unknown.count == 1 ? "is" : "are") left out.")
        }
        notes += model.diagnostics.map(\.message)
        return notes
    }

    // MARK: JSON

    public static func json(model: BuildModel, summary: ScopeSummary, toolVersion: String) -> JSONValue {
        func statistics(_ origins: [ModuleOrigin]) -> JSONValue {
            let total = origins.reduce(SourceStatistics()) { $0 + (summary.byOrigin[$1] ?? SourceStatistics()) }
            let modules = summary.modules.filter { origins.contains($0.origin) }.count
            return .object([
                ("modules", .integer(modules)),
                ("swift_files", .integer(total.swiftFiles)),
                ("swift_lines", .integer(total.swiftLines)),
                ("c_family_files", .integer(total.cFamilyFiles)),
            ])
        }

        let scope = JSONValue.object([
            ("project", .object([
                ("kind", .string(model.project.kind.rawValue)),
                ("name", .string(model.project.name)),
                ("path", .string(model.displayPath(model.project.path))),
                ("files", .strings(model.project.files.map(model.displayPath))),
            ])),
            ("scheme", .string(summary.scope.scheme.name)),
            ("configuration", .string(summary.scope.configuration)),
            ("targets", .strings(summary.scope.scheme.targets.map(\.name))),
            ("modules", .integer(summary.modules.count)),
            ("swift_files", .integer(summary.totals.swiftFiles)),
            ("unique_swift_files", .integer(summary.uniqueSwiftFiles)),
            ("swift_lines", .integer(summary.totals.swiftLines)),
            ("c_family_files", .integer(summary.totals.cFamilyFiles)),
            ("files_in_several_modules", .integer(summary.filesInSeveralModules)),
            ("first_party", statistics([.project, .localPackage])),
            ("third_party", statistics([.remotePackage])),
            ("third_party_share_of_swift_lines", .fraction(summary.thirdPartyShareOfSwiftLines)),
            ("packages", .object([
                ("local", .integer(model.packages.filter { $0.origin == .localPackage }.count)),
                ("remote", .integer(model.packages.filter { $0.origin == .remotePackage }.count)),
                ("missing", .strings(summary.missingPackages)),
                ("manifests", .string(model.packages.contains(where: \.isApproximate) ? "approximate" : "evaluated")),
            ])),
        ])

        return .object([
            ("schema_version", .integer(schemaVersion)),
            ("ok", true),
            ("tool", .object([("name", "swift-build-doctor"), ("version", .string(toolVersion))])),
            ("scope", scope),
            ("notes", .strings(notes(model: model, summary: summary))),
            ("findings", .array([])),
        ])
    }

    /// The document printed when the command fails and JSON was asked for.
    public static func errorJSON(message: String, toolVersion: String) -> JSONValue {
        .object([
            ("schema_version", .integer(schemaVersion)),
            ("ok", false),
            ("tool", .object([("name", "swift-build-doctor"), ("version", .string(toolVersion))])),
            ("error", .object([("message", .string(message))])),
        ])
    }
}

/// The listings of the `model` command.
public enum ModelListing {
    public enum Kind: String, CaseIterable, Sendable {
        case modules, packages, files, schemes, unresolved
    }

    public static func text(_ kind: Kind, model: BuildModel, summary: ScopeSummary) -> String {
        switch kind {
        case .modules:
            var rows = [["MODULE", "ORIGIN", "KIND", "SWIFT FILES", "SWIFT LINES", "C FILES"]]
            for module in summary.modules {
                rows.append([
                    module.id.description, module.origin.rawValue, module.kind.rawValue,
                    Formatting.grouped(module.statistics.swiftFiles),
                    Formatting.grouped(module.statistics.swiftLines),
                    Formatting.grouped(module.statistics.cFamilyFiles),
                ])
            }
            rows.append([
                "Total: \(Formatting.count(summary.modules.count, "module"))", "", "",
                Formatting.grouped(summary.totals.swiftFiles),
                Formatting.grouped(summary.totals.swiftLines),
                Formatting.grouped(summary.totals.cFamilyFiles),
            ])
            return Formatting.table(rows, rightAligned: [3, 4, 5]) + "\n"
        case .packages:
            var rows = [["PACKAGE", "ORIGIN", "VERSION", "MODULES", "SWIFT FILES", "SWIFT LINES", "C FILES"]]
            for package in summary.packages {
                rows.append([
                    package.identity, package.origin.rawValue, package.version ?? "-",
                    Formatting.grouped(package.modules),
                    Formatting.grouped(package.statistics.swiftFiles),
                    Formatting.grouped(package.statistics.swiftLines),
                    Formatting.grouped(package.statistics.cFamilyFiles),
                ])
            }
            return Formatting.table(rows, rightAligned: [3, 4, 5, 6]) + "\n"
        case .files:
            var lines = [String]()
            for id in summary.scope.modules {
                for source in model.modules[id]?.sources ?? [] {
                    lines.append("\(id)\t\(model.displayPath(source.path))")
                }
            }
            return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
        case .schemes:
            var rows = [["SCHEME", "BUILDS"]]
            for scheme in model.schemes {
                rows.append([scheme.name, scheme.targets.map(\.name).joined(separator: ", ")])
            }
            return Formatting.table(rows) + "\n"
        case .unresolved:
            var rows = [[String]]()
            for unresolved in summary.unresolvedDependencies {
                let package = unresolved.dependency.package
                let reason = package.map { summary.missingPackages.contains($0) ? "package \($0) has no sources on disk" : "package \($0) has no such product, or could not be read" } ?? "no module or product with this name"
                rows.append([unresolved.module.description, unresolved.dependency.name, reason])
            }
            return rows.isEmpty ? "" : Formatting.table([["MODULE", "DEPENDS ON", "PROBLEM"]] + rows) + "\n"
        }
    }

    public static func json(model: BuildModel, summary: ScopeSummary, toolVersion: String) -> JSONValue {
        let scoped = Set(summary.scope.modules)
        let modules = summary.modules.map { entry -> JSONValue in
            let module = model.modules[entry.id]!
            return .object([
                ("id", .string(entry.id.description)),
                ("name", .string(entry.id.name)),
                ("package", .optional(entry.id.package)),
                ("origin", .string(entry.origin.rawValue)),
                ("kind", .string(entry.kind.rawValue)),
                ("platform", .optional(module.platform)),
                ("swift_files", .integer(entry.statistics.swiftFiles)),
                ("swift_lines", .integer(entry.statistics.swiftLines)),
                ("c_family_files", .integer(entry.statistics.cFamilyFiles)),
                ("dependencies", .strings(module.dependencies.map(\.module).filter(scoped.contains).map(\.description))),
                ("unresolved_dependencies", .strings(module.unresolvedDependencies.map(\.name))),
                ("sources", .strings(module.sources.map { model.displayPath($0.path) })),
            ])
        }
        let packages = summary.packages.map { package -> JSONValue in
            .object([
                ("identity", .string(package.identity)),
                ("origin", .string(package.origin.rawValue)),
                ("version", .optional(package.version)),
                ("modules", .integer(package.modules)),
                ("swift_files", .integer(package.statistics.swiftFiles)),
                ("swift_lines", .integer(package.statistics.swiftLines)),
                ("c_family_files", .integer(package.statistics.cFamilyFiles)),
            ])
        }
        let schemes = model.schemes.map { scheme -> JSONValue in
            .object([("name", .string(scheme.name)), ("targets", .strings(scheme.targets.map(\.name)))])
        }
        guard case let .object(report) = ScopeReport.json(model: model, summary: summary, toolVersion: toolVersion) else {
            return .null
        }
        return .object(report.filter { $0.key != "findings" } + [
            ("schemes", .array(schemes)),
            ("packages", .array(packages)),
            ("modules", .array(modules)),
        ])
    }
}
