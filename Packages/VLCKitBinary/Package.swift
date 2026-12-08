// swift-tools-version: 5.9
// Local SwiftPM wrapper around the official, prebuilt VLCKit.xcframework
// published by VideoLAN. Run `scripts/fetch-vlckit.sh` to download it.
//
// Why a local wrapper: VideoLAN's own Package.swift exists only for the
// VLCKit 4.0 alpha line (it points at unstable nightly builds). Stable 3.x is
// distributed as a binary archive. When 4.0 ships stable, replace this
// package with https://code.videolan.org/videolan/VLCKit and keep
// `import VLCKit` unchanged (note: 4.0 has API changes).
import PackageDescription

let package = Package(
    name: "VLCKitBinary",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VLCKit", targets: ["VLCKit"])
    ],
    targets: [
        .binaryTarget(name: "VLCKit", path: "VLCKit.xcframework")
    ]
)
