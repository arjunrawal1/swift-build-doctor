// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "swift-doctor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "swift-doctor", targets: ["swift-doctor"]),
        .library(name: "DoctorCore", targets: ["DoctorCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0"),
        // Vendored copies; see Vendor/README.md.
        .package(path: "Vendor/XcodeGen"),
        .package(path: "Vendor/XcodeProj"),
        .package(path: "Vendor/PathKit"),
    ],
    targets: [
        .executableTarget(
            name: "swift-doctor",
            dependencies: [
                "DoctorCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/CLI"
        ),
        .target(
            name: "DoctorCore",
            dependencies: [
                .product(name: "XcodeProj", package: "XcodeProj"),
                .product(name: "ProjectSpec", package: "XcodeGen"),
                .product(name: "XcodeGenKit", package: "XcodeGen"),
                .product(name: "PathKit", package: "PathKit"),
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        ),
        .target(
            name: "TestSupport",
            path: "Tests/TestSupport"
        ),
        .testTarget(
            name: "DoctorCoreTests",
            dependencies: [
                "DoctorCore",
                "TestSupport",
                .product(name: "ProjectSpec", package: "XcodeGen"),
                .product(name: "XcodeGenKit", package: "XcodeGen"),
                .product(name: "XcodeProj", package: "XcodeProj"),
                .product(name: "PathKit", package: "PathKit"),
            ]
        ),
        // Tests for the behaviour that Vendor/patches adds to the vendored packages.
        .testTarget(
            name: "VendorTests",
            dependencies: [
                "TestSupport",
                .product(name: "ProjectSpec", package: "XcodeGen"),
                .product(name: "XcodeGenKit", package: "XcodeGen"),
                .product(name: "XcodeGenCore", package: "XcodeGen"),
                .product(name: "PathKit", package: "PathKit"),
            ]
        ),
    ]
)
