# CLAUDE.md — Streamly

Native macOS IPTV player (personal use). Swift 6 + SwiftUI + SwiftData + VLCKit 3.
Read README.md for tool versions and structure; ROADMAP.md for what's next.

## Hard rules
- 100% native: no Electron, React, Next.js, Flutter, Tauri, web views for UI, or external backend.
- Deployment target is macOS 14.0. Don't use APIs newer than 14 without `if #available`.
- Swift language mode 6 (strict concurrency). UI, view models and engines are `@MainActor`.
- Only `Services/Playback/VLCPlaybackEngine.swift` (and tests) may `import VLCKit`.
  Everything else goes through the `PlaybackEngine` protocol.
- Secrets (passwords, tokens, Xtream credentials, playlist/EPG URLs) go in the Keychain via
  `PlaylistSecretsStore` (one item per playlist), never in SwiftData, UserDefaults, logs or
  source. Stream URLs are sealed with the playlist's key (`StreamURLCipher`). User-facing
  errors and logs use `Redactor`; never interpolate a URL into a message.
- Keep App Sandbox and Hardened Runtime on. Add entitlements narrowly when needed.
- Don't add third-party dependencies without a clear need; prefer Apple frameworks.
- Don't commit `Packages/VLCKitBinary/VLCKit.xcframework` (it's fetched by script).

## Architecture (MVVM + Services)
- Views: SwiftUI, thin, bind to `@Observable` view models.
- ViewModels: `@MainActor @Observable final class`, dependencies injected via init as protocols.
- Services: protocol + concrete implementation; register concrete ones in `App/AppEnvironment.swift`.
- Models: versioned SwiftData schema. Never edit a shipped `StreamlySchemaVn`: copy it to
  `Vn+1`, move the typealiases, add a `MigrationStage` in `StreamlyMigrationPlan`, and add a
  migration test (see `MigrationTests`). New attributes need inline defaults.
- Views get value snapshots (`PlaylistInfo`, `ChannelSummary`), never live `@Model` objects.
- Heavy SwiftData work goes through `PlaylistDatabase` (`@concurrent`, fresh `ModelContext`
  per call); the main context is only for small metadata (playlists, favorites, history).
- Channels are keyed `(playlistID, generation)`; favorites/history by `(playlistID, stableKey)`.
- New files dropped into `Streamly/`, `StreamlyTests/`, `StreamlyUITests/` are picked up
  automatically (synchronized groups); no need to edit project.pbxproj for sources.

## Commands
```bash
./scripts/fetch-vlckit.sh   # once per clone
xcodebuild -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build
xcodebuild test -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -only-testing:StreamlyTests
./scripts/verify.sh         # build + all tests + playback & playlist self-tests (must print both PASS lines)
```

## Testing
- Unit tests use Swift Testing (`import Testing`, `@Test`, `#expect`); UI tests use XCTest.
- Test view models with `MockPlaybackEngine`, never with real network streams.
- Keychain tests must use a unique `service` name and clean up.
- After changing playback code, run both self-tests (`--playback-self-test` and
  `--playlist-self-test`, each with `--exit-after-self-test`).
- Library/import tests use `LibraryHarness` + `MockDownloader` (TestSupport.swift); network
  error mapping uses `StubURLProtocol`. UI tests launch with `--ui-testing` (isolated store,
  in-memory secrets) and seed via `STREAMLY_SEED_M3U`; fixtures use `.invalid` hosts.
- `LargePlaylistTests` prints `PERF` lines (parse/import/search/reload at up to 100k channels).

## VLCKit notes
- Version 3.7.3 (libVLC 3.0.23), official binary from download.videolan.org, SHA-256 pinned in
  `scripts/fetch-vlckit.sh`. Upstream SPM support exists only for 4.0 alpha — don't switch
  until 4.0 is stable (API differs: e.g. VLCMediaPlayer state/time APIs changed).
- Delegate callbacks arrive on the main thread; conformance is `@preconcurrency`.
- libVLC reports `buffering` repeatedly during playback; the engine maps it to `.playing`
  when `isPlaying` is true.
- libVLC often reports an unreachable stream as `stopped`/`ended`, not `error`; the engine
  treats a media that stops on its own before ever playing as `.failed`.
- Late `stopped` notifications from the previous media arrive after `play(url:)`; the engine
  ignores them until the new media reports its first state (`awaitingNewMedia`).
