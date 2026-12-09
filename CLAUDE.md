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
  Current: app-sandbox, network.client, files.user-selected.read-only,
  files.bookmarks.app-scope (refreshing local playlists). `AppConfigurationTests` guards them.
- ATS: `Config/Info.plist` sets `NSAllowsArbitraryLoads` (owner-approved) because IPTV
  playlists/logos are often plain http on arbitrary hosts. Never add per-domain TLS downgrades
  or disable certificate validation.
- Don't add third-party dependencies without a clear need; prefer Apple frameworks.
- Don't commit `Packages/VLCKitBinary/VLCKit.xcframework` (it's fetched by script).

## Git workflow (mandatory for every development phase)
1. Check `git status` (working tree must be clean or changes understood).
2. `git checkout main && git pull --ff-only`.
3. Create a branch for the phase: `feature/<phase>-<topic>` (e.g. `feature/phase-1-m3u-playlists`).
4. Implement all phase requirements on that branch.
5. Build Debug and Release.
6. Run all unit, integration and UI tests (Xcode MCP `RunAllTests`/`BuildProject` where
   available, `xcodebuild`/`./scripts/verify.sh` otherwise).
7. Fix every confirmed regression; never merge failing code.
8. Commit with descriptive messages (no credentials, no VLCKit binary, no build products).
9. `git push -u origin <branch>`.
10. After successful verification: `git checkout main && git merge --ff-only <branch>`
    (or `--no-ff` if main moved), then `git push origin main`.
11. Verify the final `main` builds.
Never force-push. If no remote is configured, report it instead of skipping the push.

## Real-world testing
- The owner tests their own authorized M3U playlist manually through the app UI only.
  Their credentials/URLs must never appear in source, Git, docs, logs, fixtures or test reports;
  the app stores them in the Keychain.
- Automated tests use synthetic playlists (`example.com` / `.invalid` hosts), mocks, and the
  public test streams in `TestStream.catalog`.

## Architecture (MVVM + Services)
- Views: SwiftUI, thin, bind to `@Observable` view models.
- ViewModels: `@MainActor @Observable final class`, dependencies injected via init as protocols.
- Services: protocol + concrete implementation; register concrete ones in `App/AppEnvironment.swift`.
- Models: versioned SwiftData schema (current: V4). Never edit a shipped `StreamlySchemaVn`: copy it to
  `Vn+1`, move the typealiases, add a `MigrationStage` in `StreamlyMigrationPlan`, and add a
  migration test (see `MigrationTests`). New attributes need inline defaults.
- Views get value snapshots (`PlaylistInfo`, `ChannelSummary`), never live `@Model` objects.
- Heavy SwiftData work goes through `PlaylistDatabase` (`@concurrent`, fresh `ModelContext`
  per call); the main context is only for small metadata (playlists, favorites, history).
- Channels are keyed `(playlistID, generation)`; favorites/history by `(playlistID, stableKey)`.
- Xtream: `Services/Xtream/` (`XtreamAPIClient`, `XtreamAuthenticationService`, `XtreamSyncService`).
  Provider JSON is untrusted: decode with `LenientDecoding` helpers, never force-unwrap fields.
  Credentials live only in `PlaylistSecrets.xtream`; build stream URLs with `XtreamServer` at
  play time, never store or log them. Never retry 401/403/auth answers or work around
  expired/disabled accounts. Live stable keys are `x:<stream_id>`, movies `m:<id>`, series `s:<id>`.
- Movies & Series (docs/vod.md): grids page from the store via `CatalogBrowserViewModel`
  (`PlaylistDatabase+Catalog`); never load a whole VOD library into memory. Details are fetched
  on demand through `VODDetailsCache`. Seasons/episodes go through `EpisodeNavigator`.
  `VODPlaybackController` owns movie/episode playback and progress; thresholds live in
  `ProgressPolicy` (don't hard-code them). Favorites/history/progress are keyed
  `(playlistID, key)` with a kind (`LibraryItemKind`); episode keys are `e:<id>`.
- One video view: the VOD player is an overlay; Live TV's `PlayerScreen` gets
  `showsSurface: false` while it's up. Never host the engine's view twice.
- Artwork goes through `ArtworkLoader` (validated http(s) URLs, hashed cache names, no
  cookies/credentials, no logging of image URLs).
- Single-key shortcuts live in `PlayerKeyboardController` and must not fire while typing.
- Navigation: `AppSection` / `AppNavigation`; settings: `AppSettings` (UserDefaults, isolated
  suite in UI tests/self-tests). No sensitive data in Settings.
- M3U entries become movies only via `M3UContentClassifier` (strict `/movie/…/<id>.<ext>`);
  never classify by name or group.
- New files dropped into `Streamly/`, `StreamlyTests/`, `StreamlyUITests/` are picked up
  automatically (synchronized groups); no need to edit project.pbxproj for sources.

## Commands
```bash
./scripts/fetch-vlckit.sh   # once per clone
xcodebuild -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build
xcodebuild test -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -only-testing:StreamlyTests
./scripts/verify.sh         # build + all tests + playback, playlist, Xtream and VOD self-tests (all must PASS)
```

## Testing
- Unit tests use Swift Testing (`import Testing`, `@Test`, `#expect`); UI tests use XCTest.
- Test view models with `MockPlaybackEngine`, never with real network streams.
- Keychain tests must use a unique `service` name and clean up.
- After changing playback code, run the self-tests (`--playback-self-test`,
  `--playlist-self-test`, and `--vod-self-test=<port>` against scripts/http-integration/server.py,
  each with `--exit-after-self-test`).
- UI tests navigate with `app.openLiveTV()` / `app.openSection("sidebar.movies")`
  (StreamlyUITests/UITestNavigation.swift); Live TV categories are `app.liveCategories`.
- VOD tests: `XtreamPanel.serveDetails`/`seriesInfo` (VODTestSupport.swift), `FakeArtworkFetcher`,
  `makeTestSettings()`. `VODPerformanceTests` prints `PERF vod` lines.
- Library/import tests use `LibraryHarness` + `MockDownloader` (TestSupport.swift); network
  error mapping uses `StubURLProtocol`. UI tests launch with `--ui-testing` (isolated store,
  in-memory secrets) and seed via `STREAMLY_SEED_M3U`; fixtures use `.invalid` hosts.
- Launch-argument values must be single tokens (`--flag=value`): AppKit treats a bare
  argument as a file to open and SwiftUI then launches without its window.
- Xtream tests use `XtreamPanel` (StreamlyTests/XtreamFixtures.swift) on `MockDownloader`;
  UI tests use `MockPanelServer`'s `/xtream` routes (users `good`, `expired`, `slow`).
  `--xtream-self-test=<port>` targets 127.0.0.1 only (verify.sh starts server.py for it).
- `XtreamPerformanceTests` prints `PERF xtream` lines (10k live / 50k movies / 20k series).
- `LargePlaylistTests` prints `PERF` lines (parse/import/search/reload at up to 100k channels).
- Real HTTP: UI tests that need a server host `MockPanelServer` (127.0.0.1, synthetic data);
  only the UI test *runner* has `network.server` (`Config/StreamlyUITests.entitlements`), never
  the app. `scripts/http-integration-check.sh` compiles the networking sources against
  `scripts/http-integration/server.py` (884, gzip, redirects, chunked) and is part of verify.sh.
- Import failures: never treat a non-2xx status as success, never retry with a different
  identity/User-Agent to get past a provider refusal. Diagnostics (`ImportDiagnostics`) are
  sanitized when recorded; `ImportFailureTests` checks credentials never leak.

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
