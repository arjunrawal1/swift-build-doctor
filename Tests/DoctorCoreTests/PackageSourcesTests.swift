import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct PackageTargetSourcesTests {
    private func manifest(toolsVersion: [Int] = [5, 9, 0], targets: [PackageManifest.Target]) -> PackageManifest {
        PackageManifest(name: "P", toolsVersion: toolsVersion, dependencies: [], products: [], targets: targets)
    }

    private func target(
        _ name: String,
        kind: PackageManifest.TargetKind = .regular,
        path: String? = nil,
        exclude: [String] = [],
        sources: [String]? = nil,
        resources: [PackageManifest.Resource] = []
    ) -> PackageManifest.Target {
        .init(name: name, kind: kind, path: path, exclude: exclude, sources: sources, resources: resources, dependencies: [], plugins: [])
    }

    private func names(_ files: [SourceFile], in directory: TemporaryDirectory) -> [String] {
        files.map { String($0.path.dropFirst(directory.url.path.count + 1)) }
    }

    @Test func conventionalLayout() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "Sources/A/One.swift")
        try directory.write("", to: "Sources/A/Nested/Two.swift")
        try directory.write("", to: "Sources/A/impl.c")
        try directory.write("", to: "Sources/A/include/a.h")
        try directory.write("", to: "Sources/A/README.md")
        try directory.write("", to: "Sources/A/.hidden.swift")
        try directory.write("", to: "Sources/B/Three.swift")
        let a = target("A"), b = target("B")
        let manifest = manifest(targets: [a, b])

        let files = PackageTargetSources.files(of: a, in: manifest, packageDirectory: directory.url.path)
        #expect(names(files, in: directory) == ["Sources/A/Nested/Two.swift", "Sources/A/One.swift", "Sources/A/impl.c"])
        #expect(files.map(\.language) == [.swift, .swift, .cFamily])
        #expect(names(PackageTargetSources.files(of: b, in: manifest, packageDirectory: directory.url.path), in: directory) == ["Sources/B/Three.swift"])
    }

    @Test func singleTargetMayUseTheWholeSourcesDirectory() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "Sources/One.swift")
        try directory.write("", to: "Sources/Deep/Two.swift")
        try directory.write("", to: "Tests/OnlyTests/T.swift")
        let only = target("Only"), tests = target("OnlyTests", kind: .test)

        let modern = manifest(targets: [only, tests])
        #expect(names(PackageTargetSources.files(of: only, in: modern, packageDirectory: directory.url.path), in: directory)
            == ["Sources/Deep/Two.swift", "Sources/One.swift"])

        // Before tools version 5.9 the target needs its own directory.
        let older = manifest(toolsVersion: [5, 8, 0], targets: [only, tests])
        #expect(PackageTargetSources.files(of: only, in: older, packageDirectory: directory.url.path).isEmpty)

        // With a second regular target the rule does not apply either.
        let two = manifest(targets: [only, target("Other"), tests])
        #expect(PackageTargetSources.files(of: only, in: two, packageDirectory: directory.url.path).isEmpty)
    }

    @Test func alternativeSourceDirectoryNames() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "src/A/One.swift")
        let a = target("A")
        #expect(names(PackageTargetSources.files(of: a, in: manifest(targets: [a, target("B")]), packageDirectory: directory.url.path), in: directory)
            == ["src/A/One.swift"])
    }

    @Test func pathExcludeSourcesAndResources() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "Lib/Core/A.swift")
        try directory.write("", to: "Lib/Core/Skip/B.swift")
        try directory.write("", to: "Lib/Listed.swift")
        try directory.write("", to: "Lib/Unlisted.swift")
        try directory.write("", to: "Lib/Extra/C.swift")
        try directory.write("", to: "Lib/Core/Templates/T.swift")
        let restricted = target("T", path: "Lib", exclude: ["Core/Skip"], sources: ["Core", "Listed.swift"], resources: [.init(path: "Core/Templates", isCopy: false)])
        #expect(names(PackageTargetSources.files(of: restricted, in: manifest(targets: [restricted]), packageDirectory: directory.url.path), in: directory)
            == ["Lib/Core/A.swift", "Lib/Listed.swift"])

        let open = target("T", path: "Lib", exclude: ["Unlisted.swift"])
        #expect(names(PackageTargetSources.files(of: open, in: manifest(targets: [open]), packageDirectory: directory.url.path), in: directory)
            == ["Lib/Core/A.swift", "Lib/Core/Skip/B.swift", "Lib/Core/Templates/T.swift", "Lib/Extra/C.swift", "Lib/Listed.swift"])
    }

    @Test func targetInThePackageRootSkipsTheManifest() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "Package.swift")
        try directory.write("", to: "Package@swift-5.9.swift")
        try directory.write("", to: "Main.swift")
        try directory.write("", to: "Sub/Package.swift")
        let root = target("Root", path: ".")
        #expect(names(PackageTargetSources.files(of: root, in: manifest(targets: [root]), packageDirectory: directory.url.path), in: directory)
            == ["Main.swift", "Sub/Package.swift"])
    }

    @Test func resourceDirectoriesAreNotSearched() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "Sources/A/A.swift")
        try directory.write("", to: "Sources/A/Media.xcassets/Generated.swift")
        try directory.write("", to: "Sources/A/Docs.docc/Snippet.swift")
        try directory.write("", to: "Sources/A/Demo.xcodeproj/x.swift")
        try directory.write("", to: "Sources/A/Copied/Raw.swift")
        try directory.write("", to: "Sources/A/Folder.bundle/Kept.swift")
        let a = target("A", resources: [.init(path: "Copied", isCopy: true)])
        #expect(names(PackageTargetSources.files(of: a, in: manifest(targets: [a, target("B")]), packageDirectory: directory.url.path), in: directory)
            == ["Sources/A/A.swift", "Sources/A/Folder.bundle/Kept.swift"])

        // Tools versions 5.3 to 5.5 treated every directory with an extension as a resource.
        let old = manifest(toolsVersion: [5, 5, 0], targets: [target("A"), target("B")])
        #expect(names(PackageTargetSources.files(of: target("A"), in: old, packageDirectory: directory.url.path), in: directory)
            == ["Sources/A/A.swift", "Sources/A/Copied/Raw.swift"])
    }

    @Test func binaryAndSystemTargetsCompileNothing() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "Sources/Bin/A.swift")
        try directory.write("", to: "Sources/Sys/shim.c")
        let bin = target("Bin", kind: .binary), sys = target("Sys", kind: .system)
        let manifest = manifest(targets: [bin, sys])
        #expect(PackageTargetSources.files(of: bin, in: manifest, packageDirectory: directory.url.path).isEmpty)
        #expect(PackageTargetSources.files(of: sys, in: manifest, packageDirectory: directory.url.path).isEmpty)
    }

    @Test func symbolicLinksAreFollowedOnce() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "Shared/S.swift")
        try directory.write("", to: "Sources/A/A.swift")
        let manager = FileManager.default
        try manager.createSymbolicLink(atPath: directory.url.path + "/Sources/A/Linked", withDestinationPath: "../../Shared")
        try manager.createSymbolicLink(atPath: directory.url.path + "/Sources/A/Loop", withDestinationPath: ".")
        try manager.createSymbolicLink(atPath: directory.url.path + "/Sources/A/Broken.swift", withDestinationPath: "nowhere.swift")
        let a = target("A")
        #expect(names(PackageTargetSources.files(of: a, in: manifest(targets: [a, target("B")]), packageDirectory: directory.url.path), in: directory)
            == ["Sources/A/A.swift", "Sources/A/Linked/S.swift"])
    }

    @Test func missingDirectory() throws {
        let directory = try TemporaryDirectory()
        let a = target("A"), custom = target("C", path: "Nowhere")
        let manifest = manifest(targets: [a, custom, target("B")])
        #expect(PackageTargetSources.directory(of: a, in: manifest, packageDirectory: directory.url.path) == nil)
        #expect(PackageTargetSources.files(of: custom, in: manifest, packageDirectory: directory.url.path).isEmpty)
    }
}

