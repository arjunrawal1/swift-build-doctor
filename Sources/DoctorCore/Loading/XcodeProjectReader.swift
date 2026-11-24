import Foundation
import PathKit
import XcodeProj

/// A package that a project refers to.
enum ProjectPackageReference: Hashable {
    case local(directory: String)
    case remote(identity: String, url: String)
}

/// A package product that a project target links.
struct ProjectProductDependency: Hashable {
    let product: String
    /// The package the project says the product comes from, when it says so.
    let package: ProjectPackageReference?
    let platforms: Set<String>?
}

/// What an Xcode project contributes to the model, before packages are resolved.
struct ProjectContents {
    var name: String
    var modules: [Module] = []
    var productDependencies: [ModuleID: [ProjectProductDependency]] = [:]
    var schemes: [SchemeDescription] = []
    var packages: [ProjectPackageReference] = []
    var diagnostics: [Diagnostic] = []
    var projectBuildSettings: [String: String] = [:]
    var releaseProjectBuildSettings: [String: String] = [:]
    var dynamicModules: Set<ModuleID> = []
}

/// Reads targets, sources, dependencies and schemes from an `XcodeProj`, whether it was read
/// from disk or generated in memory from an XcodeGen spec.
struct XcodeProjectReader {
    let xcodeproj: XcodeProj
    /// The directory that contains the project; paths in the project are relative to it.
    let sourceRoot: Path
    let projectName: String
    let configuration: String

