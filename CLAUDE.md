# CLAUDE.md — Streamly

Native macOS IPTV player (personal use). Swift 6 + SwiftUI + SwiftData + VLCKit 3.
Read README.md for tool versions and structure; ROADMAP.md for what's next.

## Hard rules
- 100% native: no Electron, React, Next.js, Flutter, Tauri, web views for UI, or external backend.
- Deployment target is macOS 14.0. Don't use APIs newer than 14 without `if #available`.
- Swift language mode 6 (strict concurrency). UI, view models and engines are `@MainActor`.
- Only `Services/Playback/VLCPlaybackEngine.swift` (and tests) may `import VLCKit`.
  Everything else goes through the `PlaybackEngine` protocol.
- Secrets (passwords, tokens, Xtream credentials) go in the Keychain via `SecureStore`,
  never in SwiftData, UserDefaults, logs or source.
- Keep App Sandbox and Hardened Runtime on. Add entitlements narrowly when needed.
- Don't add third-party dependencies without a clear need; prefer Apple frameworks.
- Don't commit `Packages/VLCKitBinary/VLCKit.xcframework` (it's fetched by script).

## Architecture (MVVM + Services)
- Views: SwiftUI, thin, bind to `@Observable` view models.
- ViewModels: `@MainActor @Observable final class`, dependencies injected via init as protocols.
- Services: protocol + concrete implementation; register concrete ones in `App/AppEnvironment.swift`.
- Models: SwiftData `@Model`; register new models in `PersistenceController.schema`.
- New files dropped into `Streamly/`, `StreamlyTests/`, `StreamlyUITests/` are picked up
  automatically (synchronized groups); no need to edit project.pbxproj for sources.

## Commands
```bash
./scripts/fetch-vlckit.sh   # once per clone
xcodebuild -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build
xcodebuild test -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -only-testing:StreamlyTests
./scripts/verify.sh         # build + all tests + live playback self-test (must print STREAMLY_SELFTEST PASS)
```

## Testing
- Unit tests use Swift Testing (`import Testing`, `@Test`, `#expect`); UI tests use XCTest.
- Test view models with `MockPlaybackEngine`, never with real network streams.
- Keychain tests must use a unique `service` name and clean up.
- After changing playback code, run the self-test (`--playback-self-test --exit-after-self-test`).

## VLCKit notes
- Version 3.7.3 (libVLC 3.0.23), official binary from download.videolan.org, SHA-256 pinned in
  `scripts/fetch-vlckit.sh`. Upstream SPM support exists only for 4.0 alpha — don't switch
  until 4.0 is stable (API differs: e.g. VLCMediaPlayer state/time APIs changed).
- Delegate callbacks arrive on the main thread; conformance is `@preconcurrency`.
- libVLC reports `buffering` repeatedly during playback; the engine maps it to `.playing`
  when `isPlaying` is true.
