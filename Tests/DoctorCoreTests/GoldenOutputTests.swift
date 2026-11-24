import Foundation
import Testing
import TestSupport
@testable import DoctorCore

/// Compares the tool's output for the fixtures with the files in `Fixtures/expected`.
///
/// `Scripts/smoke-test.sh` makes the same comparison through the command line, which is how
/// the statically linked Linux executable is checked. To rewrite the expected files after an
/// intended change:
///
///     SWIFT_DOCTOR_REGENERATE_FIXTURES=1 swift test --filter GoldenOutputTests
@Suite struct GoldenOutputTests {
    enum Output: String, CaseIterable {
        case report = "report.txt"
        case reportJSON = "report.json"
        case modules = "modules.txt"
        case packages = "packages.txt"
        case files = "files.txt"
        case modelJSON = "model.json"
    }

    struct Case: CustomTestStringConvertible {
        let fixture: String
        var project: String?
        let scheme: String
        let outputs: [Output]

        /// `Fixtures/expected/<fixture>/<scheme>[.<project>]`
        var prefix: String {
            "\(fixture)/\(scheme)" + (project.map { ".\($0)" } ?? "")
        }

        var testDescription: String { prefix }
    }

    static let cases = [
        Case(fixture: "sample-app", scheme: "Sample", outputs: Output.allCases),
        Case(fixture: "sample-app", scheme: "Everything", outputs: [.report, .files]),
        Case(fixture: "sample-app", project: "Sample.xcodeproj", scheme: "Sample", outputs: [.report, .files]),
        Case(fixture: "synchronized-folders", scheme: "Notes", outputs: [.report, .modules, .files]),
        Case(fixture: "spec-brace-globs", scheme: "Tool", outputs: [.report, .files]),
        Case(fixture: "spec-repeated-keys", scheme: "App", outputs: [.report]),
        Case(fixture: "nested-checkout-package", scheme: "App", outputs: [.report, .modules, .packages]),
    ]

    static let isRegenerating = ProcessInfo.processInfo.environment["SWIFT_DOCTOR_REGENERATE_FIXTURES"] == "1"

    @Test(arguments: cases) func output(_ testCase: Case) throws {
        try #require(TestEnvironment.swiftPath != nil, "These tests need a Swift toolchain to evaluate manifests.")
        let model = try ModelLoader.load(TestEnvironment.options(fixture: testCase.fixture, project: testCase.project))
        let summary = ScopeSummary(model: model, scope: try model.scope(scheme: testCase.scheme))
        let version = SwiftDoctor.version

        for output in testCase.outputs {
            let actual: String
            switch output {
            case .report: actual = ScopeReport.terminal(model: model, summary: summary)
            case .reportJSON: actual = ScopeReport.json(model: model, summary: summary, toolVersion: version).serialized()
            case .modules: actual = ModelListing.text(.modules, model: model, summary: summary)
            case .packages: actual = ModelListing.text(.packages, model: model, summary: summary)
            case .files: actual = ModelListing.text(.files, model: model, summary: summary)
            case .modelJSON: actual = ModelListing.json(model: model, summary: summary, toolVersion: version).serialized()
            }

            let file = Fixtures.root.appendingPathComponent("expected/\(testCase.prefix).\(output.rawValue)")
            if Self.isRegenerating {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try actual.write(to: file, atomically: true, encoding: .utf8)
            } else {
                let expected = try String(contentsOf: file, encoding: .utf8)
                #expect(actual == expected, "\(testCase.prefix).\(output.rawValue) differs from Fixtures/expected")
            }
        }
    }

    @Test func specAndProjectListTheSameFiles() throws {
        let expected = Fixtures.root.appendingPathComponent("expected/sample-app")
        let fromSpec = try String(contentsOf: expected.appendingPathComponent("Sample.files.txt"), encoding: .utf8)
        let fromProject = try String(contentsOf: expected.appendingPathComponent("Sample.Sample.xcodeproj.files.txt"), encoding: .utf8)
        #expect(fromSpec == fromProject)
    }
}
