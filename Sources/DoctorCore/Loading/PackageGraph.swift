import Foundation

/// The Swift packages a project depends on, directly or through other packages.
struct PackageGraph {
    struct Package {
        let identity: String
        let origin: ModuleOrigin
        let directory: String
        let manifest: PackageManifest
    }

    let checkouts: PackageCheckouts
    let manifests: ManifestLoader
    /// The identities in `Package.resolved`, or `nil` when there is no such file. A remote
    /// package that is not pinned was not part of the resolved graph, typically because a
    /// trait or a condition switched it off, so it is not expected on disk.
    let pinned: Set<String>?
    let maxConcurrency: Int

    private(set) var packages: [String: Package] = [:]
    /// Identities of remote packages that are depended on but have no checkout.
    private(set) var missing = Set<String>()
    /// Identities of packages whose manifest could not be read.
    private(set) var unreadable = Set<String>()
    private(set) var diagnostics = [Diagnostic]()

    /// Remote packages that are depended on but not pinned.
    private(set) var unpinned = Set<String>()
    /// Traits switched on for each package by the packages that depend on it.
    private var requestedTraits: [String: Set<String>] = [:]

    init(
        checkouts: PackageCheckouts,
        manifests: ManifestLoader,
        pinned: Set<String>?,
        maxConcurrency: Int = ProcessInfo.processInfo.activeProcessorCount
    ) {
        self.checkouts = checkouts
        self.manifests = manifests
        self.pinned = pinned
        self.maxConcurrency = maxConcurrency
    }

    /// Reads the given packages and everything they depend on. Each round reads the manifests
    /// of all packages discovered by the round before, in parallel.
    mutating func load(startingFrom references: [ProjectPackageReference]) {
        struct Pending {
            let identity: String
            let directory: String
            let origin: ModuleOrigin
        }

        var pending = [Pending]()
        var scheduled = Set<String>()

        func schedule(
            identity: String,
            directory: String?,
            origin: ModuleOrigin,
            into pending: inout [Pending],
            graph: inout PackageGraph
        ) {
            guard !scheduled.contains(identity), !graph.missing.contains(identity), !graph.unpinned.contains(identity) else { return }
            if let directory {
                guard Paths.isFile("\(directory)/Package.swift") else {
                    graph.unreadable.insert(identity)
                    graph.diagnostics.append(Diagnostic("The package at \(directory) has no Package.swift. It is left out."))
                    scheduled.insert(identity)
                    return
                }
                scheduled.insert(identity)
                pending.append(Pending(identity: identity, directory: directory, origin: origin))
            } else if let pinned = graph.pinned, !pinned.contains(identity) {
                graph.unpinned.insert(identity)
            } else if let directory = graph.checkouts.directory(for: identity) {
                scheduled.insert(identity)
                pending.append(Pending(identity: identity, directory: directory, origin: .remotePackage))
            } else {
                graph.missing.insert(identity)
            }
        }

        // Local packages go first: a local package replaces a remote one with the same identity.
        for reference in references {
            if case let .local(directory) = reference {
                schedule(
                    identity: PackageIdentity.from(directory: directory),
                    directory: directory,
                    origin: .localPackage,
                    into: &pending,
                    graph: &self
                )
            }
        }
        for reference in references {
            if case let .remote(identity, _) = reference {
                schedule(identity: identity, directory: nil, origin: .remotePackage, into: &pending, graph: &self)
            }
        }

        while !pending.isEmpty {
            let batch = pending
            pending = []
            let results = manifests.load(packageDirectories: batch.map(\.directory), maxConcurrency: maxConcurrency)
            for (item, result) in zip(batch, results) {
                switch result {
                case let .success(manifest):
                    packages[item.identity] = Package(identity: item.identity, origin: item.origin, directory: item.directory, manifest: manifest)
                case let .failure(error):
                    unreadable.insert(item.identity)
                    diagnostics.append(Diagnostic("\(error.message) The package is left out."))
                }
            }
            for item in batch {
                guard let package = packages[item.identity] else { continue }
                for dependency in package.manifest.dependencies {
                    requestedTraits[dependency.identity, default: []].formUnion(dependency.requestedTraits)
                    switch dependency.location {
                    case let .fileSystem(path):
                        // A path dependency declared inside a remote checkout belongs to that checkout.
                        schedule(
                            identity: dependency.identity,
                            directory: Paths.normalize(path),
                            origin: package.origin,
                            into: &pending,
                            graph: &self
                        )
                    case .remote:
                        schedule(identity: dependency.identity, directory: nil, origin: .remotePackage, into: &pending, graph: &self)
                    }
                }
            }
        }
    }

