import Foundation

/// A Swift package manifest, reduced to what the module graph needs.
struct PackageManifest: Sendable, Equatable {
    struct Dependency: Sendable, Equatable {
        enum Location: Sendable, Equatable {
            /// A package in a directory.
            case fileSystem(path: String)
            /// A package fetched from a repository or a registry.
            case remote(url: String?)
        }

        let identity: String
        let location: Location
        /// The name the manifest gives the dependency, when it differs from the identity.
        let explicitName: String?
        /// Traits of the dependency that this package switches on, besides its defaults.
        var requestedTraits: [String] = []
    }

    struct Product: Sendable, Equatable {
        let name: String
        let targets: [String]
        let isDynamic: Bool

        init(name: String, targets: [String], isDynamic: Bool = false) {
            self.name = name
            self.targets = targets
            self.isDynamic = isDynamic
        }
    }

    struct TargetDependency: Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            /// `.target(name:)`
            case target
            /// `.product(name:package:)`
            case product(package: String?)
            /// A bare name: a target of this package, or a product of a dependency.
            case byName
        }

        let name: String
        let kind: Kind
        let platforms: Set<String>?
        /// Traits of the declaring package, one of which must be enabled for the dependency
        /// to apply. `nil` means it always applies.
        var traits: Set<String>? = nil
    }

    enum TargetKind: String, Sendable {
        case regular, executable, test, system, binary, plugin, macro
    }

    struct Target: Sendable, Equatable {
        let name: String
        let kind: TargetKind
        let path: String?
        let exclude: [String]
        let sources: [String]?
        /// Paths of declared resources, with whether the rule is `.copy`.
        let resources: [Resource]
        let dependencies: [TargetDependency]
        /// Build tool plugins the target applies.
        let plugins: [TargetDependency]
    }

    struct Resource: Sendable, Equatable {
        let path: String
        let isCopy: Bool
    }

    let name: String
    /// The tools version, as `[major, minor, patch]`.
    let toolsVersion: [Int]
    let dependencies: [Dependency]
    let products: [Product]
    let targets: [Target]
    /// Traits by name, each with the traits it switches on. The trait named `default` lists
    /// the traits that are on unless a client says otherwise.
    var traits: [String: [String]] = [:]
    /// `true` when the manifest was read without evaluating it.
    var isApproximate = false

    /// The traits that are on when `requested` are asked for on top of the defaults.
    func enabledTraits(requested: some Sequence<String>) -> Set<String> {
        var enabled = Set<String>()
        var queue = Array(requested) + ["default"]
        while let name = queue.popLast() {
            if name != "default", !enabled.insert(name).inserted {
                continue
            }
            queue += traits[name] ?? []
        }
        return enabled
    }

    func toolsVersion(isAtLeast major: Int, _ minor: Int) -> Bool {
        let own = toolsVersion + [0, 0]
        return (own[0], own[1]) >= (major, minor)
    }
}

extension PackageManifest {
    /// Decodes the JSON that `swift package dump-package` prints.
    init(dumpPackageJSON data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = root["name"] as? String else {
            throw DoctorError("The output of `swift package dump-package` is not a package description.")
        }
        self.name = name

        let version = (root["toolsVersion"] as? [String: Any])?["_version"] as? String ?? ""
        toolsVersion = version.split(separator: ".").prefix(3).map { component in
            Int(component.prefix { $0.isNumber }) ?? 0
        }

        dependencies = (root["dependencies"] as? [[String: Any]] ?? []).compactMap(Self.dependency)
        products = (root["products"] as? [[String: Any]] ?? []).compactMap { product in
            guard let name = product["name"] as? String else { return nil }
            let typeDict = product["type"] as? [String: Any]
            let libTypes = typeDict?["library"] as? [String] ?? []
            let isDynamic = libTypes.contains("dynamic")
            return Product(name: name, targets: product["targets"] as? [String] ?? [], isDynamic: isDynamic)
        }
        targets = (root["targets"] as? [[String: Any]] ?? []).compactMap(Self.target)
        for trait in root["traits"] as? [[String: Any]] ?? [] {
            if let name = trait["name"] as? String {
                traits[name] = trait["enabledTraits"] as? [String] ?? []
            }
        }
    }

