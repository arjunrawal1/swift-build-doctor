import Foundation
import PathKit
import ProjectSpec
import Testing
import TestSupport
import XcodeGenKit
import XcodeProj

/// Rewrites the fixtures that are generated from other fixtures. Runs only on request:
///
///     SWIFT_DOCTOR_REGENERATE_FIXTURES=1 swift test --filter FixtureGeneration
@Suite struct FixtureGeneration {
    static let isRequested = ProcessInfo.processInfo.environment["SWIFT_DOCTOR_REGENERATE_FIXTURES"] == "1"

    /// `sample-app/Sample.xcodeproj` is the project XcodeGen writes for `sample-app/project.yml`,
    /// so that the `.xcodeproj` loader can be checked against the spec loader.
    @Test(.enabled(if: isRequested)) func sampleAppProject() throws {
        let directory = Path(Fixtures.project("sample-app").path)
        let project = try Project(path: directory + "project.yml")
        let xcodeproj = try ProjectGenerator(project: project).generateXcodeProject(userName: "fixture")
        let output = directory + "Sample.xcodeproj"
        try xcodeproj.writePBXProj(path: output, override: true, outputSettings: PBXOutputSettings())
        try xcodeproj.writeSchemes(path: output, override: true)
    }
}
