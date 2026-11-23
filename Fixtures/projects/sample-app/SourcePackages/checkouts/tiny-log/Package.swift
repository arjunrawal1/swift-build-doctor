// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "TinyLog",
    products: [
        .library(name: "TinyLog", targets: ["TinyLog"]),
    ],
    targets: [
        .target(
            name: "TinyLog",
            path: "Log",
            exclude: ["Examples"],
            sources: ["Core", "Log.swift"]
        ),
    ]
)
