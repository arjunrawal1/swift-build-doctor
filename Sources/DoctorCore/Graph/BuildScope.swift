import Foundation

/// The modules one scheme builds.
public struct BuildScope: Sendable {
    public let scheme: SchemeDescription
    public let configuration: String
    /// Every module the scheme builds, directly or as a dependency, sorted.
    public let modules: [ModuleID]
    /// The platforms each module is built for. `nil` in a set stands for an unknown platform.
    public let platforms: [ModuleID: Set<String?>]

    public init(scheme: SchemeDescription, configuration: String, modules: [ModuleID], platforms: [ModuleID: Set<String?>] = [:]) {
        self.scheme = scheme
        self.configuration = configuration
        self.modules = modules
        self.platforms = platforms
    }

    /// Whether something limited to `platforms` applies to `module` in this build.
    public func applies(_ platforms: Set<String>?, to module: ModuleID) -> Bool {
        guard let platforms, let built = self.platforms[module] else { return true }
        return built.contains { $0.map(platforms.contains) ?? true }
    }
}

extension BuildModel {
    /// The names that `scope(scheme:)` accepts: the project's schemes, or its targets when it
    /// has no schemes.
    public var schemeNames: [String] {
        if !schemes.isEmpty {
            return schemes.map(\.name)
        }
        return modules.values.filter { $0.origin == .project }.map(\.name).sorted()
    }

    /// Finds a scheme by name. A target name stands for a scheme that builds that target, the
    /// way Xcode creates schemes automatically.
    public func scheme(named name: String) throws -> SchemeDescription {
        if let scheme = schemes.first(where: { $0.name == name }) {
            return scheme
        }
        if let module = modules[.project(name)] {
            return SchemeDescription(name: name, targets: [module.id], isImplicit: true)
        }
        let names = schemeNames
        if names.isEmpty {
            throw DoctorError("\(project.name) has no schemes and no targets.")
        }
        throw DoctorError("There is no scheme named \"\(name)\". Available: \(names.joined(separator: ", ")).")
    }

    /// Everything a scheme builds: its targets and all their dependencies.
    ///
    /// A dependency that is limited to some platforms is followed only when the module that
    /// declares it is being built for one of them. Project targets know their platform; package
    /// targets are built for the platform of whatever depends on them.
    public func scope(scheme name: String, configuration: String = "Debug") throws -> BuildScope {
        let scheme = try scheme(named: name)

        struct Visit: Hashable {
            let module: ModuleID
            let platform: String?
        }
        var visited = Set<Visit>()
        var stack = scheme.targets.map { Visit(module: $0, platform: modules[$0]?.platform) }
        while let visit = stack.popLast() {
            guard let module = modules[visit.module], visited.insert(visit).inserted else { continue }
            for dependency in module.dependencies where dependency.applies(to: visit.platform) {
                let platform = modules[dependency.module]?.platform ?? visit.platform
                stack.append(Visit(module: dependency.module, platform: platform))
            }
        }
        var platforms = [ModuleID: Set<String?>]()
        for visit in visited {
            platforms[visit.module, default: []].insert(visit.platform)
        }
        return BuildScope(scheme: scheme, configuration: configuration, modules: platforms.keys.sorted(), platforms: platforms)
    }
}
