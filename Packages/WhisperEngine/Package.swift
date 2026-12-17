// swift-tools-version: 6.2
import PackageDescription

// Frameworks/whisper.xcframework is built by Scripts/build-whisper.sh (not in git).
let package = Package(
    name: "WhisperEngine",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "WhisperEngine", targets: ["WhisperEngine"]),
    ],
    dependencies: [
        .package(path: "../SentinelCore"),
    ],
    targets: [
        .binaryTarget(name: "whisper", path: "Frameworks/whisper.xcframework"),
        .target(
            name: "WhisperEngine",
            dependencies: ["whisper", "SentinelCore"],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Metal"),
            ]
        ),
        .testTarget(name: "WhisperEngineTests", dependencies: ["WhisperEngine"]),
    ]
)
