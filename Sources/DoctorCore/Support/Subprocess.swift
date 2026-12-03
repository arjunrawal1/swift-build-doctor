import Foundation

/// The outcome of running a command to completion.
struct SubprocessResult: Sendable {
    let exitCode: Int32
    let standardOutput: Data
    let standardError: Data
    /// `true` when the command was stopped because it ran longer than allowed.
    var timedOut = false

    var succeeded: Bool { exitCode == 0 && !timedOut }

    var errorText: String {
        if timedOut {
            return "the command did not finish in time"
        }
        return String(decoding: standardError, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum Subprocess {
    /// Finds an executable by name in `PATH`.
    static func find(_ name: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if name.contains("/") {
            return FileManager.default.isExecutableFile(atPath: name) ? name : nil
        }
        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            let candidate = "\(directory)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Runs an executable and collects its output. Standard input is empty.
    ///
    /// Output goes to temporary files, not pipes: a pipe stays open for as long as any
    /// process the command started holds it, which can be longer than the command runs, and
    /// reading two pipes needs a second thread. A command that runs longer than `timeout`
    /// seconds is stopped.
    static func run(
        _ executable: String,
        _ arguments: [String],
        workingDirectory: String? = nil,
        environment: [String: String]? = nil,
        timeout: TimeInterval = 300
    ) throws -> SubprocessResult {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-build-doctor-run-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let outputURL = scratch.appendingPathComponent("stdout")
        let errorURL = scratch.appendingPathComponent("stderr")
        _ = FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        _ = FileManager.default.createFile(atPath: errorURL.path, contents: nil)
        let output = try FileHandle(forWritingTo: outputURL)
        let error = try FileHandle(forWritingTo: errorURL)
        defer {
            try? output.close()
            try? error.close()
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        }
        if let environment {
            process.environment = environment
        }
        process.standardOutput = output
        process.standardError = error
        process.standardInput = FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                finished.wait()
            }
        }

        return SubprocessResult(
            exitCode: process.terminationStatus,
            standardOutput: (try? Data(contentsOf: outputURL)) ?? Data(),
            standardError: (try? Data(contentsOf: errorURL)) ?? Data(),
            timedOut: timedOut
        )
    }
}
