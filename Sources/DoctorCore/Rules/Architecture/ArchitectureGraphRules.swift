import Foundation

// MARK: - 24. architecture/unused-dependency

public struct UnusedDependencyRule: Rule {
    public let metadata = RuleMetadata(
        id: "architecture/unused-dependency",
        title: "Declared target or package dependency is never imported",
        category: .architecture,
        defaultSeverity: .warn,
        tags: ["dead-code", "dependencies"],
        needs: [.projectModel, .sourceAST],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["remove-unused-dependency"],
        recommendation: "Remove unused package or target dependencies from Package.swift, project.yml, or .xcodeproj.",
        explanation: "Keeping unimported dependencies widens the module graph, lengthens incremental rebuild chains, and slows build planning."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        let model = context.model
        let (importsByModule, exportedImportsByModule) = resolveImportsByModule(context: context)
        var findings = [Finding]()

        for moduleID in context.summary.scope.modules {
            guard let module = model.modules[moduleID],
                  module.origin.isFirstParty,
                  module.kind != .tests,
                  module.kind != .aggregate,
                  module.kind != .bundle,
                  module.kind != .plugin
            else { continue }

            // Skip modules that have no Swift source files at all (e.g. ObjC-only or umbrella targets).
            let swiftSources = module.sources.filter { $0.language == .swift }
            guard !swiftSources.isEmpty else { continue }

            var importedModules = importsByModule[moduleID] ?? []
            // Also scan C-family files for `@import Name;` / `#import <Name/...>` if any exist.
            for cSource in module.sources where cSource.language == .cFamily {
                if let text = try? String(contentsOfFile: cSource.path, encoding: .utf8) {
                    importedModules.formUnion(extractObjCImports(from: text))
                }
            }

            // Normalize imported module names (hyphens <-> underscores).
            let normalizedImports = Set(importedModules.flatMap { [$0, $0.replacingOccurrences(of: "-", with: "_")] })
            let isHostBundle = (module.kind == .application || module.kind == .appExtension)
            let embeddedNames = Set(module.embeddedFrameworks)

            // Collect modules re-exported by any direct dependency that `module` actually imports.
            var reexportedByUsedDeps = Set<String>()
            for dep in module.dependencies {
                guard let depMod = model.modules[dep.module] else { continue }
                let normName = depMod.name.replacingOccurrences(of: "-", with: "_")
                if normalizedImports.contains(depMod.name) || normalizedImports.contains(normName) {
                    let reexports = transitiveReexports(of: dep.module, model: model, exportedByModule: exportedImportsByModule)
                    for r in reexports {
                        reexportedByUsedDeps.insert(r)
                        reexportedByUsedDeps.insert(r.replacingOccurrences(of: "-", with: "_"))
                    }
                }
            }

            for dep in module.dependencies where context.summary.scope.applies(dep.platforms, to: moduleID) {
                guard let targetMod = model.modules[dep.module] else { continue }
                // Skip non-code, linker-only, macro, plugin, binary, system, or app-extension targets.
                switch targetMod.kind {
                case .bundle, .plugin, .macro, .binary, .systemLibrary, .aggregate, .appExtension:
                    continue
                default:
                    break
                }
                if targetMod.sources.isEmpty { continue }

                // Host app / extension targets frequently link or embed dynamic frameworks and transitive
                // package products required at link/embed time even without a direct `import` in host files.
                if isHostBundle {
                    if model.dynamicModules.contains(dep.module)
                        || embeddedNames.contains(targetMod.name)
                        || targetMod.kind == .dynamicLibrary
                        || (targetMod.id.package != nil && isReachableViaOtherDependency(dep.module, of: module, model: model))
                    {
                        continue
                    }
                }

                let depName = targetMod.name
                let normalizedDep = depName.replacingOccurrences(of: "-", with: "_")
                if normalizedImports.contains(depName) || normalizedImports.contains(normalizedDep) {
                    continue
                }

                // Respect `@_exported import`:
                // 1. If `dep` re-exports a module that `module` imports, `dep` is supplying it.
                let depReexports = transitiveReexports(of: dep.module, model: model, exportedByModule: exportedImportsByModule)
                if depReexports.contains(where: { normalizedImports.contains($0) || normalizedImports.contains($0.replacingOccurrences(of: "-", with: "_")) }) {
                    continue
                }
                // 2. If another imported dependency already `@_exported import`s `dep`, `module` consumes `dep` via re-export.
                if reexportedByUsedDeps.contains(depName) || reexportedByUsedDeps.contains(normalizedDep) {
                    continue
                }

                // Determine manifest/project file location for this module.
                let manifestPath: String
                if let pkgID = moduleID.package,
                   let pkg = model.packages.first(where: { $0.identity == pkgID })
                {
                    manifestPath = model.displayPath(Paths.join(pkg.directory, "Package.swift"))
                } else {
                    manifestPath = model.displayPath(model.project.path)
                }

                findings.append(Finding(
                    id: "architecture/unused-dependency::\(FindingID.slug(module.name))-\(FindingID.slug(depName))",
                    rule: metadata.id,
                    severity: metadata.defaultSeverity,
                    category: metadata.category,
                    tags: metadata.tags,
                    scopeKind: .wholeScheme,
                    fileContext: .project,
                    filePath: manifestPath,
                    target: module.name,
                    title: "\(module.name) declares unused dependency \(depName)",
                    message: "Target `\(module.name)` declares a dependency on `\(depName)` (\(dep.module)), but none of its \(swiftSources.count) Swift \(swiftSources.count == 1 ? "file imports" : "files import") `\(depName)`.",
                    help: metadata.recommendation,
                    confidence: metadata.confidence,
                    evidence: .object([
                        ("module", .string(moduleID.description)),
                        ("dependency", .string(dep.module.description)),
                        ("manifest", .string(manifestPath)),
                    ]),
                    fix: FindingFix(
                        kind: "remove-unused-dependency",
                        summary: "Remove `\(depName)` from `\(module.name)`'s dependencies in `\(manifestPath)`.",
                        steps: [
                            "Remove `\(depName)` from `\(module.name)`'s dependency list in `\(manifestPath)`.",
                            "Build to confirm `\(depName)` is not linked purely for runtime side effects (e.g. crash reporters or Objective-C categories).",
                        ]
                    ),
                    locations: ["\(manifestPath) (\(module.name) -> \(depName))"]
                ))
            }
        }
        return RuleOutput(findings: findings)
    }

