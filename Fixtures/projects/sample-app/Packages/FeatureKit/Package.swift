// swift-tools-version:5.9
import PackageDescription

let features = ["Home", "Settings"]

let package = Package(
    name: "FeatureKit",
    products: features.map { .library(name: $0, targets: [$0]) },
    dependencies: [
        .package(path: "../CoreKit"),
        .package(url: "https://github.com/example/orbit-http", from: "2.1.0"),
        .package(url: "https://github.com/example/mac-only", from: "1.0.0"),
    ],
    targets: features.map { feature in
        .target(
            name: feature,
            dependencies: [
                "FeatureSupport",
                .product(name: "OrbitHTTP", package: "orbit-http", condition: .when(platforms: [.iOS])),
                .product(name: "MacOnly", package: "mac-only", condition: .when(platforms: [.macOS])),
            ],
            path: "Features/\(feature)"
        )
    } + [
        .target(name: "FeatureSupport", dependencies: ["CoreKit"]),
    ]
)