    func read() throws -> ProjectContents {
        guard let project = try xcodeproj.pbxproj.rootProject() ?? xcodeproj.pbxproj.projects.first else {
            throw DoctorError("The Xcode project has no root object.")
        }
        var contents = ProjectContents(name: projectName)

        if let mainGroup = project.mainGroup {
            assignParents(in: mainGroup)
        }

        let targets = project.targets
        let targetNames = Set(targets.map(\.name))
        var productOwners: [ObjectIdentifier: String] = [:]
        for target in targets {
            if let product = target.product {
                productOwners[ObjectIdentifier(product)] = target.name
            }
        }

        let projectSettings = SettingsLayer(configurationList: project.buildConfigurationList, configuration: configuration, sourceRoot: sourceRoot)
        contents.projectBuildSettings = projectSettings.allSettings()
        let releaseProjectSettings = SettingsLayer(exactConfigurationList: project.buildConfigurationList, configuration: "Release", sourceRoot: sourceRoot)
        contents.releaseProjectBuildSettings = releaseProjectSettings?.allSettings() ?? [:]

        for target in targets {
            let id = ModuleID.project(target.name)
            let targetSettings = SettingsLayer(configurationList: target.buildConfigurationList, configuration: configuration, sourceRoot: sourceRoot)
            let settings = [targetSettings, projectSettings]
            let platform = Self.platform(from: settings)

            var mergedSettings = contents.projectBuildSettings
            for (key, value) in targetSettings.allSettings() {
                mergedSettings[key] = value
            }

            var mergedReleaseSettings = contents.releaseProjectBuildSettings
            if let releaseTargetSettings = SettingsLayer(exactConfigurationList: target.buildConfigurationList, configuration: "Release", sourceRoot: sourceRoot) {
                for (key, value) in releaseTargetSettings.allSettings() {
                    mergedReleaseSettings[key] = value
                }
            }

            let targetKind = Self.kind(of: target)
            let machOType = mergedSettings["MACH_O_TYPE"]?.lowercased() ?? ""
            if (targetKind == .framework || targetKind == .dynamicLibrary) && machOType != "staticlib" {
                contents.dynamicModules.insert(id)
            }

            let resolvedInfoPlist: String? = {
                guard let raw = mergedSettings["INFOPLIST_FILE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty
                else { return nil }
                let cleaned = raw
                    .replacingOccurrences(of: "$(SRCROOT)/", with: "")
                    .replacingOccurrences(of: "${SRCROOT}/", with: "")
                    .replacingOccurrences(of: "$(PROJECT_DIR)/", with: "")
                    .replacingOccurrences(of: "${PROJECT_DIR}/", with: "")
                let candidate = cleaned.hasPrefix("/") ? Paths.normalize(cleaned) : Paths.join(sourceRoot.string, cleaned)
                return Paths.isFile(candidate) ? candidate : nil
            }()

            var module = Module(
                id: id,
                origin: .project,
                kind: targetKind,
                platform: platform,
                buildSettings: mergedSettings,
                releaseBuildSettings: mergedReleaseSettings,
                scriptPhases: Self.scriptPhases(of: target),
                resources: resources(of: target),
                embeddedFrameworks: embeddedFrameworks(of: target),
                infoPlistPath: resolvedInfoPlist
            )
            module.sources = sources(of: target, platform: platform, diagnostics: &contents.diagnostics)

            var dependencies = Set<ModuleDependency>()
            var products = Set<ProjectProductDependency>()

            for dependency in target.dependencies {
                let platforms = Self.platforms(filter: dependency.platformFilter, filters: dependency.platformFilters)
                if let name = dependency.target?.name ?? dependency.name, targetNames.contains(name) {
                    dependencies.insert(ModuleDependency(module: .project(name), platforms: platforms))
                } else if let product = dependency.product {
                    products.insert(productDependency(product, platforms: platforms))
                } else if let name = dependency.name ?? dependency.targetProxy?.remoteInfo {
                    module.unresolvedDependencies.append(UnresolvedDependency(name: name))
                }
            }

            for product in target.packageProductDependencies ?? [] {
                products.insert(productDependency(product, platforms: nil))
            }

            // What a target links is built first when the scheme finds implicit dependencies,
            // which is Xcode's default.
            if let frameworks = try? target.frameworksBuildPhase() {
                for buildFile in frameworks.files ?? [] {
                    let platforms = Self.platforms(filter: buildFile.platformFilter, filters: buildFile.platformFilters)
                    if let product = buildFile.product {
                        let dependency = productDependency(product, platforms: platforms)
                        if !products.contains(where: { $0.product == dependency.product && $0.package == dependency.package }) {
                            products.insert(dependency)
                        }
                    } else if let file = buildFile.file,
                              let owner = productOwners[ObjectIdentifier(file)] ?? targets.first(where: { Self.productFileName(of: $0) == (file.path ?? file.name) })?.name,
                              owner != target.name,
                              !dependencies.contains(where: { $0.module == .project(owner) }) {
                        dependencies.insert(ModuleDependency(module: .project(owner), platforms: platforms))
                    }
                }
            }

            module.dependencies = dependencies.sorted { ($0.module, $0.platforms?.sorted().joined() ?? "") < ($1.module, $1.platforms?.sorted().joined() ?? "") }
            module.unresolvedDependencies.sort()
            contents.modules.append(module)
            if !products.isEmpty {
                contents.productDependencies[id] = products.sorted { ($0.product, $0.platforms?.sorted().joined() ?? "") < ($1.product, $1.platforms?.sorted().joined() ?? "") }
            }
        }

        contents.packages = packages(of: project)
        contents.schemes = schemes(targetNames: targetNames)
        return contents
    }

    // MARK: Sources

    private func sources(of target: PBXTarget, platform: String?, diagnostics: inout [Diagnostic]) -> [SourceFile] {
        var files = Set<SourceFile>()
        var missing = 0

        if let phase = try? target.sourcesBuildPhase() {
            for buildFile in phase.files ?? [] {
                guard let element = buildFile.file else { continue }
                let platforms = Self.platforms(filter: buildFile.platformFilter, filters: buildFile.platformFilters)
                if let platforms, let platform, !platforms.contains(platform) { continue }
                guard let path = try? element.fullPath(sourceRoot: sourceRoot) else { continue }
                let normalized = Paths.normalize(path.string)
                guard let language = SourceLanguage(path: normalized) else { continue }
                // A file that is not there is either stale or written during the build.
                // Either way there is nothing to measure.
                if Paths.isFile(normalized) {
                    files.insert(SourceFile(path: normalized, language: language))
                } else {
                    missing += 1
                }
            }
        }
        if missing > 0 {
            diagnostics.append(Diagnostic("Target \(target.name) lists \(Formatting.count(missing, "source file")) that \(missing == 1 ? "does" : "do") not exist. \(missing == 1 ? "It is" : "They are") not counted."))
        }

        for group in target.fileSystemSynchronizedGroups ?? [] {
            guard let directory = try? group.fullPath(sourceRoot: sourceRoot) else { continue }
            // For a target that owns the folder, exceptions list the files that are left out.
            var excluded = Set<String>()
            for case let exception as PBXFileSystemSynchronizedBuildFileExceptionSet in group.exceptions ?? [] where exception.target === target {
                excluded.formUnion(exception.membershipExceptions ?? [])
            }
            for relativePath in SourceDirectory.compiledFiles(in: Paths.normalize(directory.string)) {
                if excluded.contains(relativePath) || excluded.contains(where: { relativePath.hasPrefix($0 + "/") }) {
                    continue
                }
                let path = Paths.join(directory.string, relativePath)
                if let language = SourceLanguage(path: path) {
                    files.insert(SourceFile(path: path, language: language))
                }
            }
        }

        // For a target that does not own a synchronized folder, exceptions list the files of
        // that folder that the target compiles as well.
        let ownedGroups = Set((target.fileSystemSynchronizedGroups ?? []).map { ObjectIdentifier($0) })
        for group in xcodeproj.pbxproj.fileSystemSynchronizedRootGroups where !ownedGroups.contains(ObjectIdentifier(group)) {
            for case let exception as PBXFileSystemSynchronizedBuildFileExceptionSet in group.exceptions ?? [] where exception.target === target {
                guard let directory = try? group.fullPath(sourceRoot: sourceRoot) else { continue }
                for relativePath in exception.membershipExceptions ?? [] {
                    let path = Paths.join(directory.string, relativePath)
                    if let language = SourceLanguage(path: path) {
                        files.insert(SourceFile(path: path, language: language))
                    }
                }
            }
        }

        return files.sorted()
    }

    private func resources(of target: PBXTarget) -> [String] {
        var paths = Set<String>()
        if let phase = try? target.resourcesBuildPhase() {
            for buildFile in phase.files ?? [] {
                guard let element = buildFile.file,
                      let fullPath = try? element.fullPath(sourceRoot: sourceRoot)
                else { continue }
                let normalized = Paths.normalize(fullPath.string)
                if Paths.isFile(normalized) || Paths.isDirectory(normalized) {
                    paths.insert(normalized)
                }
            }
        }
        for group in target.fileSystemSynchronizedGroups ?? [] {
            guard let directory = try? group.fullPath(sourceRoot: sourceRoot) else { continue }
            let dirPath = Paths.normalize(directory.string)
            guard let enumerator = FileManager.default.enumerator(atPath: dirPath) else { continue }
            while let rel = enumerator.nextObject() as? String {
                let lower = rel.lowercased()
                if lower.hasSuffix(".xcassets") {
                    paths.insert(Paths.join(dirPath, rel))
                    enumerator.skipDescendants()
                    continue
                }
                if lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg")
                    || lower.hasSuffix(".xcprivacy") || lower.hasSuffix(".plist")
                {
                    let full = Paths.join(dirPath, rel)
                    if Paths.isFile(full) {
                        paths.insert(full)
                    }
                }
            }
        }
        return paths.sorted()
    }

    private func embeddedFrameworks(of target: PBXTarget) -> [String] {
        var names = Set<String>()
        for case let phase as PBXCopyFilesBuildPhase in target.buildPhases {
            let isFrameworksPhase = phase.dstSubfolderSpec == .frameworks
                || (phase.name?.lowercased().contains("embed framework") ?? false)
            guard isFrameworksPhase else { continue }
            for buildFile in phase.files ?? [] {
                if let product = buildFile.product {
                    names.insert(product.productName)
                } else if let file = buildFile.file, let raw = file.path ?? file.name {
                    let base = URL(fileURLWithPath: raw).deletingPathExtension().lastPathComponent
                    if !base.isEmpty {
                        names.insert(base)
                    }
                }
            }
        }
        return names.sorted()
    }

    private func assignParents(in group: PBXGroup) {
        for child in group.children {
            if child.parent == nil {
                child.parent = group
            }
            if let childGroup = child as? PBXGroup {
                assignParents(in: childGroup)
            }
        }
    }

    // MARK: Packages

    private func productDependency(_ product: XCSwiftPackageProductDependency, platforms: Set<String>?) -> ProjectProductDependency {
        var package: ProjectPackageReference?
        if let url = product.package?.repositoryURL {
            package = .remote(identity: PackageIdentity.from(url: url), url: url)
        }
        // A product of a plugin is written as `plugin:Name`.
        let name = product.productName.hasPrefix("plugin:") ? String(product.productName.dropFirst("plugin:".count)) : product.productName
        return ProjectProductDependency(product: name, package: package, platforms: platforms)
    }

    private func packages(of project: PBXProject) -> [ProjectPackageReference] {
        var references = [ProjectPackageReference]()
        var seen = Set<ProjectPackageReference>()
        func add(_ reference: ProjectPackageReference) {
            if seen.insert(reference).inserted {
                references.append(reference)
            }
        }

        for package in project.localPackages {
            add(.local(directory: Paths.join(sourceRoot.string, package.relativePath)))
        }
        // Before Xcode 15 a local package was only a folder reference in the project.
        for file in xcodeproj.pbxproj.fileReferences {
            guard let name = file.path ?? file.name, !name.contains("."),
                  let path = try? file.fullPath(sourceRoot: sourceRoot) else { continue }
            if (path + "Package.swift").isFile {
                add(.local(directory: Paths.normalize(path.string)))
            }
        }
        // Xcode also picks up packages that sit inside a folder it keeps in sync.
        for group in xcodeproj.pbxproj.fileSystemSynchronizedRootGroups {
            guard let path = try? group.fullPath(sourceRoot: sourceRoot) else { continue }
            for directory in Self.packageDirectories(below: Paths.normalize(path.string), depth: 3) {
                add(.local(directory: directory))
            }
        }
        for package in project.remotePackages {
            if let url = package.repositoryURL {
                add(.remote(identity: PackageIdentity.from(url: url), url: url))
            }
        }
        return references
    }

    /// Directories with a `Package.swift`, at most `depth` levels below `directory`. A package
    /// is not searched for further packages.
    private static func packageDirectories(below directory: String, depth: Int) -> [String] {
        if Paths.isFile("\(directory)/Package.swift") {
            return [directory]
        }
        guard depth > 0 else { return [] }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).sorted()
        return names.filter { !$0.hasPrefix(".") }.flatMap { name -> [String] in
            let child = "\(directory)/\(name)"
            return Paths.isDirectory(child) ? packageDirectories(below: child, depth: depth - 1) : []
        }
    }

