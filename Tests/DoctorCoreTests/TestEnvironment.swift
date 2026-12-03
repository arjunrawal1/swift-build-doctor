import Foundation
import TestSupport
@testable import DoctorCore

/// What the tests share: a cache directory that lasts for one test run, so that each fixture
/// manifest is evaluated once, and never the user's own cache.
enum TestEnvironment {
    static let cacheDirectory: String = {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-build-doctor-test-cache-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.path
    }()

    static let swiftPath = Subprocess.find("swift")

    static let manifests = ManifestLoader(swiftPath: swiftPath, cacheDirectory: cacheDirectory)

    /// Loader options for a fixture, with the shared cache.
    static func options(fixture name: String, project: String? = nil) -> ModelLoader.Options {
        let root = Fixtures.project(name).path
        var options = ModelLoader.Options(root: root)
        options.cacheDirectory = cacheDirectory
        options.project = project.map { "\(root)/\($0)" }
        return options
    }

    static func options(root: String) -> ModelLoader.Options {
        var options = ModelLoader.Options(root: root)
        options.cacheDirectory = cacheDirectory
        return options
    }
}