    /// One module per target that can be part of an app build. Test targets are left out.
    func modules() -> [Module] {
        var modules = [Module]()
        for package in packages.values.sorted(by: { $0.identity < $1.identity }) {
            for target in package.manifest.targets where target.kind != .test {
                let id = ModuleID(package: package.identity, name: target.name)
                var module = Module(id: id, origin: package.origin, kind: Self.kind(of: target.kind))
                module.directory = PackageTargetSources.directory(of: target, in: package.manifest, packageDirectory: package.directory)
                // A plugin is a script run by the build, not code compiled into the product.
                if target.kind != .plugin {
                    module.sources = PackageTargetSources.files(of: target, in: package.manifest, packageDirectory: package.directory)
                }
                if let dir = module.directory {
                    var resPaths = [String]()
                    for res in target.resources {
                        let resolved = Paths.join(dir, res.path)
                        if Paths.isFile(resolved) || Paths.isDirectory(resolved) {
                            resPaths.append(resolved)
                        }
                    }
                    // Also capture PrivacyInfo.xcprivacy sitting directly inside the target directory.
                    let privacyManifest = Paths.join(dir, "PrivacyInfo.xcprivacy")
                    if Paths.isFile(privacyManifest), !resPaths.contains(privacyManifest) {
                        resPaths.append(privacyManifest)
                    }
                    module.resources = resPaths.sorted()
                }

                let enabledTraits = package.manifest.enabledTraits(requested: requestedTraits[package.identity] ?? [])
                var dependencies = Set<ModuleDependency>()
                for dependency in target.dependencies + target.plugins {
                    if let traits = dependency.traits, traits.isDisjoint(with: enabledTraits) {
                        continue
                    }
                    if let targets = resolve(dependency, from: package) {
                        for resolved in targets where resolved != id {
                            dependencies.insert(ModuleDependency(module: resolved, platforms: dependency.platforms))
                        }
                    } else {
                        let unresolved = unresolved(dependency, from: package)
                        // A product of a package that was never resolved is not built.
                        if let identity = unresolved.package, unpinned.contains(identity) {
                            continue
                        }
                        module.unresolvedDependencies.append(unresolved)
                    }
                }
                module.dependencies = dependencies.sorted(by: ModuleDependency.stableOrder)
                module.unresolvedDependencies.sort()
                modules.append(module)
            }
        }
        return modules
    }

    /// Targets belonging to `.dynamic` library products across loaded packages.
    func dynamicTargets() -> Set<ModuleID> {
        var result = Set<ModuleID>()
        for package in packages.values {
            let declared = Set(package.manifest.targets.map(\.name))
            for product in package.manifest.products where product.isDynamic {
                for targetName in product.targets where declared.contains(targetName) {
                    result.insert(ModuleID(package: package.identity, name: targetName))
                }
            }
        }
        return result
    }

    /// The targets of a product, looking first in the preferred packages, in order.
    func targets(ofProduct product: String, preferring identities: [String], allowAnyPackage: Bool) -> [ModuleID]? {
        for identity in identities {
            if let targets = targets(ofProduct: product, in: identity) {
                return targets
            }
        }
        guard allowAnyPackage else { return nil }
        for identity in packages.keys.sorted() {
            if let targets = targets(ofProduct: product, in: identity) {
                return targets
            }
        }
        return nil
    }

    /// The missing package that a product name most likely refers to: the one whose identity
    /// is the name.
    func missingPackage(named name: String, among identities: [String]) -> String? {
        identities.first { (missing.contains($0) || unreadable.contains($0)) && $0 == name.lowercased() }
    }

    /// Describes a dependency that did not resolve, naming the missing package when the
    /// manifest says, or strongly suggests, which one it is.
    private func unresolved(_ dependency: PackageManifest.TargetDependency, from package: Package) -> UnresolvedDependency {
        let declared = package.manifest.dependencies
        var identity: String?
        if case let .product(hint?) = dependency.kind {
            identity = declared.first { $0.identity == hint.lowercased() || $0.explicitName == hint }?.identity
        }
        identity = identity ?? missingPackage(named: dependency.name, among: declared.map(\.identity))
        if identity == nil {
            let missingDeclared = declared.map(\.identity).filter { missing.contains($0) || unreadable.contains($0) }
            if missingDeclared.count == 1, dependency.kind != .target {
                identity = missingDeclared[0]
            }
        }
        return UnresolvedDependency(name: dependency.name, package: identity, platforms: dependency.platforms)
    }

    private func targets(ofProduct product: String, in identity: String) -> [ModuleID]? {
        guard let package = packages[identity],
              let match = package.manifest.products.first(where: { $0.name == product }) else {
            return nil
        }
        let declared = Set(package.manifest.targets.map(\.name))
        return match.targets.filter(declared.contains).map { ModuleID(package: identity, name: $0) }
    }

    private func resolve(_ dependency: PackageManifest.TargetDependency, from package: Package) -> [ModuleID]? {
        let ownTargets = Set(package.manifest.targets.map(\.name))
        let declared = package.manifest.dependencies

        switch dependency.kind {
        case .target:
            return ownTargets.contains(dependency.name) ? [ModuleID(package: package.identity, name: dependency.name)] : nil
        case .byName:
            if ownTargets.contains(dependency.name) {
                return [ModuleID(package: package.identity, name: dependency.name)]
            }
            return targets(ofProduct: dependency.name, preferring: declared.map(\.identity), allowAnyPackage: false)
        case let .product(hint):
            var preferred = [String]()
            if let hint {
                // The package of a product is named by identity, by the name the manifest
                // gives the dependency, or by the name the dependency's own manifest declares.
                preferred += declared.filter { candidate in
                    candidate.identity == hint.lowercased()
                        || candidate.explicitName == hint
                        || packages[candidate.identity]?.manifest.name == hint
                }.map(\.identity)
            }
            preferred += declared.map(\.identity).filter { !preferred.contains($0) }
            return targets(ofProduct: dependency.name, preferring: preferred, allowAnyPackage: false)
        }
    }

    private static func kind(of kind: PackageManifest.TargetKind) -> ModuleKind {
        switch kind {
        case .regular: return .library
        case .executable: return .executable
        case .test: return .tests
        case .system: return .systemLibrary
        case .binary: return .binary
        case .plugin: return .plugin
        case .macro: return .macro
        }
    }
}
