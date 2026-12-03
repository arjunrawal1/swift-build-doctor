import Foundation

/// Locates files under the repository's `Fixtures` directory.
public enum Fixtures {
    /// The `Fixtures` directory at the root of the repository.
    public static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // TestSupport
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // repository root
        .appendingPathComponent("Fixtures", isDirectory: true)

    /// A synthetic repository under `Fixtures/projects`.
    public static func project(_ name: String) -> URL {
        root.appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }
}

/// Creates a directory that is removed when the value is released.
public final class TemporaryDirectory {
    public let url: URL

    public init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-build-doctor-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    /// Writes a file below the directory, creating parent directories as needed.
    @discardableResult
    public func write(_ contents: String, to relativePath: String) throws -> URL {
        let file = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file, atomically: true, encoding: .utf8)
        return file
    }
}
