import Foundation

/// Identifies one module: a target of the Xcode project, or a target of a Swift package.
public struct ModuleID: Hashable, Comparable, Sendable, CustomStringConvertible {
    /// The identity of the package that declares the target, or `nil` for a project target.
    public let package: String?
    /// The target's name.
    public let name: String

    public init(package: String?, name: String) {
        self.package = package
        self.name = name
    }

    public static func project(_ name: String) -> ModuleID {
        ModuleID(package: nil, name: name)
    }

    /// `project:App` for a project target, `identity:Target` for a package target.
    public var description: String {
        "\(package ?? "project"):\(name)"
    }

    public static func < (lhs: ModuleID, rhs: ModuleID) -> Bool {
        // Project targets sort before package targets.
        switch (lhs.package, rhs.package) {
        case (nil, .some): return true
        case (.some, nil): return false
        case let (left?, right?) where left != right: return left < right
        default: return lhs.name < rhs.name
        }
    }
}

/// Where a module's code comes from.
public enum ModuleOrigin: String, Sendable, CaseIterable {
    /// A target of the Xcode project.
    case project
    /// A target of a package inside the repository.
    case localPackage = "local-package"
    /// A target of a package fetched from elsewhere.
    case remotePackage = "remote-package"

    public var isFirstParty: Bool {
        self != .remotePackage
    }
}

/// What a module builds.
public enum ModuleKind: String, Sendable {
    // Project targets.
    case application
    case appExtension = "app-extension"
    case framework
    case staticLibrary = "static-library"
    case dynamicLibrary = "dynamic-library"
    case bundle
    case tests
    case commandLineTool = "command-line-tool"
    case aggregate
    case otherProduct = "other"

    // Package targets.
    case library
    case executable
    case macro
    case plugin
    case binary
    case systemLibrary = "system-library"
}

/// The language of a compiled source file.
public enum SourceLanguage: String, Sendable {
    case swift
    /// C, C++, Objective-C and Objective-C++.
    case cFamily = "c-family"
}

extension SourceLanguage {
    /// The language compiled for a file with this extension, or `nil` if the file is not compiled.
    public init?(fileExtension: String) {
        switch fileExtension {
        case "swift": self = .swift
        case "c", "m", "mm", "cc", "cpp", "cxx": self = .cFamily
        default: return nil
        }
    }

    public init?(path: String) {
        let name = path.split(separator: "/").last ?? Substring(path)
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else {
            return nil
        }
        self.init(fileExtension: String(name[name.index(after: dot)...]))
    }
}

/// One file that a module compiles.
public struct SourceFile: Hashable, Comparable, Sendable {
    /// The absolute path of the file.
    public let path: String
    public let language: SourceLanguage

    public init(path: String, language: SourceLanguage) {
        self.path = path
        self.language = language
    }

    public static func < (lhs: SourceFile, rhs: SourceFile) -> Bool {
        lhs.path < rhs.path
    }
}

/// A dependency of one module on another.
public struct ModuleDependency: Hashable, Sendable {
    public let module: ModuleID
    /// The platforms the dependency applies to, in SwiftPM's spelling (`ios`, `macos`, ...).
    /// `nil` means every platform.
    public let platforms: Set<String>?

    public init(module: ModuleID, platforms: Set<String>? = nil) {
        self.module = module
        self.platforms = platforms
    }

    /// Whether the dependency applies when building for `platform`. An unknown platform keeps
    /// every dependency, so that a build is never under-counted.
    public func applies(to platform: String?) -> Bool {
        guard let platforms, let platform else { return true }
        return platforms.contains(platform)
    }
}

/// A declared dependency that could not be matched to a module.
public struct UnresolvedDependency: Hashable, Comparable, Sendable {
    /// The product or target name.
    public let name: String
    /// The identity of the package the dependency should come from, when that is known.
    public let package: String?
    /// The platforms the dependency applies to; `nil` means every platform.
    public let platforms: Set<String>?

