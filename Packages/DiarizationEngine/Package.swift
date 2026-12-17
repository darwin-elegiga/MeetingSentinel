// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DiarizationEngine",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "DiarizationEngine", targets: ["DiarizationEngine"]),
    ],
    dependencies: [
        .package(path: "../SentinelCore"),
        // Only the diarization trait: we transcribe with whisper.cpp, not FluidAudio's ASR.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: ["Diarizer"]),
    ],
    targets: [
        .target(name: "DiarizationEngine", dependencies: ["SentinelCore", .product(name: "FluidAudio", package: "FluidAudio")]),
        .testTarget(name: "DiarizationEngineTests", dependencies: ["DiarizationEngine"]),
    ]
)