@Suite struct PackageResolvedTests {
    @Test func currentFormat() throws {
        let directory = try TemporaryDirectory()
        let file = try directory.write("""
        {
          "pins" : [
            {"identity" : "zeta", "kind" : "remoteSourceControl", "location" : "https://github.com/example/zeta.git",
             "state" : {"revision" : "aaa", "version" : "1.2.3"}},
            {"identity" : "alpha", "kind" : "remoteSourceControl", "location" : "https://github.com/example/alpha",
             "state" : {"branch" : "main", "revision" : "bbb"}}
          ],
          "version" : 3
        }
        """, to: "Package.resolved")
        #expect(try PackageResolved.read(path: file.path) == [
            PackagePin(identity: "alpha", location: "https://github.com/example/alpha", version: nil, revision: "bbb", branch: "main"),
            PackagePin(identity: "zeta", location: "https://github.com/example/zeta.git", version: "1.2.3", revision: "aaa", branch: nil),
        ])
    }

    @Test func firstFormat() throws {
        let directory = try TemporaryDirectory()
        let file = try directory.write("""
        {
          "object": {
            "pins": [
              {"package": "Zeta", "repositoryURL": "https://github.com/example/Zeta-Kit.git",
               "state": {"branch": null, "revision": "ccc", "version": "0.9.0"}}
            ]
          },
          "version": 1
        }
        """, to: "Package.resolved")
        #expect(try PackageResolved.read(path: file.path) == [
            PackagePin(identity: "zeta-kit", location: "https://github.com/example/Zeta-Kit.git", version: "0.9.0", revision: "ccc", branch: nil),
        ])
    }

    @Test func invalidFile() throws {
        let directory = try TemporaryDirectory()
        let file = try directory.write("not json", to: "Package.resolved")
        #expect(throws: DoctorError.self) { try PackageResolved.read(path: file.path) }
        #expect(throws: DoctorError.self) { try PackageResolved.read(path: directory.url.path + "/missing") }
    }

    @Test func locatedNextToTheProject() throws {
        let directory = try TemporaryDirectory()
        let root = directory.url.path
        let nested = "App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        let spec = ProjectSource(kind: .xcodegen, path: "\(root)/project.yml", name: "App", files: [])
        #expect(PackageResolved.locate(project: spec, root: root) == nil)

        try directory.write("{}", to: "Package.resolved")
        #expect(PackageResolved.locate(project: spec, root: root) == "\(root)/Package.resolved")

        // The file inside the project that the spec generates is preferred, even when the
        // project itself is not committed.
        try directory.write("{}", to: nested)
        #expect(PackageResolved.locate(project: spec, root: root) == "\(root)/\(nested)")
        let project = ProjectSource(kind: .xcodeproj, path: "\(root)/App.xcodeproj", name: "App", files: [])
        #expect(PackageResolved.locate(project: project, root: root) == "\(root)/\(nested)")
    }
}

