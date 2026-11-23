// swift-tools-version:6.0
import PackageDescription

// The library target of XcodeProj, vendored by Scripts/vendor.sh.
// Dependency versions follow XcodeGen's Package.resolved.
let package = Package(
    name: "XcodeProj",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "XcodeProj", targets: ["XcodeProj"]),
    ],
    dependencies: [
        .package(path: "../PathKit"),
        .package(url: "https://github.com/tadija/AEXML.git", exact: "4.7.4"),
        .package(url: "https://github.com/apple/xcode-project-format.git", exact: "0.1.0"),
    ],
    targets: [
        .target(
            name: "XcodeProj",
            dependencies: [
                .product(name: "PathKit", package: "PathKit"),
                .product(name: "AEXML", package: "AEXML"),
                .product(name: "XcodeProjectFormat", package: "xcode-project-format"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
    ]
)
