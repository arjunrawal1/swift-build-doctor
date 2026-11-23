// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MetricTestSupport",
    products: [
        .library(name: "MetricTestSupport", targets: ["MetricTestSupport"]),
    ],
    targets: [
        .target(name: "MetricTestSupport"),
    ]
)