    private func resolveImportsByModule(context: RuleContext) -> (imports: [ModuleID: Set<String>], exported: [ModuleID: Set<String>]) {
        if let analysis = context.sourceAnalysis, !analysis.importsByModule.isEmpty {
            return (analysis.importsByModule, analysis.exportedImportsByModule)
        }
        var imports = [ModuleID: Set<String>]()
        var exported = [ModuleID: Set<String>]()
        for moduleID in context.summary.scope.modules {
            guard let module = context.model.modules[moduleID], module.origin.isFirstParty else { continue }
            var set = Set<String>()
            var exp = Set<String>()
            for source in module.sources where source.language == .swift {
                if let text = try? String(contentsOfFile: source.path, encoding: .utf8) {
                    let parsed = ParsedSourceFile(
                        path: source.path,
                        displayPath: context.model.displayPath(source.path),
                        content: text,
                        fileContext: .production
                    )
                    set.formUnion(parsed.imports)
                    exp.formUnion(parsed.exportedImports)
                }
            }
            imports[moduleID] = set
            exported[moduleID] = exp
        }
        return (imports, exported)
    }

    private func transitiveReexports(
        of root: ModuleID,
        model: BuildModel,
        exportedByModule: [ModuleID: Set<String>]
    ) -> Set<String> {
        var result = Set<String>()
        var queue = [root]
        var visited = Set<ModuleID>()
        while let current = queue.popLast() {
            guard visited.insert(current).inserted else { continue }
            let direct = exportedByModule[current] ?? []
            result.formUnion(direct)
            if let mod = model.modules[current] {
                for dep in mod.dependencies {
                    if let depMod = model.modules[dep.module],
                       direct.contains(depMod.name) || direct.contains(depMod.name.replacingOccurrences(of: "-", with: "_"))
                    {
                        queue.append(dep.module)
                    }
                }
            }
        }
        return result
    }

    private func isReachableViaOtherDependency(_ target: ModuleID, of host: Module, model: BuildModel) -> Bool {
        var queue = host.dependencies.map(\.module).filter { $0 != target }
        var visited = Set<ModuleID>()
        while let current = queue.popLast() {
            guard visited.insert(current).inserted else { continue }
            if current == target { return true }
            if let mod = model.modules[current] {
                queue.append(contentsOf: mod.dependencies.map(\.module))
            }
        }
        return false
    }

    private func extractObjCImports(from text: String) -> Set<String> {
        var imports = Set<String>()
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("@import ") {
                let name = line.dropFirst("@import ".count)
                    .split { $0 == ";" || $0 == "." || $0.isWhitespace }.first
                if let name { imports.insert(String(name)) }
            } else if line.hasPrefix("#import <") || line.hasPrefix("#include <") {
                if let lt = line.firstIndex(of: "<"), let slash = line[lt...].firstIndex(of: "/") {
                    let mod = String(line[line.index(after: lt)..<slash])
                    if !mod.isEmpty { imports.insert(mod) }
                }
            }
        }
        return imports
    }
}

