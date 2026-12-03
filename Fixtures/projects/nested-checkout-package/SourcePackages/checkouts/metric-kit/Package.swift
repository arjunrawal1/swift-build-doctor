// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MetricKit",
    products: [
        .library(name: "MetricKit", targets: ["MetricKit"]),
    ],
    dependencies: [
        .package(path: "MetricSupport"),
        .package(path: "MetricTestSupport"),
    ],
    targets: [
        .target(
            name: "MetricKit",
            dependencies: [
                .product(name: "MetricSupport", package: "MetricSupport"),
            ]
        ),
        .testTarget(
            name: "MetricKitTests",
            dependencies: [
                "MetricKit",
                .product(name: "MetricTestSupport", package: "MetricTestSupport"),
            ]
        ),
    ]
)
