// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SemanticEngine",
    platforms: [.macOS(.v26)],
    products: [.library(name: "SemanticEngine", targets: ["SemanticEngine"])],
    dependencies: [.package(path: "../SentinelCore")],
    targets: [
        .target(name: "SemanticEngine", dependencies: ["SentinelCore"]),
        .testTarget(name: "SemanticEngineTests", dependencies: ["SemanticEngine"]),
    ]
)