    // MARK: Schemes

    private func schemes(targetNames: Set<String>) -> [SchemeDescription] {
        var schemes = [SchemeDescription]()
        for scheme in xcodeproj.sharedData?.schemes ?? [] {
            let entries = scheme.buildAction?.buildActionEntries ?? []
            // `xcodebuild build` builds the entries that are enabled for running. A scheme
            // with none of those is taken as a whole.
            let running = entries.filter { $0.buildFor.contains(.running) }
            var targets = [ModuleID]()
            var unknown = [String]()
            for entry in running.isEmpty ? entries : running {
                let name = entry.buildableReference.blueprintName
                if targetNames.contains(name) {
                    if !targets.contains(.project(name)) {
                        targets.append(.project(name))
                    }
                } else if !unknown.contains(name) {
                    unknown.append(name)
                }
            }
            schemes.append(SchemeDescription(name: scheme.name, targets: targets, unknownTargets: unknown))
        }
        return schemes.sorted { $0.name < $1.name }
    }

    // MARK: Target attributes

    private static func kind(of target: PBXTarget) -> ModuleKind {
        if target is PBXAggregateTarget {
            return .aggregate
        }
        guard let type = target.productType else {
            return .otherProduct
        }
        switch type {
        case .application, .messagesApplication, .onDemandInstallCapableApplication, .watchApp, .watch2App, .watch2AppContainer:
            return .application
        case .framework, .staticFramework, .xcFramework:
            return .framework
        case .staticLibrary:
            return .staticLibrary
        case .dynamicLibrary:
            return .dynamicLibrary
        case .bundle:
            return .bundle
        case .unitTestBundle, .uiTestBundle, .ocUnitTestBundle:
            return .tests
        case .commandLineTool:
            return .commandLineTool
        default:
            return type.rawValue.contains("extension") ? .appExtension : .otherProduct
        }
    }

