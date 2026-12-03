import Foundation
import Testing
import TestSupport
@testable import DoctorCore

@Suite struct PackageManifestTests {
    /// What `swift package dump-package` prints, reduced to the fields that are read.
    static let json = """
    {
      "name": "Pk",
      "toolsVersion": {"_version": "5.9.0"},
      "traits": [
        {"name": "Extra", "enabledTraits": []},
        {"name": "Base", "enabledTraits": ["Implied"]},
        {"name": "default", "enabledTraits": ["Base"]}
      ],
      "dependencies": [
        {"sourceControl": [{"identity": "dep", "location": {"remote": [{"urlString": "https://github.com/example/dep.git"}]},
                            "traits": [{"name": "default"}, {"name": "Fast"}, {"name": "Slow", "condition": {"traits": ["Extra"]}}]}]},
        {"sourceControl": [{"identity": "other-name", "location": {"remote": [{"urlString": "https://github.com/example/other-name"}]},
                            "nameForTargetDependencyResolutionOnly": "Renamed"}]},
        {"sourceControl": [{"identity": "cloned", "location": {"local": ["/somewhere/cloned"]}}]},
        {"fileSystem": [{"identity": "local", "path": "/tmp/local"}]},
        {"registry": [{"identity": "scope.name"}]}
      ],
      "products": [
        {"name": "Pk", "targets": ["Pk", "Helper"], "type": {"library": ["automatic"]}},
        {"name": "Gen", "targets": ["Gen"], "type": {"plugin": null}}
      ],
      "targets": [
        {"name": "Pk", "type": "regular", "path": "Custom", "exclude": ["Skip"], "sources": ["A", "b.swift"],
         "resources": [{"path": "Res", "rule": {"process": {}}}, {"path": "Raw", "rule": {"copy": {}}}],
         "dependencies": [
           {"byName": ["Helper", null]},
           {"product": ["Dep", "dep", null, {"platformNames": ["ios", "macos"]}]},
           {"target": ["CLib", {"platformNames": ["linux"]}]},
           {"byName": ["Local", {"platformNames": ["visionos"]}]},
           {"product": ["Opt", "dep", null, {"platformNames": [], "traits": ["Extra"]}]}
         ],
         "pluginUsages": [{"plugin": ["Gen", null]}, {"plugin": ["Ext", "dep"]}]},
        {"name": "Helper", "type": "regular", "dependencies": []},
        {"name": "Bin", "type": "binary", "dependencies": []},
        {"name": "CSys", "type": "system", "dependencies": []},
        {"name": "Gen", "type": "plugin", "dependencies": [{"byName": ["Tool", null]}]},
        {"name": "Tool", "type": "executable", "dependencies": []},
        {"name": "Mac", "type": "macro", "dependencies": []},
        {"name": "PkTests", "type": "test", "dependencies": [{"byName": ["Pk", null]}]},
        {"name": "Future", "type": "something-new", "dependencies": []}
      ]
    }
    """

    let manifest = try! PackageManifest(dumpPackageJSON: Data(json.utf8))

    @Test func packageFields() {
        #expect(manifest.name == "Pk")
        #expect(manifest.toolsVersion == [5, 9, 0])
        #expect(manifest.toolsVersion(isAtLeast: 5, 9))
        #expect(!manifest.toolsVersion(isAtLeast: 6, 0))
        #expect(!manifest.isApproximate)
        #expect(manifest.products == [.init(name: "Pk", targets: ["Pk", "Helper"]), .init(name: "Gen", targets: ["Gen"])])
    }

    @Test func dependencies() {
        #expect(manifest.dependencies.map(\.identity) == ["dep", "other-name", "cloned", "local", "scope.name"])
        #expect(manifest.dependencies[0].location == .remote(url: "https://github.com/example/dep.git"))
        #expect(manifest.dependencies[0].requestedTraits == ["Fast"])
        #expect(manifest.dependencies[1].explicitName == "Renamed")
        #expect(manifest.dependencies[2].location == .fileSystem(path: "/somewhere/cloned"))
        #expect(manifest.dependencies[3].location == .fileSystem(path: "/tmp/local"))
        #expect(manifest.dependencies[4].location == .remote(url: nil))
    }

    @Test func targets() throws {
        // A target kind this version does not know is skipped, not an error.
        #expect(manifest.targets.map(\.name) == ["Pk", "Helper", "Bin", "CSys", "Gen", "Tool", "Mac", "PkTests"])
        #expect(manifest.targets.map(\.kind) == [.regular, .regular, .binary, .system, .plugin, .executable, .macro, .test])

        let target = try #require(manifest.targets.first)
        #expect(target.path == "Custom")
        #expect(target.exclude == ["Skip"])
        #expect(target.sources == ["A", "b.swift"])
        #expect(target.resources == [.init(path: "Res", isCopy: false), .init(path: "Raw", isCopy: true)])
        #expect(target.dependencies == [
            .init(name: "Helper", kind: .byName, platforms: nil),
            .init(name: "Dep", kind: .product(package: "dep"), platforms: ["ios", "macos"]),
            .init(name: "CLib", kind: .target, platforms: ["linux"]),
            .init(name: "Local", kind: .byName, platforms: ["visionos"]),
            .init(name: "Opt", kind: .product(package: "dep"), platforms: nil, traits: ["Extra"]),
        ])
        #expect(target.plugins == [
            .init(name: "Gen", kind: .byName, platforms: nil),
            .init(name: "Ext", kind: .product(package: "dep"), platforms: nil),
        ])
        #expect(manifest.targets[1].sources == nil)
    }

    @Test func traits() {
        #expect(manifest.enabledTraits(requested: []) == ["Base", "Implied"])
        #expect(manifest.enabledTraits(requested: ["Extra"]) == ["Base", "Implied", "Extra"])
    }

    @Test func rejectsOtherJSON() {
        #expect(throws: DoctorError.self) {
            try PackageManifest(dumpPackageJSON: Data("{\"unrelated\": true}".utf8))
        }
    }
}

