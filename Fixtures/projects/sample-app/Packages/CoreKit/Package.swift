// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CoreKit",
    products: [
        .library(name: "CoreKit", targets: ["CoreKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/example/tiny-log.git", exact: "1.0.4"),
    ],
    targets: [
        .target(
            name: "CoreKit",
            dependencies: [
                "CoreKitC",
                .product(name: "TinyLog", package: "tiny-log"),
            ],
            exclude: ["Legacy"],
            resources: [.process("Resources")]
        ),
        .target(name: "CoreKitC"),
        .testTarget(name: "CoreKitTests", dependencies: ["CoreKit"]),
    ]
)
