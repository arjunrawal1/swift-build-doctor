// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OrbitHTTP",
    products: [
        .library(name: "OrbitHTTP", targets: ["OrbitHTTP"]),
    ],
    dependencies: [
        .package(url: "https://github.com/example/tiny-log.git", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "OrbitHTTP",
            dependencies: [
                "OrbitCore",
                "OrbitCrypto",
                .product(name: "TinyLog", package: "tiny-log"),
            ]
        ),
        .target(name: "OrbitCore"),
        .binaryTarget(name: "OrbitCrypto", path: "Binaries/OrbitCrypto.xcframework"),
        .testTarget(name: "OrbitHTTPTests", dependencies: ["OrbitHTTP"]),
    ]
)
