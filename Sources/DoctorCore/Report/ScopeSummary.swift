import Foundation

/// How much source a module, or a group of modules, compiles.
public struct SourceStatistics: Sendable, Equatable {
    public var swiftFiles = 0
    public var swiftLines = 0
    public var cFamilyFiles = 0

    public init(swiftFiles: Int = 0, swiftLines: Int = 0, cFamilyFiles: Int = 0) {
        self.swiftFiles = swiftFiles
        self.swiftLines = swiftLines
        self.cFamilyFiles = cFamilyFiles
    }

    public static func + (lhs: SourceStatistics, rhs: SourceStatistics) -> SourceStatistics {
        SourceStatistics(
            swiftFiles: lhs.swiftFiles + rhs.swiftFiles,
            swiftLines: lhs.swiftLines + rhs.swiftLines,
            cFamilyFiles: lhs.cFamilyFiles + rhs.cFamilyFiles
        )
    }

    public static func += (lhs: inout SourceStatistics, rhs: SourceStatistics) {
        lhs = lhs + rhs
    }
}

/// What a scheme compiles, counted.
public struct ScopeSummary: Sendable {
    public struct ModuleEntry: Sendable {
        public let id: ModuleID
        public let origin: ModuleOrigin
        public let kind: ModuleKind
        public let statistics: SourceStatistics
    }

    public struct PackageEntry: Sendable {
        public let identity: String
        public let origin: ModuleOrigin
        public let version: String?
        public let modules: Int
        public let statistics: SourceStatistics
    }

    public let scope: BuildScope
    /// One entry per module in the scope, sorted by module.
    public let modules: [ModuleEntry]
    /// One entry per package with a module in the scope, sorted by identity.
    public let packages: [PackageEntry]
    /// Sums over all modules. A file that two modules compile counts twice, as it does in a build.
    public let totals: SourceStatistics
    public let byOrigin: [ModuleOrigin: SourceStatistics]
    /// The number of distinct Swift files.
    public let uniqueSwiftFiles: Int
    /// The number of distinct Swift files in non-test, non-preview production modules.
    public let productionSwiftFiles: Int
    /// Line counts for every unique Swift file in scope, keyed by absolute path.
    public let swiftLinesByFile: [String: Int]
    /// Line counts per module in scope.
    public let swiftLinesByModule: [ModuleID: Int]
    /// The number of distinct source files that more than one module compiles.
    public let filesInSeveralModules: Int
    /// Dependencies of modules in the scope that could not be matched to a module.
    public let unresolvedDependencies: [Unresolved]
    /// Packages that modules in the scope depend on and that have no sources on disk.
    public let missingPackages: [String]

    public struct Unresolved: Sendable, Hashable {
        public let module: ModuleID
        public let dependency: UnresolvedDependency
    }

    public var thirdPartyShareOfSwiftLines: Double {
        guard totals.swiftLines > 0 else { return 0 }
        return Double(byOrigin[.remotePackage]?.swiftLines ?? 0) / Double(totals.swiftLines)
    }

    public init(model: BuildModel, scope: BuildScope) {
        self.scope = scope
        let scoped = scope.modules.compactMap { model.modules[$0] }

        // Each file is read once, however many modules compile it.
        var owners = [String: Int]()
        for module in scoped {
            for source in module.sources {
                owners[source.path, default: 0] += 1
            }
        }
        let swiftPaths = Set(scoped.flatMap { $0.sources.filter { $0.language == .swift }.map(\.path) }).sorted()
        let counts = parallelMap(swiftPaths) { LineCounter.lines(inFileAt: $0) }
        let lines = Dictionary(uniqueKeysWithValues: zip(swiftPaths, counts))

        var modules = [ModuleEntry]()
        var swiftLinesByModule = [ModuleID: Int]()
        var productionSwiftPaths = Set<String>()
        var totals = SourceStatistics()
        var byOrigin = [ModuleOrigin: SourceStatistics]()
        var byPackage = [String: (origin: ModuleOrigin, modules: Int, statistics: SourceStatistics)]()
        var unresolved = Set<Unresolved>()
        for module in scoped {
            var statistics = SourceStatistics()
            for source in module.sources {
                switch source.language {
                case .swift:
                    statistics.swiftFiles += 1
                    statistics.swiftLines += lines[source.path] ?? 0
                    if module.kind != .tests {
                        productionSwiftPaths.insert(source.path)
                    }
                case .cFamily:
                    statistics.cFamilyFiles += 1
                }
            }
            modules.append(ModuleEntry(id: module.id, origin: module.origin, kind: module.kind, statistics: statistics))
            swiftLinesByModule[module.id] = statistics.swiftLines
            totals += statistics
            byOrigin[module.origin, default: SourceStatistics()] += statistics
            if let package = module.id.package {
                var entry = byPackage[package] ?? (module.origin, 0, SourceStatistics())
                entry.modules += 1
                entry.statistics += statistics
                byPackage[package] = entry
            }
            for dependency in module.unresolvedDependencies where scope.applies(dependency.platforms, to: module.id) {
                unresolved.insert(Unresolved(module: module.id, dependency: dependency))
            }
        }

        let versions = Dictionary(model.packages.map { ($0.identity, $0.pin?.version) }, uniquingKeysWith: { first, _ in first })
        self.modules = modules
        self.packages = byPackage.keys.sorted().map { identity in
            let entry = byPackage[identity]!
            return PackageEntry(identity: identity, origin: entry.origin, version: versions[identity] ?? nil, modules: entry.modules, statistics: entry.statistics)
        }
        self.totals = totals
        self.byOrigin = byOrigin
        self.swiftLinesByFile = lines
        self.swiftLinesByModule = swiftLinesByModule
        uniqueSwiftFiles = swiftPaths.count
        productionSwiftFiles = productionSwiftPaths.count
        filesInSeveralModules = owners.values.filter { $0 > 1 }.count
        unresolvedDependencies = unresolved.sorted { ($0.module, $0.dependency) < ($1.module, $1.dependency) }
        let missing = Set(model.missingPackages)
        missingPackages = Set(unresolved.compactMap(\.dependency.package)).filter(missing.contains).sorted()
    }
}

enum LineCounter {
    /// The number of line feeds in a file, or 0 if it cannot be read.
    static func lines(inFileAt path: String) -> Int {
        guard let data = FileManager.default.contents(atPath: path) else { return 0 }
        return data.withUnsafeBytes { buffer in
            var count = 0
            for byte in buffer where byte == 0x0A {
                count += 1
            }
            return count
        }
    }
}
