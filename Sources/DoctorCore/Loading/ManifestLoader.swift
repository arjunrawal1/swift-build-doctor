import Foundation

/// Reads package manifests by evaluating them with `swift package dump-package`.
///
/// Evaluation needs a Swift toolchain and takes up to a second per manifest, so results are
/// cached on disk, keyed by the manifest's contents, its location and the toolchain.
struct ManifestLoader: Sendable {
    /// The `swift` executable, or `nil` when no toolchain is installed.
    let swiftPath: String?
    /// Where evaluated manifests are kept, or `nil` to evaluate every time.
    let cacheDirectory: String?
    /// Environment passed to `swift`.
    let environment: [String: String]
    /// Identifies the toolchain in cache keys.
    private let toolchainKey: String

    init(
        swiftPath: String?,
        cacheDirectory: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.swiftPath = swiftPath
        self.cacheDirectory = cacheDirectory
        self.environment = environment
        var key = "none"
        if let swiftPath, let result = try? Subprocess.run(swiftPath, ["--version"], environment: environment), result.succeeded {
            key = String(decoding: result.standardOutput + result.standardError, as: UTF8.self)
        }
        toolchainKey = key
    }

    /// The default cache directory for the current user.
    static func defaultCacheDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let override = environment["SWIFT_DOCTOR_CACHE"], !override.isEmpty {
            return override
        }
        #if os(macOS)
        guard let home = environment["HOME"], !home.isEmpty else { return nil }
        return "\(home)/Library/Caches/swift-doctor"
        #else
        if let cache = environment["XDG_CACHE_HOME"], !cache.isEmpty {
            return "\(cache)/swift-doctor"
        }
        guard let home = environment["HOME"], !home.isEmpty else { return nil }
        return "\(home)/.cache/swift-doctor"
        #endif
    }

    /// Reads the manifests of several packages at once. The result has one entry per
    /// directory, in the same order.
    func load(packageDirectories: [String], maxConcurrency: Int = ProcessInfo.processInfo.activeProcessorCount) -> [Result<PackageManifest, DoctorError>] {
        parallelMap(packageDirectories, maxConcurrency: maxConcurrency) { directory in
            Result { try load(packageDirectory: directory) }.mapError { error in
                (error as? DoctorError) ?? DoctorError("\(error)")
            }
        }
    }

    func load(packageDirectory: String) throws -> PackageManifest {
        let manifestPath = "\(packageDirectory)/Package.swift"
        guard FileManager.default.fileExists(atPath: manifestPath) else {
            throw DoctorError("\(packageDirectory) has no Package.swift.")
        }
        guard let swiftPath else {
            return try SyntacticManifestReader.read(packageDirectory: packageDirectory)
        }

        let cacheFile = cacheDirectory.map { "\($0)/manifests/\(cacheKey(packageDirectory: packageDirectory)).json" }
        if let cacheFile, let data = FileManager.default.contents(atPath: cacheFile),
           let manifest = try? PackageManifest(dumpPackageJSON: data) {
            return manifest
        }

        // SwiftPM creates its scratch directory even for `dump-package`, and runs git inside the
        // package directory. Pointing scratch at a temporary directory and disabling git's
        // optional locks keeps both the package working tree and `.git/index` untouched.
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        var dumpEnvironment = environment
        dumpEnvironment["GIT_OPTIONAL_LOCKS"] = "0"
        let result = try Subprocess.run(
            swiftPath,
            ["package", "--scratch-path", scratch.path, "dump-package"],
            workingDirectory: packageDirectory,
            environment: dumpEnvironment,
            timeout: 120
        )
        guard result.succeeded else {
            let detail = result.errorText.split(separator: "\n").first.map(String.init) ?? "exit code \(result.exitCode)"
            throw DoctorError("Could not evaluate \(manifestPath): \(detail)")
        }
        let manifest = try PackageManifest(dumpPackageJSON: result.standardOutput)

        if let cacheFile {
            let url = URL(fileURLWithPath: cacheFile)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? result.standardOutput.write(to: url, options: .atomic)
        }
        return manifest
    }

    /// Changes when any manifest file of the package, the package's location or the toolchain
    /// changes. The location matters because the output contains absolute paths.
    private func cacheKey(packageDirectory: String) -> String {
        var input = Data("v1\n\(toolchainKey)\n\(packageDirectory)\n".utf8)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: packageDirectory)) ?? [])
            .filter { $0 == "Package.swift" || ($0.hasPrefix("Package@swift-") && $0.hasSuffix(".swift")) }
            .sorted()
        for name in names {
            input.append(Data("\(name)\n".utf8))
            input.append(FileManager.default.contents(atPath: "\(packageDirectory)/\(name)") ?? Data())
            input.append(Data("\n".utf8))
        }
        return SHA256.hexDigest(of: input)
    }
}