    private static func dependency(_ json: [String: Any]) -> Dependency? {
        guard let (kind, value) = json.first,
              let payload = (value as? [[String: Any]])?.first,
              let identity = payload["identity"] as? String else {
            return nil
        }
        let explicitName = payload["nameForTargetDependencyResolutionOnly"] as? String
        // A trait that is requested only under a condition is left out: whether the condition
        // holds depends on this package's own traits.
        let requestedTraits = (payload["traits"] as? [[String: Any]] ?? []).compactMap { trait -> String? in
            guard trait["condition"] == nil, let name = trait["name"] as? String, name != "default" else { return nil }
            return name
        }
        let location: Dependency.Location
        switch kind {
        case "fileSystem":
            guard let path = payload["path"] as? String else { return nil }
            location = .fileSystem(path: path)
        case "sourceControl":
            let json = payload["location"] as? [String: Any] ?? [:]
            if let local = (json["local"] as? [String])?.first {
                location = .fileSystem(path: local)
            } else {
                location = .remote(url: (json["remote"] as? [[String: Any]])?.first?["urlString"] as? String)
            }
        default:
            location = .remote(url: nil)
        }
        return Dependency(identity: identity, location: location, explicitName: explicitName, requestedTraits: requestedTraits)
    }

    private static func target(_ json: [String: Any]) -> Target? {
        guard let name = json["name"] as? String,
              let kind = TargetKind(rawValue: json["type"] as? String ?? "") else {
            return nil
        }
        let resources = (json["resources"] as? [[String: Any]] ?? []).compactMap { resource -> Resource? in
            guard let path = resource["path"] as? String else { return nil }
            let rule = resource["rule"] as? [String: Any] ?? [:]
            return Resource(path: path, isCopy: rule["copy"] != nil)
        }
        return Target(
            name: name,
            kind: kind,
            path: json["path"] as? String,
            exclude: json["exclude"] as? [String] ?? [],
            sources: json["sources"] as? [String],
            resources: resources,
            dependencies: (json["dependencies"] as? [[String: Any]] ?? []).compactMap(targetDependency),
            plugins: (json["pluginUsages"] as? [[String: Any]] ?? []).compactMap(pluginUsage)
        )
    }

    /// `{"byName": [name, condition]}`, `{"target": [name, condition]}` or
    /// `{"product": [name, package, moduleAliases, condition]}`.
    private static func targetDependency(_ json: [String: Any]) -> TargetDependency? {
        guard let (kind, value) = json.first, let fields = value as? [Any], let name = fields.first as? String else {
            return nil
        }
        let condition = fields.dropFirst().compactMap { $0 as? [String: Any] }.last { $0["platformNames"] != nil || $0["traits"] != nil }
        let platformNames = condition?["platformNames"] as? [String]
        let platforms = platformNames.flatMap { $0.isEmpty ? nil : Set($0.map { $0.lowercased() }) }
        let traits = (condition?["traits"] as? [String]).flatMap { $0.isEmpty ? nil : Set($0) }
        switch kind {
        case "byName":
            return TargetDependency(name: name, kind: .byName, platforms: platforms, traits: traits)
        case "target":
            return TargetDependency(name: name, kind: .target, platforms: platforms, traits: traits)
        case "product":
            let package = fields.count > 1 ? fields[1] as? String : nil
            return TargetDependency(name: name, kind: .product(package: package), platforms: platforms, traits: traits)
        default:
            return nil
        }
    }

    /// `{"plugin": [name, package]}`.
    private static func pluginUsage(_ json: [String: Any]) -> TargetDependency? {
        guard let fields = json["plugin"] as? [Any], let name = fields.first as? String else {
            return nil
        }
        let package = fields.count > 1 ? fields[1] as? String : nil
        return TargetDependency(name: name, kind: package == nil ? .byName : .product(package: package), platforms: nil)
    }
}
