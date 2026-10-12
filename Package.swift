// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WattsUp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WattsUpCore", targets: ["WattsUpCore"]),
    ],
    targets: [
        // Shared library: models, parser, storage
        .target(
            name: "WattsUpCore",
            path: "Sources/WattsUpCore"
        ),
    ]
)
