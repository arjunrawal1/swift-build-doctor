// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MetricSupport",
    products: [
        .library(name: "MetricSupport", targets: ["MetricSupport"]),
    ],
    targets: [
        .target(name: "MetricSupport"),
    ]
)
