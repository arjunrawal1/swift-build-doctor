import Foundation

/// The sources of remote packages on disk: one directory per package, as Xcode writes them to
/// `SourcePackages/checkouts`.
struct PackageCheckouts: Sendable {
    /// The directory that holds the checkouts, if there is one.
    let directory: String?
    /// Checkout directory by package identity.
    private let directories: [String: String]

    /// - Parameter pins: When given, the directory was filled by `PackageFetcher`, and only
    ///   the packages it fetched at the revision that is pinned now are used.
    init(directory: String?, fetchedFor pins: [PackagePin]? = nil) {
        self.directory = directory
        let revisions = pins.map { pins in
            Dictionary(pins.compactMap { pin in pin.revision.map { (pin.identity, $0) } }, uniquingKeysWith: { first, _ in first })
        }
        var directories = [String: String]()
        if let directory {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).sorted()
            for name in names where !name.hasPrefix(".") {
                let path = "\(directory)/\(name)"
                let identity = PackageIdentity.from(directory: name)
                guard Paths.isFile("\(path)/Package.swift") else { continue }
                if let revisions {
                    let marker = FileManager.default.contents(atPath: "\(path)/\(PackageFetcher.revisionMarker)")
                    guard let marker, String(decoding: marker, as: UTF8.self) == revisions[identity] else { continue }
                }
                directories[identity] = path
            }
        }
        self.directories = directories
    }

    var identities: [String] {
        directories.keys.sorted()
    }

    func directory(for identity: String) -> String? {
        directories[identity]
    }

    /// The checkouts directory to use when none is named: inside the repository, where
    /// `xcodebuild -clonedSourcePackagesDirPath` and `swift build` put them.
    static func locate(root: String, projectDirectory: String) -> String? {
        var candidates = [String]()
        for base in [projectDirectory, root] {
            candidates.append("\(base)/SourcePackages/checkouts")
            candidates.append("\(base)/.build/checkouts")
        }
        return candidates.first(where: Paths.isDirectory)
    }
}

/// Downloads the pinned revision of each package, for `--fetch`.
enum PackageFetcher {
    /// A file in each fetched package that records the revision it is at.
    static let revisionMarker = ".swift-build-doctor-revision"

    /// Fetches every pin that has a repository URL and a revision into `directory`, one
    /// subdirectory per package identity. Packages already at their pinned revision are left
    /// alone. Returns a diagnostic for each package that could not be fetched.
    static func fetch(pins: [PackagePin], into directory: String) throws -> [Diagnostic] {
        guard let git = Subprocess.find("git") else {
            throw DoctorError("`--fetch` needs git, which was not found in PATH.")
        }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let results: [Diagnostic?] = parallelMap(pins, maxConcurrency: 8) { pin in
            guard let location = pin.location, let revision = pin.revision,
                  location.contains("://") || location.contains("@") else {
                return nil
            }
            let checkout = "\(directory)/\(pin.identity)"
            let marker = "\(checkout)/\(revisionMarker)"
            if let existing = FileManager.default.contents(atPath: marker), String(decoding: existing, as: UTF8.self) == revision {
                return nil
            }
            try? FileManager.default.removeItem(atPath: checkout)
            do {
                try FileManager.default.createDirectory(atPath: checkout, withIntermediateDirectories: true)
                let steps = [
                    ["init", "--quiet"],
                    ["fetch", "--quiet", "--depth", "1", location, revision],
                    ["-c", "advice.detachedHead=false", "checkout", "--quiet", "FETCH_HEAD"],
                ]
                for arguments in steps {
                    let result = try Subprocess.run(git, arguments, workingDirectory: checkout)
                    guard result.succeeded else {
                        try? FileManager.default.removeItem(atPath: checkout)
                        let detail = result.errorText.split(separator: "\n").last.map(String.init) ?? "git failed"
                        return Diagnostic("Could not fetch \(pin.identity) from \(location): \(detail)")
                    }
                }
                try Data(revision.utf8).write(to: URL(fileURLWithPath: marker))
                return nil
            } catch {
                try? FileManager.default.removeItem(atPath: checkout)
                return Diagnostic("Could not fetch \(pin.identity) from \(location): \(error)")
            }
        }
        return results.compactMap { $0 }
    }
}
