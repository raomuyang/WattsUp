// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WattsUp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WattsUpCore", targets: ["WattsUpCore"]),
        .executable(name: "wattsup-daemon", targets: ["WattsUpDaemon"]),
        .executable(name: "WattsUp", targets: ["WattsUpApp"]),
        .executable(name: "WattsUpWidget", targets: ["WattsUpWidget"]),
    ],
    targets: [
        // Shared library: models, parser, storage
        .target(
            name: "WattsUpCore",
            path: "Sources/WattsUpCore"
        ),
        // Privileged background collector
        .executableTarget(
            name: "WattsUpDaemon",
            dependencies: ["WattsUpCore"],
            path: "Sources/WattsUpDaemon"
        ),
        // Menu bar app (SwiftUI)
        .executableTarget(
            name: "WattsUpApp",
            dependencies: ["WattsUpCore"],
            path: "Sources/WattsUpApp"
        ),
        // WidgetKit extension
        .executableTarget(
            name: "WattsUpWidget",
            dependencies: ["WattsUpCore"],
            path: "Sources/WattsUpWidget"
        ),
        .testTarget(name: "WattsUpCoreTests", dependencies: ["WattsUpCore"]),
    ]
)
