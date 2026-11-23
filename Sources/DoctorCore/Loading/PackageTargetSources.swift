import Foundation

/// Works out which files a package target compiles, following SwiftPM's rules.
enum PackageTargetSources {
    private static let predefinedSourceDirectories = ["Sources", "Source", "src", "srcs"]
    private static let predefinedTestDirectories = ["Tests", "Sources", "Source", "src", "srcs"]
    private static let predefinedPluginDirectories = ["Plugins"]

    /// The directory that holds the target's sources, or `nil` if there is none.
    static func directory(of target: PackageManifest.Target, in manifest: PackageManifest, packageDirectory: String) -> String? {
        let isDirectory = Paths.isDirectory

        if let path = target.path {
            if path.isEmpty || path == "." {
                return packageDirectory
            }
            let directory = Paths.join(packageDirectory, path)
            return isDirectory(directory) ? directory : nil
        }

        let candidates: [String]
        switch target.kind {
        case .test: candidates = predefinedTestDirectories
        case .plugin: candidates = predefinedPluginDirectories
        default: candidates = predefinedSourceDirectories
        }
        let predefined = "\(packageDirectory)/\(candidates.first { isDirectory("\(packageDirectory)/\($0)") } ?? candidates[0])"
        let directory = "\(predefined)/\(target.name)"
        if isDirectory(directory) {
            return directory
        }

        // From tools version 5.9, a target that is the only one of its kind may use the whole
        // predefined directory.
        if manifest.toolsVersion(isAtLeast: 5, 9) {
            let similar = manifest.targets.filter { other in
                switch target.kind {
                case .test: return other.kind == .test
                case .plugin: return other.kind == .plugin
                default: return other.kind != .test && other.kind != .plugin
                }
            }
            if similar.count == 1, isDirectory(predefined) {
                return predefined
            }
        }
        return nil
    }

    /// The files the target compiles, sorted by path.
    static func files(of target: PackageManifest.Target, in manifest: PackageManifest, packageDirectory: String) -> [SourceFile] {
        guard target.kind != .binary, target.kind != .system,
              let directory = directory(of: target, in: manifest, packageDirectory: packageDirectory) else {
            return []
        }

        let excluded = Set(target.exclude.map { Paths.join(directory, $0) })
        let resources = target.resources.map { Paths.join(directory, $0.path) }
        let copiedDirectories = Set(target.resources.filter(\.isCopy).map { Paths.join(directory, $0.path) })
        let declaredSources = target.sources.map { $0.map { Paths.join(directory, $0) } }

        func isWithin(_ path: String, _ ancestors: some Sequence<String>) -> Bool {
            ancestors.contains { path == $0 || path.hasPrefix($0 + "/") }
        }

        let all = SourceDirectory.files(in: directory) { subdirectory in
            if excluded.contains(subdirectory) || copiedDirectories.contains(subdirectory) {
                return false
            }
            let fileExtension = SourceDirectory.pathExtension(subdirectory)
            if SourceDirectory.ignoredDirectoryExtensions.contains(fileExtension) {
                return false
            }
            if let declaredSources, isWithin(subdirectory, declaredSources) {
                return true
            }
            if manifest.toolsVersion(isAtLeast: 5, 6) {
                return !SourceDirectory.opaqueDirectoryExtensions.contains(fileExtension)
            }
            if manifest.toolsVersion(isAtLeast: 5, 3) {
                // Before 5.6, any directory with an extension other than `.lproj` was a resource.
                return fileExtension.isEmpty || fileExtension == "lproj"
            }
            return true
        }

        var sources = [SourceFile]()
        for path in all {
            if excluded.contains(path) || isWithin(path, resources) {
                continue
            }
            // The manifest in the package root is not a source of a target rooted there.
            if directory == packageDirectory {
                let name = path.dropFirst(directory.count + 1)
                if name == "Package.swift" || (name.hasPrefix("Package@swift-") && name.hasSuffix(".swift") && !name.contains("/")) {
                    continue
                }
            }
            if let declaredSources, !isWithin(path, declaredSources) {
                continue
            }
            if let language = SourceLanguage(path: path) {
                sources.append(SourceFile(path: path, language: language))
            }
        }
        return sources
    }
}
