import Foundation

/// Something went wrong that the user can fix by changing the input.
public struct DoctorError: Error, CustomStringConvertible, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// A problem that did not stop the analysis but may make its result incomplete.
public struct Diagnostic: Hashable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

/// The project description the model was read from.
public struct ProjectSource: Sendable {
    public enum Kind: String, Sendable {
        /// An XcodeGen spec.
        case xcodegen
        /// An `.xcodeproj` directory.
        case xcodeproj
        /// A standalone SwiftPM package (`Package.swift`).
        case swiftPackage = "swift-package"
    }

    public let kind: Kind
    /// The absolute path of the spec file or the `.xcodeproj` directory.
    public let path: String
    public let name: String
    /// Every file that was read: the spec and the specs it includes, or the project file.
    public let files: [String]

    public init(kind: Kind, path: String, name: String, files: [String]) {
        self.kind = kind
        self.path = path
        self.name = name
        self.files = files
    }
}

/// A scheme and the modules it builds directly.
public struct SchemeDescription: Sendable {
    public let name: String
    public let targets: [ModuleID]
    /// `true` when the scheme is not in the project and stands for the target of the same name,
    /// the way Xcode creates schemes automatically.
    public let isImplicit: Bool
    /// Names in the scheme's build action that are not targets of the project, such as
    /// targets of another project. They are not part of the model.
    public let unknownTargets: [String]

    public init(name: String, targets: [ModuleID], isImplicit: Bool = false, unknownTargets: [String] = []) {
        self.name = name
        self.targets = targets
        self.isImplicit = isImplicit
        self.unknownTargets = unknownTargets
    }
}

/// A pinned package version from `Package.resolved`.
public struct PackagePin: Sendable, Equatable {
    public let identity: String
    public let location: String?
    public let version: String?
    public let revision: String?
    public let branch: String?

    public init(identity: String, location: String?, version: String?, revision: String?, branch: String?) {
        self.identity = identity
        self.location = location
        self.version = version
        self.revision = revision
        self.branch = branch
    }
}

/// A Swift package that was read.
public struct PackageRecord: Sendable {
    public let identity: String
    /// The name the manifest declares.
    public let name: String
    public let origin: ModuleOrigin
    public let directory: String
    public let pin: PackagePin?
    /// `true` when the manifest was read without a Swift toolchain, so its contents may be
    /// incomplete.
    public let isApproximate: Bool

    public init(identity: String, name: String, origin: ModuleOrigin, directory: String, pin: PackagePin?, isApproximate: Bool) {
        self.identity = identity
        self.name = name
        self.origin = origin
        self.directory = directory
        self.pin = pin
        self.isApproximate = isApproximate
    }
}

/// Build-related facts extracted from CI workflow files (such as `.github/workflows/*.yml`).
public struct CIWorkflowInfo: Sendable, Equatable {
    public var files: [String]
    public var xcodebuildFlags: Set<String>
    public var commandLineSettings: [String: String]
    public var xcodeVersions: [String]
    /// Workflow file paths where each `KEY=VALUE` build setting was observed.
    public var settingFiles: [String: [String]]
    /// Workflow file paths where each `xcodebuild` flag was observed.
    public var flagFiles: [String: [String]]
    /// Workflow file paths that actually invoke `xcodebuild`.
    public var xcodebuildFiles: [String]

    public init(
        files: [String] = [],
        xcodebuildFlags: Set<String> = [],
        commandLineSettings: [String: String] = [:],
        xcodeVersions: [String] = [],
        settingFiles: [String: [String]] = [:],
        flagFiles: [String: [String]] = [:],
        xcodebuildFiles: [String] = []
    ) {
        self.files = files
        self.xcodebuildFlags = xcodebuildFlags
        self.commandLineSettings = commandLineSettings
        self.xcodeVersions = xcodeVersions
        self.settingFiles = settingFiles
        self.flagFiles = flagFiles
        self.xcodebuildFiles = xcodebuildFiles
    }
}

/// Everything the rules read: the modules of a repository, how they depend on each other, and
/// which of them each scheme builds.
public struct BuildModel: Sendable {
    /// The absolute path of the repository.
    public let root: String
    public let project: ProjectSource
    public var modules: [ModuleID: Module]
    /// The schemes of the project, sorted by name.
    public var schemes: [SchemeDescription]
    /// The packages that were read, sorted by identity.
    public var packages: [PackageRecord]
    public var pins: [PackagePin]
    /// Identities of packages that are depended on but have no sources on disk.
    public var missingPackages: [String]
    public var diagnostics: [Diagnostic]
    /// Project-level resolved build settings for the selected configuration.
    public var projectBuildSettings: [String: String]
    /// Project-level resolved build settings for the Release configuration, when present.
    public var releaseProjectBuildSettings: [String: String]
    /// Modules known to link dynamically (dynamic frameworks/libraries and `.dynamic` SwiftPM products).
    public var dynamicModules: Set<ModuleID>
    /// Facts parsed from CI workflow files in the repository.
    public var ciWorkflows: CIWorkflowInfo

    public init(
        root: String,
        project: ProjectSource,
        modules: [ModuleID: Module],
        schemes: [SchemeDescription],
        packages: [PackageRecord],
        pins: [PackagePin],
        missingPackages: [String],
        diagnostics: [Diagnostic],
        projectBuildSettings: [String: String] = [:],
        releaseProjectBuildSettings: [String: String] = [:],
        dynamicModules: Set<ModuleID> = [],
        ciWorkflows: CIWorkflowInfo = CIWorkflowInfo()
    ) {
        self.root = root
        self.project = project
        self.modules = modules
        self.schemes = schemes
        self.packages = packages
        self.pins = pins
        self.missingPackages = missingPackages
        self.diagnostics = diagnostics
        self.projectBuildSettings = projectBuildSettings
        self.releaseProjectBuildSettings = releaseProjectBuildSettings
        self.dynamicModules = dynamicModules
        self.ciWorkflows = ciWorkflows
    }

    /// A path relative to the repository when the file is inside it, otherwise unchanged.
    public func displayPath(_ path: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}
