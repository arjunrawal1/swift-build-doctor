// swift-tools-version:5.9
import PackageDescription

// The library targets of XcodeGen, vendored by Scripts/vendor.sh.
// Dependency versions follow XcodeGen's own Package.resolved, so that specs
// load here as they do in the released `xcodegen` binary. Yams is the
// exception: XcodeGen pins 5.0.1, which does not build against musl.
let package = Package(
    name: "XcodeGen",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "XcodeGenKit", targets: ["XcodeGenKit"]),
        .library(name: "ProjectSpec", targets: ["ProjectSpec"]),
        .library(name: "XcodeGenCore", targets: ["XcodeGenCore"]),
    ],
    dependencies: [
        .package(path: "../PathKit"),
        .package(url: "https://github.com/jpsim/Yams.git", exact: "6.3.0"),
        .package(url: "https://github.com/yonaskolb/JSONUtilities.git", exact: "4.3.0"),
        .package(path: "../XcodeProj"),
        .package(url: "https://github.com/mxcl/Version", exact: "2.0.0"),
    ],
    targets: [
        .target(name: "XcodeGenKit", dependencies: [
            "ProjectSpec",
            .product(name: "JSONUtilities", package: "JSONUtilities"),
            .product(name: "XcodeProj", package: "XcodeProj"),
            .product(name: "PathKit", package: "PathKit"),
            "XcodeGenCore",
        ]),
        .target(name: "ProjectSpec", dependencies: [
            .product(name: "JSONUtilities", package: "JSONUtilities"),
            .product(name: "XcodeProj", package: "XcodeProj"),
            .product(name: "Yams", package: "Yams"),
            "XcodeGenCore",
            .product(name: "Version", package: "Version"),
        ]),
        .target(name: "XcodeGenCore", dependencies: [
            .product(name: "PathKit", package: "PathKit"),
            .product(name: "Yams", package: "Yams"),
        ]),
    ]
)
