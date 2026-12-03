import Foundation

/// Finds source files in a directory tree.
enum SourceDirectory {
    /// Directory extensions that hold one resource, not sources.
    static let opaqueDirectoryExtensions: Set<String> = [
        "nib", "xib", "storyboard", "xcassets", "xcstrings", "xcdatamodeld", "xcdatamodel",
        "xcmappingmodel", "metal", "docc", "xcprivacy",
    ]

    /// Directory extensions that are never part of a target.
    static let ignoredDirectoryExtensions: Set<String> = ["xcodeproj", "playground", "xcworkspace"]

    /// Every file below `root`, as absolute paths in a stable order.
    ///
    /// Hidden entries are skipped. Symbolic links to directories are followed, and a directory
    /// reached twice is read once. `descend` decides whether a directory is entered.
    static func files(in root: String, descend: (_ directory: String) -> Bool = { _ in true }) -> [String] {
        let manager = FileManager.default
        var files = [String]()
        var visited = Set<String>()
        var queue = [root]

        while let directory = queue.popLast() {
            let real = URL(fileURLWithPath: directory).resolvingSymlinksInPath().path
            guard visited.insert(real).inserted else { continue }
            guard let names = try? manager.contentsOfDirectory(atPath: directory) else { continue }
            for name in names where !name.hasPrefix(".") {
                let path = "\(directory)/\(name)"
                var isDirectory: ObjCBool = false
                // `fileExists` follows symbolic links, so a broken link is skipped here.
                guard manager.fileExists(atPath: path, isDirectory: &isDirectory) else { continue }
                if isDirectory.boolValue {
                    if descend(path) {
                        queue.append(path)
                    }
                } else {
                    files.append(path)
                }
            }
        }
        return files.sorted()
    }

    /// The compiled files below `root`, as paths relative to it. Used for folders that Xcode
    /// keeps in sync with the file system.
    static func compiledFiles(in root: String) -> [String] {
        let all = files(in: root) { directory in
            let fileExtension = pathExtension(directory)
            return !opaqueDirectoryExtensions.contains(fileExtension) && !ignoredDirectoryExtensions.contains(fileExtension)
        }
        return all.filter { SourceLanguage(path: $0) != nil }.map { String($0.dropFirst(root.count + 1)) }
    }

    static func pathExtension(_ path: String) -> String {
        let name = path.split(separator: "/").last ?? Substring(path)
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return String(name[name.index(after: dot)...])
    }
}
