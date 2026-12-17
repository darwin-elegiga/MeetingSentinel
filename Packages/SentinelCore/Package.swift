// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SentinelCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SentinelCore", targets: ["SentinelCore"]),
    ],
    targets: [
        .target(name: "SentinelCore"),
        .testTarget(name: "SentinelCoreTests", dependencies: ["SentinelCore"]),
    ]
)
