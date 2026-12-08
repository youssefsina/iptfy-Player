# Streamly

A native macOS IPTV player for personal use — Swift, SwiftUI, SwiftData and VLCKit.
No Electron, web views, cross-platform frameworks or backend.

> Status: **Phase 0 — environment & foundation.** The app plays public test
> streams through VLCKit; IPTV features (M3U/Xtream, EPG, …) are on the
> [roadmap](ROADMAP.md).

## Requirements

| Tool | Version verified |
|---|---|
| macOS (dev machine) | 27.2.1, Apple Silicon (M1 Pro) |
| Xcode | 27.2 (27B52) |
| Swift | 6.4.2 (language mode 6) |
| macOS SDK | 27.2 |
| VLCKit | 3.7.3 (libVLC 3.0.23 "Vetinari"), official VideoLAN binary |
| Git | 2.54.0 |
| **Deployment target** | **macOS 14.0** |

No Homebrew, CocoaPods or Carthage needed. SwiftUI, SwiftData, XCTest,
Swift Testing and Swift Package Manager all come with Xcode.

## Getting started

```bash
./scripts/fetch-vlckit.sh      # downloads + checksum-verifies VLCKit (~88 MB, once)
open Streamly.xcodeproj        # then ⌘R to run, ⌘U to test
```

VLCKit is not committed (≈420 MB unpacked). The script downloads the official
archive from `download.videolan.org`, checks a pinned SHA-256 and installs it
into `Packages/VLCKitBinary/`.

## Commands

```bash
# Build (Debug)
xcodebuild -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData build

# Unit + UI tests
xcodebuild test -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData

# Only unit tests
xcodebuild test -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData -only-testing:StreamlyTests

# Run the app
open build/DerivedData/Build/Products/Debug/Streamly.app

# End-to-end playback check (video frames displayed + audio buffers played)
build/DerivedData/Build/Products/Debug/Streamly.app/Contents/MacOS/Streamly \
  --playback-self-test --exit-after-self-test

# Everything above in one go
./scripts/verify.sh
```

## Architecture — MVVM + Services

```
Views (SwiftUI)  ──binds──▶  ViewModels (@Observable, @MainActor)
                                   │ depends on protocols
                                   ▼
                          Services (PlaybackEngine, SecureStore, …)
                                   │
                    VLCKit · Keychain · SwiftData (Models)
```

- **Views** are thin; no business logic, no VLCKit imports.
- **ViewModels** own UI state and talk to services through protocols, so they
  are unit-tested with mocks (`StreamlyTests/MockPlaybackEngine.swift`).
- **Services**
  - `PlaybackEngine` (protocol) → `VLCPlaybackEngine` (VLCKit). An
    AVPlayer-based engine can be added behind the same protocol.
  - `SecureStore` (protocol) → `KeychainService` (generic-password items).
- **Models** — SwiftData `@Model` types (`Playlist`). Secrets never go into
  SwiftData; they are stored in the Keychain under `Playlist.credentialKey`.
- **AppEnvironment** is the composition root that wires concrete services.

## Project structure

```
Streamly.xcodeproj              Xcode project (folders are synchronized groups:
                                new files in these folders are picked up automatically)
Streamly/
  App/                          StreamlyApp, AppEnvironment, persistence, launch options, self-test
  Models/                       SwiftData models, TestStream catalog
  ViewModels/                   PlayerViewModel
  Views/                        RootView, PlayerScreen, VideoSurfaceView (NSViewRepresentable)
  Services/Playback/            PlaybackEngine protocol, VLCPlaybackEngine
  Services/Security/            SecureStore protocol, KeychainService
  Resources/                    Assets.xcassets
StreamlyTests/                  Unit tests (Swift Testing)
StreamlyUITests/                UI tests (XCTest / XCUITest)
Config/Streamly.entitlements    App Sandbox + outgoing network + user-selected files (read-only)
Packages/VLCKitBinary/          Local SwiftPM wrapper around VLCKit.xcframework
scripts/fetch-vlckit.sh         Download + verify VLCKit
scripts/verify.sh               Build, test and playback self-test
```

## Security & signing

- App Sandbox enabled; only outgoing network connections and user-selected
  read-only files are allowed. Hardened Runtime is enabled.
- Signed "to run locally" (ad-hoc). No Apple Developer account is required for
  personal use. See ROADMAP for notarization if you ever distribute it.

## Test streams

Used only for development:
- Apple BipBop HLS example (`devstreaming-cdn.apple.com`), published by Apple for developers.
- Big Buck Bunny HLS (`test-streams.mux.dev`), Mux's public test stream; film © Blender Foundation, CC-BY.