@Suite struct SyntacticManifestReaderTests {
    @Test func literalManifest() {
        let source = """
        // swift-tools-version:5.9
        import PackageDescription

        let package = Package(
            name: "Example", // the package
            platforms: [.iOS(.v16)],
            products: [
                .library(name: "Example", targets: ["Example", "ExampleC"]),
                /* .library(name: "Hidden", targets: ["Hidden"]), */
            ],
            dependencies: [
                .package(url: "https://github.com/example/Dep-Kit.git", from: "1.0.0"),
                .package(path: "../Local"),
                .package(name: "Renamed", url: "https://github.com/example/other", .upToNextMajor(from: "2.0.0")),
            ],
            targets: [
                .target(
                    name: "Example",
                    dependencies: [
                        "ExampleC",
                        .product(name: "DepKit", package: "Dep-Kit", condition: .when(platforms: [.iOS, .macCatalyst])),
                        .target(name: "Other"),
                        .byName(name: "Local"),
                    ],
                    path: "Custom/Path",
                    exclude: ["Docs", "README.md"],
                    sources: ["Core"],
                    resources: [.process("Assets"), .copy("Raw")],
                    plugins: [.plugin(name: "Gen", package: "Dep-Kit")]
                ),
                .target(name: "ExampleC"),
                .executableTarget(name: "Tool", dependencies: ["Example"]),
                .binaryTarget(name: "Blob", url: "https://example.com/blob.zip", checksum: "abc"),
                .testTarget(name: "ExampleTests", dependencies: ["Example"]),
            ]
        )
        """
        let manifest = SyntacticManifestReader.parse(source: source, packageDirectory: "/repo/Packages/Example")

        #expect(manifest.isApproximate)
        #expect(manifest.name == "Example")
        #expect(manifest.toolsVersion == [5, 9])
        #expect(manifest.products == [.init(name: "Example", targets: ["Example", "ExampleC"])])
        #expect(manifest.dependencies == [
            .init(identity: "dep-kit", location: .remote(url: "https://github.com/example/Dep-Kit.git"), explicitName: nil),
            .init(identity: "local", location: .fileSystem(path: "/repo/Packages/Local"), explicitName: nil),
            .init(identity: "other", location: .remote(url: "https://github.com/example/other"), explicitName: "Renamed"),
        ])
        #expect(manifest.targets.map(\.name) == ["Example", "ExampleC", "Tool", "Blob", "ExampleTests"])
        #expect(manifest.targets.map(\.kind) == [.regular, .regular, .executable, .binary, .test])

        let target = manifest.targets[0]
        #expect(target.path == "Custom/Path")
        #expect(target.exclude == ["Docs", "README.md"])
        #expect(target.sources == ["Core"])
        #expect(target.resources == [.init(path: "Assets", isCopy: false), .init(path: "Raw", isCopy: true)])
        #expect(target.dependencies == [
            .init(name: "ExampleC", kind: .byName, platforms: nil),
            .init(name: "DepKit", kind: .product(package: "Dep-Kit"), platforms: ["ios", "maccatalyst"]),
            .init(name: "Other", kind: .target, platforms: nil),
            .init(name: "Local", kind: .byName, platforms: nil),
        ])
        #expect(target.plugins == [.init(name: "Gen", kind: .product(package: "Dep-Kit"), platforms: nil)])
    }

    @Test func computedTargetsAreNotSeen() throws {
        let directory = Fixtures.project("sample-app").appendingPathComponent("Packages/FeatureKit").path
        let manifest = try SyntacticManifestReader.read(packageDirectory: directory)
        #expect(manifest.name == "FeatureKit")
        #expect(manifest.targets.isEmpty)
        #expect(manifest.dependencies.map(\.identity) == ["corekit", "orbit-http", "mac-only"])
    }

    @Test func agreesWithTheToolchainOnALiteralManifest() throws {
        let directory = Fixtures.project("sample-app").appendingPathComponent("Packages/CoreKit").path
        var approximate = try SyntacticManifestReader.read(packageDirectory: directory)
        let evaluated = try TestEnvironment.manifests.load(packageDirectory: directory)
        #expect(approximate.isApproximate && !evaluated.isApproximate)
        approximate.isApproximate = false
        approximate.traits = evaluated.traits
        #expect(approximate.name == evaluated.name)
        #expect(approximate.products == evaluated.products)
        #expect(approximate.targets == evaluated.targets)
        #expect(approximate.dependencies.map(\.identity) == evaluated.dependencies.map(\.identity))
    }

    @Test func commentsAndStrings() {
        let stripped = SwiftSource.strippingComments("""
        let a = "http://not.a/comment" // gone
        /* gone /* nested */ too */ let b = 1
        """)
        #expect(stripped.contains("\"http://not.a/comment\""))
        #expect(!stripped.contains("gone"))
        #expect(stripped.contains("let b = 1"))
    }
}
