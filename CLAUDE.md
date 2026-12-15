# CLAUDE.md — iptfy Player

Native macOS IPTV player (personal use), shown to users as **iptfy Player**. Internal names
stay `Streamly` (project, scheme, target, Swift module, bundle ID `dev.streamly.Streamly`,
Keychain service, HTTP User-Agent): renaming them would orphan the user's data and Keychain
items. User-facing text says "iptfy Player"; the built app is `iptfy Player.app`. Swift 6 + SwiftUI + SwiftData + VLCKit 3.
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
6. Run `./scripts/verify.sh --full` (non-interactive, in the background). Interactive checks
   (`--ui`) only with the owner's permission (see "Testing workflow").
7. Fix every confirmed regression; never merge failing code. Report failed checks separately
   from deferred (not run) checks.
8. Commit with descriptive messages (no credentials, no VLCKit binary, no build products).
9. `git push -u origin <branch>`.
10. After successful verification: `git checkout main && git merge --ff-only <branch>`
    (or `--no-ff` if main moved), then `git push origin main`.
11. Verify the final `main` builds.
Never force-push. If no remote is configured, report it instead of skipping the push.

## Testing workflow (permanent)
- Run builds and genuinely non-interactive tests (unit, integration, networking, security,
  performance) from the terminal, preferably in the background: `./scripts/verify.sh --quick`
  while iterating, `--full` before committing. The app only hosts unit tests invisibly
  (`LaunchOptions.hostingUnitTests`: no window, no Dock icon, isolated store and secrets).
- Never take control of the owner's screen, keyboard or pointer. Don't launch Xcode or the app
  in the foreground, run UI automation (`StreamlyUITests`, Xcode MCP test runs) or foreground
  playback/self-tests (`--*-self-test`, `--showcase-tour`) without the owner's permission
  (`./scripts/verify.sh --ui` asks first). Don't launch the app when a phase is finished.
- Comprehensive UI and responsive-layout testing is deferred to Phase 6 (Final Quality
  Assurance). Keep every existing test; never delete or weaken one to get a green run.
- Don't re-run suites that already passed unless relevant code changed; pass the affected
  suites to `--quick`. Keep work efficient in time and tokens.
- Investigate confirmed functional regressions before merging.

## Real-provider testing (permanent)
- The owner's authorized IPTV account is the real-world source for targeted compatibility
  checks. The owner enters it in the app; it lives only in the Keychain (`PlaylistSecretsStore`).
- Never hard-code, print, log, commit, screenshot or put in docs/fixtures/reports its
  credentials or URLs, and never ask the owner to paste them. A check reads them from the
  Keychain inside the app process and reports only redacted results (`Redactor`).
- Routine automated tests use mocks and synthetic data (`example.com` / `.invalid` hosts,
  `MockPanelServer`, `server.py`) and the public streams in `TestStream.catalog`.
- When relevant to a change, check authentication, synchronization, Live TV, Movies, Series
  and playback against the real provider, in the background, without touching the screen.
- Respect the provider's connection limit (one stream at a time) and avoid repeated requests:
  no polling, no loops, no bulk re-syncs just to test.
- In reports, separate account problems (expired, disabled, wrong credentials: HTTP 401/403,
  `auth: 0`, `status: Expired/Disabled`) from temporary network failures (timeouts, DNS,
  5xx). When the account stops working, tell the owner so they can provide a replacement.
  Never work around a refusal.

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
- TV guide (docs/epg-playback.md): `Services/EPG` (`EPGLoader`, `XMLTVParser`, `EPGCache`) and
  `GuideViewModel`. Sources come from the Keychain at request time (`PlaylistLibrary.epgURLs`);
  the cache holds programmes only (no URLs). Show only provider data: never invent schedules.
  Xtream `get_short_epg` is on demand and rate-limited (15 min per channel).
- Playback recovery lives in `PlayerViewModel` (`ReconnectPolicy`): bounded, only after a
  stream played, always through `engine.play` (one connection). Settings reach the player
  through `PlayerViewModel.preferences`, read at each start.
- Artwork goes through `ArtworkLoader` (validated http(s) URLs, hashed cache names, no
  cookies/credentials, no logging of image URLs).
- Single-key shortcuts live in `PlayerKeyboardController` and must not fire while typing.
- Navigation: `AppSection` / `AppNavigation`; settings: `AppSettings` (UserDefaults, isolated
  suite in UI tests/self-tests). No sensitive data in Settings.
- M3U entries become movies only via `M3UContentClassifier` (strict `/movie/…/<id>.<ext>`);
  never classify by name or group.
- UI (docs/design-system.md): use the tokens in `Views/DesignSystem/Tokens` (`AppColors`,
  `AppTypography`, `AppSpacing`/`AppRadius`/`AppLayout`, `AppMotion`) — no literal colors,
  font sizes or radii in screens. Prefer native controls; shared pieces live in
  `Views/DesignSystem/Components`. Animations go through `AppMotion.animation(_:reduceMotion:)`
  with `@Environment(\.streamlyReduceMotion)`. Text on artwork needs a dark scrim.
  `DesignSystemTests` checks WCAG contrast: change a color, run it.