// MARK: - 25. architecture/orphaned-source-file

public struct OrphanedSourceFileRule: Rule {
    public let metadata = RuleMetadata(
        id: "architecture/orphaned-source-file",
        title: "Swift file in active source directory is not compiled by any target",
        category: .architecture,
        defaultSeverity: .warn,
        tags: ["dead-code"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["remove-or-add-source-file"],
        recommendation: "Delete stale unreferenced Swift files or add them to their intended target.",
        explanation: "Swift files sitting inside active source directories that are not members of any target accumulate dead code, confuse search/navigation, and often indicate a forgotten target membership."
    )

    public init() {}

    private static let excludedDirNames: Set<String> = [
        ".git", ".build", ".swiftpm", "DerivedData", "SourcePackages", "Vendor",
        "Fixtures", "Scripts", "Templates", "Resources", "Tests", "UITests",
        "Preview Content", "Previews", "Pods", "Carthage",
    ]

    public func run(context: RuleContext) -> RuleOutput {
        let model = context.model

        // Every Swift file compiled by ANY target in the entire repository (not just current scheme).
        var compiledEverywhere = Set<String>()
        for module in model.modules.values {
            for source in module.sources where source.language == .swift {
                compiledEverywhere.insert(Paths.normalize(source.path))
            }
        }

        // Active directories belonging to first-party non-test modules in the current scheme.
        var activeDirectories = Set<String>()
        for moduleID in context.summary.scope.modules {
            guard let module = model.modules[moduleID],
                  module.origin.isFirstParty,
                  module.kind != .tests
            else { continue }
            if let dir = module.directory, Paths.isDirectory(dir) {
                activeDirectories.insert(Paths.normalize(dir))
            } else {
                for source in module.sources where source.language == .swift {
                    let parent = Paths.normalize(Paths.parent(source.path))
                    if parent.hasPrefix(model.root) {
                        activeDirectories.insert(parent)
                    }
                }
            }
        }

        let fm = FileManager.default
        var orphans = [String]()
        var visitedFiles = Set<String>()

        for dir in activeDirectories.sorted() {
            guard let enumerator = fm.enumerator(atPath: dir) else { continue }
            while let rel = enumerator.nextObject() as? String {
                let components = rel.split(separator: "/").map(String.init)
                if let last = components.last {
                    if last.hasPrefix(".")
                        || Self.excludedDirNames.contains(last)
                        || last.hasSuffix(".xcodeproj")
                        || last.hasSuffix(".xcassets")
                        || last.hasSuffix(".playground")
                    {
                        enumerator.skipDescendants()
                        continue
                    }
                }
                guard rel.hasSuffix(".swift") else { continue }
                let fileName = components.last ?? rel
                if fileName == "Package.swift" { continue }

                let abs = Paths.normalize(Paths.join(dir, rel))
                guard visitedFiles.insert(abs).inserted else { continue }
                if compiledEverywhere.contains(abs) { continue }
                let display = model.displayPath(abs)
                // Respect ignore.files from doctor.config.json.
                if context.config.ignore.files.contains(where: { GlobMatcher.matches(pattern: $0, path: display) }) {
                    continue
                }
                orphans.append(display)
            }
        }

        guard !orphans.isEmpty else { return RuleOutput() }
        orphans.sort()

        let finding = Finding(
            id: "architecture/orphaned-source-file::summary",
            rule: metadata.id,
            severity: metadata.defaultSeverity,
            category: metadata.category,
            tags: metadata.tags,
            scopeKind: .wholeScheme,
            fileContext: .project,
            filePath: orphans.first,
            title: "\(orphans.count) orphaned Swift \(orphans.count == 1 ? "file" : "files") not compiled by any target",
            message: "Found \(orphans.count) `.swift` \(orphans.count == 1 ? "file" : "files") inside active source directories that no target compiles.",
            help: metadata.recommendation,
            confidence: metadata.confidence,
            evidence: .object([
                ("count", .integer(orphans.count)),
                ("files", .strings(Array(orphans.prefix(25)))),
            ]),
            fix: FindingFix(
                kind: "remove-or-add-source-file",
                summary: "Delete stale files or add them to their intended target.",
                steps: [
                    "Inspect each uncompiled Swift file to verify whether it is dead code or missing target membership.",
                    "Delete obsolete files, or add needed files to the target's sources build phase / SwiftPM target.",
                ]
            ),
            locations: Array(orphans.prefix(10))
        )
        return RuleOutput(findings: [finding])
    }
}
