import Foundation
import PathKit
import XcodeProj

private let projectReadingLock = NSLock()

/// Reads a repository into a `BuildModel`.
public struct ModelLoader {
    public struct Options: Sendable {
        /// The absolute path of the repository.
        public var root: String
        /// The absolute path of an XcodeGen spec or an `.xcodeproj`. Found automatically if `nil`.
        public var project: String?
        /// The build configuration whose settings are read.
        public var configuration = "Debug"
        /// A directory of package checkouts, one subdirectory per package.
        public var checkouts: String?
        /// Download pinned packages that have no checkout.
        public var fetch = false
        /// The `swift` executable used to evaluate manifests. Looked up in `PATH` if `nil`.
        public var swiftPath: String?
        /// Read manifests without a toolchain even if one is installed.
        public var withoutToolchain = false
        /// Where evaluated manifests and fetched packages are kept. `nil` disables both.
        public var cacheDirectory: String? = ManifestLoader.defaultCacheDirectory()
        /// Bypass reading and writing the manifest cache.
        public var noCache = false
        /// Run loaders on one thread instead of across CPU cores.
        public var noParallel = false
        public var environment: [String: String] = ProcessInfo.processInfo.environment

        public init(root: String) {
            self.root = root
        }
    }

    public static func load(_ options: Options) throws -> BuildModel {
        let root = Paths.normalize(options.root)
        let location = try ProjectLocator.locate(root: root, explicit: options.project)

        let (source, contents, projectDirectory) = try readProject(at: location, options: options)
        var diagnostics = contents.diagnostics

        // Pins and checkouts.
        var pins = [PackagePin]()
        if let resolved = PackageResolved.locate(project: source, root: root) {
            pins = try PackageResolved.read(path: resolved)
        }
        // Packages downloaded by an earlier `--fetch` are kept per repository.
        let fetched = options.cacheDirectory.map { "\($0)/checkouts/\(SHA256.hexDigest(of: root).prefix(16))" }
        let checkouts: PackageCheckouts
        if options.fetch {
            guard let directory = options.checkouts ?? fetched else {
                throw DoctorError("`--fetch` needs a cache directory, and none could be determined. Set SWIFT_DOCTOR_CACHE.")
            }
            diagnostics += try PackageFetcher.fetch(pins: pins, into: directory)
            checkouts = PackageCheckouts(directory: directory)
        } else if let explicit = options.checkouts {
            guard Paths.isDirectory(explicit) else {
                throw DoctorError("\(explicit) is not a directory.")
            }
            checkouts = PackageCheckouts(directory: explicit)
        } else if let directory = PackageCheckouts.locate(root: root, projectDirectory: projectDirectory) {
            checkouts = PackageCheckouts(directory: directory)
        } else if let fetched, Paths.isDirectory(fetched) {
            // Only copies that still match the pinned revisions are used.
            checkouts = PackageCheckouts(directory: fetched, fetchedFor: pins)
        } else {
            checkouts = PackageCheckouts(directory: nil)
        }

        // Packages.
        let swiftPath = options.withoutToolchain ? nil : (options.swiftPath ?? Subprocess.find("swift", environment: options.environment))
        let manifestCache = options.noCache ? nil : options.cacheDirectory
        let manifests = ManifestLoader(swiftPath: swiftPath, cacheDirectory: manifestCache, environment: options.environment)
        var graph = PackageGraph(
            checkouts: checkouts,
            manifests: manifests,
            pinned: pins.isEmpty ? nil : Set(pins.map(\.identity)),
            maxConcurrency: options.noParallel ? 1 : ProcessInfo.processInfo.activeProcessorCount
        )
        graph.load(startingFrom: contents.packages)
        diagnostics += graph.diagnostics

        var modules = [ModuleID: Module]()
        for module in contents.modules {
            modules[module.id] = module
        }
        for module in graph.modules() {
            modules[module.id] = module
        }

        // For standalone SwiftPM packages (`Package.swift`), synthesize a default scheme
        // building all first-party non-test targets of the root package.
        var finalSource = source
        var finalSchemes = contents.schemes
        if location.kind == .swiftPackage {
            let rootIdentity = PackageIdentity.from(directory: projectDirectory)
            if let rootPackage = graph.packages[rootIdentity] {
                let packageName = rootPackage.manifest.name
                finalSource = ProjectSource(kind: .swiftPackage, path: location.path, name: packageName, files: [location.path])
                let rootTargets = modules.values
                    .filter { $0.id.package == rootIdentity && $0.kind != .tests && $0.kind != .plugin }
                    .map(\.id)
                    .sorted()
                if !rootTargets.isEmpty {
                    finalSchemes = [SchemeDescription(name: packageName, targets: rootTargets, isImplicit: true)]
                }
            }
        }

        // Package products that project targets link.
        let projectLocalPackages = contents.packages.compactMap { reference -> String? in
            if case let .local(directory) = reference { return PackageIdentity.from(directory: directory) }
            return nil
        }
        for (id, products) in contents.productDependencies {
            guard var module = modules[id] else { continue }
            var dependencies = Set(module.dependencies)
            for product in products {
                var preferred = projectLocalPackages
                if case let .remote(identity, _) = product.package {
                    preferred = [identity]
                }
                if let targets = graph.targets(ofProduct: product.product, preferring: preferred, allowAnyPackage: product.package == nil) {
                    for target in targets {
                        dependencies.insert(ModuleDependency(module: target, platforms: product.platforms))
                    }
                } else {
                    var package: String?
                    if case let .remote(identity, _) = product.package {
                        package = identity
                    }
                    package = package ?? graph.missingPackage(named: product.product, among: Array(graph.missing.union(graph.unreadable)))
                    module.unresolvedDependencies.append(UnresolvedDependency(name: product.product, package: package, platforms: product.platforms))
                }
            }
            module.dependencies = dependencies.sorted(by: ModuleDependency.stableOrder)
            module.unresolvedDependencies = Array(Set(module.unresolvedDependencies)).sorted()
            modules[id] = module
        }

        if swiftPath == nil, !graph.packages.isEmpty {
            diagnostics.append(Diagnostic(
                "No Swift toolchain was found, so package manifests were read without evaluating them. Targets that a manifest computes are missing."
            ))
        }

        let pinsByIdentity = Dictionary(pins.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        let packages = graph.packages.values.map { package in
            PackageRecord(
                identity: package.identity,
                name: package.manifest.name,
                origin: package.origin,
                directory: package.directory,
                pin: package.origin == .remotePackage ? pinsByIdentity[package.identity] : nil,
                isApproximate: package.manifest.isApproximate
            )
        }.sorted { $0.identity < $1.identity }

        return BuildModel(
            root: root,
            project: finalSource,
            modules: modules,
            schemes: finalSchemes,
            packages: packages,
            pins: pins,
            missingPackages: graph.missing.sorted(),
            diagnostics: diagnostics,
            projectBuildSettings: contents.projectBuildSettings,
            releaseProjectBuildSettings: contents.releaseProjectBuildSettings,
            dynamicModules: contents.dynamicModules.union(graph.dynamicTargets()),
            ciWorkflows: CIWorkflowReader.read(root: root)
        )
    }

    /// Reads the project description. XcodeGen keeps caches in unsynchronised globals, so only
    /// one project is read at a time.
    private static func readProject(
        at location: ProjectLocator.Location,
        options: Options
    ) throws -> (source: ProjectSource, contents: ProjectContents, directory: String) {
        projectReadingLock.lock()
        defer { projectReadingLock.unlock() }

        let source: ProjectSource
        var contents: ProjectContents
        let projectDirectory: String
        switch location.kind {
        case .xcodegen:
            let generated = try XcodeGenProject.generate(specPath: location.path, environment: options.environment)
            projectDirectory = generated.directory
            source = ProjectSource(kind: .xcodegen, path: location.path, name: generated.name, files: generated.specFiles)
            contents = try XcodeProjectReader(
                xcodeproj: generated.xcodeproj,
                sourceRoot: Path(projectDirectory),
                projectName: generated.name,
                configuration: options.configuration
            ).read()
            contents.diagnostics = generated.diagnostics + contents.diagnostics
        case .xcodeproj:
            let xcodeproj: XcodeProj
            do {
                xcodeproj = try XcodeProj(path: Path(location.path))
            } catch {
                throw DoctorError("Could not read \(location.path): \(error)")
            }
            projectDirectory = Paths.parent(location.path)
            let name = String(Paths.lastComponent(location.path).dropLast(".xcodeproj".count))
            source = ProjectSource(kind: .xcodeproj, path: location.path, name: name, files: ["\(location.path)/project.pbxproj"])
            contents = try XcodeProjectReader(
                xcodeproj: xcodeproj,
                sourceRoot: Path(projectDirectory),
                projectName: name,
                configuration: options.configuration
            ).read()
        case .swiftPackage:
            projectDirectory = Paths.parent(location.path)
            let fallbackName = Paths.lastComponent(projectDirectory)
            source = ProjectSource(kind: .swiftPackage, path: location.path, name: fallbackName, files: [location.path])
            contents = ProjectContents(name: fallbackName)
            contents.packages = [.local(directory: projectDirectory)]
        }
        return (source, contents, projectDirectory)
    }
}

extension ModuleDependency {
    static func stableOrder(_ lhs: ModuleDependency, _ rhs: ModuleDependency) -> Bool {
        if lhs.module != rhs.module {
            return lhs.module < rhs.module
        }
        return (lhs.platforms?.sorted().joined(separator: ",") ?? "") < (rhs.platforms?.sorted().joined(separator: ",") ?? "")
    }
}
