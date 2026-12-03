// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacOnly",
    products: [
        .library(name: "MacOnly", targets: ["MacOnly"]),
    ],
    targets: [
        .target(name: "MacOnly"),
    ]
)
