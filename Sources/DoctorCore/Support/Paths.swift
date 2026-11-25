import Foundation

/// Path handling that never touches the file system, so that the same input gives the same
/// string on every platform.
public enum Paths {
    /// Removes `.` and empty components and resolves `..` lexically.
    public static func normalize(_ path: String) -> String {
        let isAbsolute = path.hasPrefix("/")
        var components = [Substring]()
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".":
                continue
            case "..":
                if let last = components.last, last != ".." {
                    components.removeLast()
                } else if !isAbsolute {
                    components.append(component)
                }
            default:
                components.append(component)
            }
        }
        let joined = components.joined(separator: "/")
        if isAbsolute {
            return "/" + joined
        }
        return joined.isEmpty ? "." : joined
    }

    /// `component` if it is absolute, otherwise `component` below `base`. The result is normalized.
    public static func join(_ base: String, _ component: String) -> String {
        component.hasPrefix("/") ? normalize(component) : normalize("\(base)/\(component)")
    }

    /// An absolute, normalized path for something the user typed.
    public static func absolute(_ path: String, relativeTo base: String = FileManager.default.currentDirectoryPath) -> String {
        join(base, path)
    }

    public static func parent(_ path: String) -> String {
        join(path, "..")
    }

    public static func lastComponent(_ path: String) -> String {
        String(path.split(separator: "/", omittingEmptySubsequences: true).last ?? Substring(path))
    }

    public static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    public static func isFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// Whether `path` is `ancestor` or below it.
    public static func isWithin(_ path: String, _ ancestor: String) -> Bool {
        path == ancestor || path.hasPrefix(ancestor.hasSuffix("/") ? ancestor : ancestor + "/")
    }

    /// Resolves filesystem symlinks (such as `/tmp` -> `/private/tmp` or `/var` -> `/private/var` on macOS).
    public static func canonical(_ path: String) -> String {
        let normalized = normalize(path)
        return normalize(URL(fileURLWithPath: normalized).resolvingSymlinksInPath().path)
    }

    /// Returns `path` relative to `root`, handling symlinked prefixes like `/private/tmp` vs `/tmp`.
    public static func relativePath(_ path: String, to root: String) -> String {
        let normPath = normalize(path)
        let normRoot = normalize(root)
        let directPrefix = normRoot.hasSuffix("/") ? normRoot : normRoot + "/"
        if normPath.hasPrefix(directPrefix) {
            return String(normPath.dropFirst(directPrefix.count))
        }
        if normPath == normRoot {
            return "."
        }
        let canonPath = canonical(normPath)
        let canonRoot = canonical(normRoot)
        let canonPrefix = canonRoot.hasSuffix("/") ? canonRoot : canonRoot + "/"
        if canonPath.hasPrefix(canonPrefix) {
            return String(canonPath.dropFirst(canonPrefix.count))
        }
        if canonPath == canonRoot {
            return "."
        }
        return normPath
    }
}