@Suite struct ProjectLocatorTests {
    @Test func prefersTheDefaultSpecName() throws {
        let directory = try TemporaryDirectory()
        let root = directory.url.path
        try directory.write("name: A\ntargets: {}\n", to: "project.yml")
        try directory.write("name: B\ntargets: {}\n", to: "other.yml")
        try directory.write("", to: "App.xcodeproj/project.pbxproj")
        #expect(try ProjectLocator.locate(root: root, explicit: nil) == .init(kind: .xcodegen, path: "\(root)/project.yml"))
    }

    @Test func findsASpecWithAnotherName() throws {
        let directory = try TemporaryDirectory()
        let root = directory.url.path
        try directory.write("name: App\ninclude: [base.yml]\n", to: "app-spec.yml")
        try directory.write("options: {}\n", to: "base.yml")
        try directory.write("jobs: {}\nname: CI\n", to: "ci.yml")
        #expect(try ProjectLocator.locate(root: root, explicit: nil) == .init(kind: .xcodegen, path: "\(root)/app-spec.yml"))
    }

    @Test func severalSpecsNeedAChoice() throws {
        let directory = try TemporaryDirectory()
        try directory.write("name: A\ntargets: {}\n", to: "one.yml")
        try directory.write("name: B\ntargets: {}\n", to: "two.yml")
        #expect(throws: DoctorError("Several XcodeGen specs were found: one.yml, two.yml. Choose one with --project.")) {
            try ProjectLocator.locate(root: directory.url.path, explicit: nil)
        }
    }

    @Test func fallsBackToAnXcodeProject() throws {
        let directory = try TemporaryDirectory()
        let root = directory.url.path
        try directory.write("", to: "App.xcodeproj/project.pbxproj")
        // A project directory without a project file, as left behind when the project is
        // generated, does not count.
        try directory.write("{}", to: "Generated.xcodeproj/project.xcworkspace/contents.xcworkspacedata")
        #expect(try ProjectLocator.locate(root: root, explicit: nil) == .init(kind: .xcodeproj, path: "\(root)/App.xcodeproj"))
    }

    @Test func explicitChoice() throws {
        let directory = try TemporaryDirectory()
        let root = directory.url.path
        try directory.write("name: A\n", to: "specs/custom.yaml")
        try directory.write("", to: "Empty.xcodeproj/readme")
        #expect(try ProjectLocator.locate(root: root, explicit: "\(root)/specs/custom.yaml") == .init(kind: .xcodegen, path: "\(root)/specs/custom.yaml"))
        #expect(throws: DoctorError.self) { try ProjectLocator.locate(root: root, explicit: "\(root)/missing.yml") }
        #expect(throws: DoctorError.self) { try ProjectLocator.locate(root: root, explicit: "\(root)/Empty.xcodeproj") }
        #expect(throws: DoctorError.self) { try ProjectLocator.locate(root: root, explicit: "\(root)/notes.txt") }
    }

    @Test func nothingFound() throws {
        let directory = try TemporaryDirectory()
        #expect(throws: DoctorError.self) { try ProjectLocator.locate(root: directory.url.path, explicit: nil) }
        #expect(throws: DoctorError.self) { try ProjectLocator.locate(root: directory.url.path + "/missing", explicit: nil) }
    }
}
