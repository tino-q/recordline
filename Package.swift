// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RecordlineSpeech",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "build/deps/FluidAudio-0.18.5", traits: ["Diarizer"])],
    targets: [
        .target(name: "TranscriptFormat", path: "Shared"),
        .executableTarget(name: "RecordlineSpeech", dependencies: ["TranscriptFormat", .product(name: "FluidAudio", package: "FluidAudio-0.18.5")], path: "Speech", swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