    public init(name: String, package: String? = nil, platforms: Set<String>? = nil) {
        self.name = name
        self.package = package
        self.platforms = platforms
    }

    public static func < (lhs: UnresolvedDependency, rhs: UnresolvedDependency) -> Bool {
        (lhs.name, lhs.package ?? "") < (rhs.name, rhs.package ?? "")
    }
}

/// A Run Script build phase attached to a project target.
public struct ScriptPhase: Hashable, Sendable {
    public let name: String
    public let script: String
    public let inputPaths: [String]
    public let inputFileListPaths: [String]
    public let outputPaths: [String]
    public let outputFileListPaths: [String]
    public let basedOnDependencyAnalysis: Bool
    public let runOnlyForDeploymentPostprocessing: Bool

    public init(
        name: String,
        script: String = "",
        inputPaths: [String] = [],
        inputFileListPaths: [String] = [],
        outputPaths: [String] = [],
        outputFileListPaths: [String] = [],
        basedOnDependencyAnalysis: Bool = true,
        runOnlyForDeploymentPostprocessing: Bool = false
    ) {
        self.name = name
        self.script = script
        self.inputPaths = inputPaths
        self.inputFileListPaths = inputFileListPaths
        self.outputPaths = outputPaths
        self.outputFileListPaths = outputFileListPaths
        self.basedOnDependencyAnalysis = basedOnDependencyAnalysis
        self.runOnlyForDeploymentPostprocessing = runOnlyForDeploymentPostprocessing
    }

    public var hasDeclaredOutputs: Bool {
        !outputPaths.isEmpty || !outputFileListPaths.isEmpty
    }
}

/// A target and what it compiles.
public struct Module: Sendable {
    public let id: ModuleID
    public let origin: ModuleOrigin
    public let kind: ModuleKind
    /// The platform a project target builds for, in SwiftPM's spelling, when it can be told
    /// from the build settings. Package targets take the platform of whatever depends on them.
    public var platform: String?
    /// The directory of a package target's sources.
    public var directory: String?
    /// The files the module compiles, sorted by path.
    public var sources: [SourceFile]
    public var dependencies: [ModuleDependency]
    /// Declared dependencies that could not be matched to a module.
    public var unresolvedDependencies: [UnresolvedDependency]
    /// Resolved build settings for the selected configuration (project targets only).
    public var buildSettings: [String: String]
    /// Resolved build settings for the Release configuration, when one exists (project targets only).
    public var releaseBuildSettings: [String: String]
    /// Shell script build phases attached to this target (project targets only).
    public var scriptPhases: [ScriptPhase]
    /// Absolute paths of bundle resources belonging to this target (for asset/privacy checks).
    public var resources: [String]
    /// Names of dynamic frameworks embedded by this target (from Copy Files / Embed Frameworks phases).
    public var embeddedFrameworks: [String]
    /// Resolved absolute path to the target's Info.plist, when configured and present on disk.
    public var infoPlistPath: String?

    public init(
        id: ModuleID,
        origin: ModuleOrigin,
        kind: ModuleKind,
        platform: String? = nil,
        directory: String? = nil,
        sources: [SourceFile] = [],
        dependencies: [ModuleDependency] = [],
        unresolvedDependencies: [UnresolvedDependency] = [],
        buildSettings: [String: String] = [:],
        releaseBuildSettings: [String: String] = [:],
        scriptPhases: [ScriptPhase] = [],
        resources: [String] = [],
        embeddedFrameworks: [String] = [],
        infoPlistPath: String? = nil
    ) {
        self.id = id
        self.origin = origin
        self.kind = kind
        self.platform = platform
        self.directory = directory
        self.sources = sources
        self.dependencies = dependencies
        self.unresolvedDependencies = unresolvedDependencies
        self.buildSettings = buildSettings
        self.releaseBuildSettings = releaseBuildSettings
        self.scriptPhases = scriptPhases
        self.resources = resources
        self.embeddedFrameworks = embeddedFrameworks
        self.infoPlistPath = infoPlistPath
    }

    public var name: String { id.name }
}
