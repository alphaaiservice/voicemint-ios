// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VoiceMint",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "VoiceMint", targets: ["VoiceMint"]),
    ],
    targets: [
        // Platform-independent: protocol codec, session state machine, PCM helpers.
        // Builds and tests on Linux (`swift test`).
        .target(name: "VoiceMintCore"),
        // URLSessionWebSocketTask transport + AVAudioEngine voice-processing audio (iOS).
        .target(name: "VoiceMint", dependencies: ["VoiceMintCore"]),
        .testTarget(
            name: "VoiceMintCoreTests",
            dependencies: ["VoiceMintCore"]
            // Loads ../../protocol/test-vectors through #filePath (no bundled copy).
        ),
        .testTarget(name: "VoiceMintTests", dependencies: ["VoiceMint"]),
    ]
)
