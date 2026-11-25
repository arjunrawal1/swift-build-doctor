import Foundation

/// Reads `Package.resolved` files, in all three format versions.
enum PackageResolved {
    static func read(path: String) throws -> [PackagePin] {
        guard let data = FileManager.default.contents(atPath: path) else {
            throw DoctorError("Could not read \(path).")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DoctorError("\(path) is not a valid Package.resolved file.")
        }
        // Version 1 nests the pins under "object" and names fields differently.
        let pins = root["pins"] as? [[String: Any]]
            ?? (root["object"] as? [String: Any])?["pins"] as? [[String: Any]]
            ?? []
        return pins.compactMap { pin -> PackagePin? in
            let location = pin["location"] as? String ?? pin["repositoryURL"] as? String
            guard let identity = pin["identity"] as? String ?? location.map(PackageIdentity.from(url:)) else {
                return nil
            }
            let state = pin["state"] as? [String: Any] ?? [:]
            return PackagePin(
                identity: identity.lowercased(),
                location: location,
                version: state["version"] as? String,
                revision: state["revision"] as? String,
                branch: state["branch"] as? String
            )
        }.sorted { $0.identity < $1.identity }
    }

    /// Where Xcode and SwiftPM keep the file for a project, most specific first.
    static func locate(project: ProjectSource, root: String) -> String? {
        var candidates = [String]()
        let projectDirectory: String
        switch project.kind {
        case .xcodeproj:
            projectDirectory = project.path
        case .xcodegen:
            // The generated project is usually not committed, but its Package.resolved is.
            projectDirectory = Paths.join(Paths.parent(project.path), "\(project.name).xcodeproj")
        case .swiftPackage:
            projectDirectory = Paths.parent(project.path)
            candidates.append("\(projectDirectory)/Package.resolved")
        }
        candidates.append("\(projectDirectory)/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")

        for directory in [Paths.parent(projectDirectory), root] {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).sorted()
            for name in names where name.hasSuffix(".xcworkspace") {
                candidates.append("\(directory)/\(name)/xcshareddata/swiftpm/Package.resolved")
            }
            for name in names where name.hasSuffix(".xcodeproj") {
                candidates.append("\(directory)/\(name)/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
            }
            candidates.append("\(directory)/Package.resolved")
        }
        return candidates.first(where: Paths.isFile)
    }
}
