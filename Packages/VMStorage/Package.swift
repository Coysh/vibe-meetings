// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VMStorage",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "VMStorage", targets: ["VMStorage"])
    ],
    dependencies: [
        .package(path: "../VMCore")
    ],
    targets: [
        .target(name: "VMStorage", dependencies: ["VMCore"]),
        // Developer tool (not linked into the app): replays filing over a library to measure how well it works.
        .executableTarget(name: "vm-filing-eval", dependencies: ["VMStorage", "VMCore"]),
        .testTarget(name: "VMStorageTests", dependencies: ["VMStorage", "VMCore"]),
    ],
    swiftLanguageModes: [.v6]
)