    private static func scriptPhases(of target: PBXTarget) -> [ScriptPhase] {
        var phases = [ScriptPhase]()
        for case let phase as PBXShellScriptBuildPhase in target.buildPhases {
            let rawName = phase.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = rawName.isEmpty ? "Run Script" : rawName
            phases.append(ScriptPhase(
                name: name,
                script: phase.shellScript ?? "",
                inputPaths: phase.inputPaths,
                inputFileListPaths: phase.inputFileListPaths ?? [],
                outputPaths: phase.outputPaths,
                outputFileListPaths: phase.outputFileListPaths ?? [],
                basedOnDependencyAnalysis: !phase.alwaysOutOfDate,
                runOnlyForDeploymentPostprocessing: phase.runOnlyForDeploymentPostprocessing
            ))
        }
        return phases
    }

    private static func productFileName(of target: PBXTarget) -> String? {
        target.product?.path ?? target.product?.name
    }

    /// The platform a target builds for, from `SDKROOT` or `SUPPORTED_PLATFORMS`.
    private static func platform(from layers: [SettingsLayer]) -> String? {
        for key in ["SDKROOT", "SUPPORTED_PLATFORMS"] {
            for layer in layers {
                guard let value = layer.value(for: key) else { continue }
                for word in value.split(separator: " ") {
                    if let platform = platformName(sdk: String(word)) {
                        return platform
                    }
                }
            }
        }
        return nil
    }