- Put `.accessibilityElement(children: .contain)` on a container before giving it an
  identifier, or SwiftUI stamps that identifier on its direct children (tests can't find them).
- NSView subclasses that draw: set `clipsToBounds = true` and fill `bounds`, not `dirtyRect`
  (macOS 14 doesn't clip by default; a fixture once painted over the Live TV columns).
- Visual checks: `--showcase` (DEBUG; synthetic offline library on `showcase.invalid`) and
  `--showcase-tour=quick|full|WxH-WxH` with `--appearance=`, `--showcase-screens=`,
  `--showcase-windowserver`, `--showcase-empty` (see docs/responsive-layout.md). Never use
  real provider data in screenshots.
- New files dropped into `Streamly/`, `StreamlyTests/`, `StreamlyUITests/` are picked up
  automatically (synchronized groups); no need to edit project.pbxproj for sources.

## Release signing
- Release builds use Hardened Runtime; library validation rejects the embedded VLCKit when the
  app is ad-hoc signed (no team ID). Sign with the owner's Apple Development team: put
  `TEAM_ID=…` in `Config/Signing.local` (git-ignored) and run `scripts/release-check.sh`.
  Never "fix" this by disabling library validation or Hardened Runtime. If `security
  find-identity -v -p codesigning` shows 0 valid identities while a certificate exists, the
  Apple WWDR G3 intermediate is missing: install it from apple.com/certificateauthority.
- Packaging (docs/packaging.md): `scripts/package.sh` builds a clean Release without
  `get-task-allow` (`CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO`), verifies signatures, entitlements,
  contents and a launch outside the project, and writes `dist/` (git-ignored). Test-only launch
  switches and `TestStream.catalog` are Debug-only; Release keeps `--launch-probe` and
  `--provider-check` (`STREAMLY_PROVIDER_CHECK_OFFLINE=1`: local data + Keychain, no network).
  Don't replace `/Applications/iptfy Player.app` without the owner's permission.
- `--launch-probe` starts hidden with an isolated store, prints `STREAMLY_LAUNCH_OK` and quits.
- `--provider-check` (hidden, read-only): signs in to each configured Xtream account, counts
  the catalog lists, loads the guide and plays one live channel headless, printing only
  redacted `PROVIDER_CHECK` lines. It refuses to run while the app is open (one connection),
  stops at an expired/disabled/refused account, and never shows a Keychain prompt unless
  `STREAMLY_PROVIDER_CHECK_PROMPT=1` (owner present).
- UI automation uses standard authenticated macOS permissions (Automation Mode asks the owner
  to authenticate once). Never enable unauthenticated automation or Developer Mode for it.
- Ad-hoc Debug builds change their code signature on every build, so reading existing Keychain
  items can show a macOS access prompt. Don't run real-provider checks from a rebuilt ad-hoc app
  while the owner is using the Mac; prefer the signed build.

## Commands
```bash
./scripts/fetch-vlckit.sh   # once per clone
xcodebuild -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build
xcodebuild test -project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -only-testing:StreamlyTests
./scripts/verify.sh --quick [Suite …]  # Debug build + targeted unit suites (default: AppConfigurationTests DesignSystemTests)
./scripts/verify.sh [--full]           # Debug + Release, all non-interactive tests + PERF lines, HTTP integration check
./scripts/verify.sh --ui               # with permission only: UI tests + the four playback self-tests
```

## Testing
- Unit tests use Swift Testing (`import Testing`, `@Test`, `#expect`); UI tests use XCTest.
- Test view models with `MockPlaybackEngine`, never with real network streams.
- Keychain tests must use a unique `service` name and clean up.
- After changing playback code, ask permission, then run the self-tests (`--playback-self-test`,
  `--playlist-self-test`, and `--vod-self-test=<port>` against scripts/http-integration/server.py,
  each with `--exit-after-self-test`).
- UI tests: `PremiumUITests` run on `--ui-testing --showcase` (no server). If `xcodebuild test`
  reports "Not authorized for performing UI testing actions", run them through Xcode (MCP `RunSomeTests`), only with the owner's permission.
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
- libVLC keeps reporting `buffering` after a pause (cache refill): the engine keeps a requested
  pause as `.paused` until `resume()`. Check engine changes with `scripts/playback-check.sh`
  (headless VLCKit, dummy outputs; part of `verify.sh --full`).
- libVLC reports `playing` for anything its input reads, even an HTML page or garbage from a
  refusing provider: the engine counts playback only after a decoded picture/audio
  (`checkDecoded`), fails "not playable" otherwise, and keeps the video surface transparent
  until the new media shows a picture (libVLC keeps the previous media's last frame).
  `PLAYBACK_CHECK_MODE=errors` (scripts/playback-check/failure_server.py) guards this.
- libVLC also reports `paused` when the input ends on its own (a dropped connection): the
  engine maps a pause it didn't request to `.ended`, so `PlayerViewModel` reconnects.
  `scripts/stress-check.sh [formats,switch,network,long]` checks recovery, switching, formats
  and resource cleanup headless (synthetic media from `scripts/stress-check/`, 127.0.0.1).
- Late `stopped` notifications from the previous media arrive after `play(url:)`; the engine
  ignores them until the new media reports its first state (`awaitingNewMedia`).