    static func platformName(sdk: String) -> String? {
        let sdk = sdk.lowercased()
        let prefixes: [(String, String)] = [
            ("iphone", "ios"), ("macosx", "macos"), ("appletv", "tvos"), ("watch", "watchos"),
            ("xr", "visionos"), ("driverkit", "driverkit"),
        ]
        return prefixes.first { sdk.hasPrefix($0.0) }?.1
    }

    /// Xcode's platform filters in SwiftPM's spelling.
    private static func platforms(filter: String?, filters: [String]?) -> Set<String>? {
        var names = filters ?? []
        if let filter {
            names.append(filter)
        }
        guard !names.isEmpty else { return nil }
        return Set(names.map { name in
            switch name.lowercased() {
            case "xros": return "visionos"
            default: return name.lowercased()
            }
        })
    }
}

/// The build settings one configuration list contributes: the settings in the project file,
/// over the settings of the configuration's xcconfig file.
struct SettingsLayer {
    private let settings: BuildSettings
    private let configFile: [String: String]

    init?(exactConfigurationList configurationList: XCConfigurationList?, configuration: String, sourceRoot: Path) {
        let configurations = configurationList?.buildConfigurations ?? []
        guard let selected = configurations.first(where: { $0.name == configuration })
            ?? configurations.first(where: { $0.name.lowercased() == configuration.lowercased() })
        else {
            return nil
        }
        settings = selected.buildSettings

        var fromFile = [String: String]()
        if let reference = selected.baseConfiguration,
           let path = try? reference.fullPath(sourceRoot: sourceRoot),
           let config = try? XCConfig(path: path) {
            for (key, value) in config.flattenedBuildSettings() {
                if let text = value.stringValue ?? value.arrayValue?.joined(separator: " ") {
                    fromFile[key] = text
                }
            }
        }
        configFile = fromFile
    }

    init(configurationList: XCConfigurationList?, configuration: String, sourceRoot: Path) {
        let configurations = configurationList?.buildConfigurations ?? []
        let selected = configurations.first { $0.name == configuration }
            ?? configurations.first { $0.name.lowercased() == configuration.lowercased() }
            ?? configurations.first
        settings = selected?.buildSettings ?? [:]

        var fromFile = [String: String]()
        if let reference = selected?.baseConfiguration,
           let path = try? reference.fullPath(sourceRoot: sourceRoot),
           let config = try? XCConfig(path: path) {
            for (key, value) in config.flattenedBuildSettings() {
                if let text = value.stringValue ?? value.arrayValue?.joined(separator: " ") {
                    fromFile[key] = text
                }
            }
        }
        configFile = fromFile
    }

    func value(for key: String) -> String? {
        if let value = settings[key] {
            return value.stringValue ?? value.arrayValue?.joined(separator: " ")
        }
        return configFile[key]
    }

    func allSettings() -> [String: String] {
        var merged = configFile
        for (key, value) in settings {
            if let text = value.stringValue ?? value.arrayValue?.joined(separator: " ") {
                merged[key] = text
            }
        }
        return merged
    }
}

enum PackageIdentity {
    /// The identity SwiftPM gives a package at a URL: the last path component, without `.git`,
    /// in lower case.
    static func from(url: String) -> String {
        var last = url
        while last.hasSuffix("/") {
            last.removeLast()
        }
        if let separator = last.lastIndex(where: { $0 == "/" || $0 == ":" }) {
            last = String(last[last.index(after: separator)...])
        }
        if last.lowercased().hasSuffix(".git") {
            last.removeLast(4)
        }
        return last.lowercased()
    }

    /// The identity SwiftPM gives a package in a directory.
    static func from(directory: String) -> String {
        from(url: directory)
    }
}
