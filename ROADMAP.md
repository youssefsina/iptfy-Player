# Streamly Roadmap

## Phase 0 — Environment & foundation ✅
- Xcode 27.2, Swift 6.4.2, macOS 27.2 SDK verified on Apple Silicon
- Xcode project (app, unit tests, UI tests), macOS 14 target, Sandbox + Hardened Runtime
- VLCKit 3.7.3 integrated through a local SwiftPM binary package
- MVVM + Services skeleton: PlaybackEngine/VLCPlaybackEngine, KeychainService, SwiftData `Playlist`
- Playback proof of concept with public HLS test streams + automated self-test
- Docs, git repository

## Phase 1 — M3U playlists & Live TV ✅
- Import from URL (progress, timeout, cancel, retry, mapped HTTP/TLS/network errors) or local file (picker, drag & drop)
- Lenient M3U/M3U Plus parser: `#EXTINF`, `#EXTGRP`, tvg-*, group-title, x-tvg-url/url-tvg, BOM/CRLF/UTF-16/legacy encodings,
  relative URLs, duplicates, malformed entries; HLS manifests / media URLs become a single channel
- Versioned SwiftData schema with migration plan; generation-based atomic refresh; favorites/history survive refreshes
- Secrets: one Keychain item per playlist; stream URLs AES-GCM-encrypted at rest; redacted logs/errors
- Three-column Live TV UI, Playlists screen, onboarding, full player controls (tracks, mute, full screen, next/prev, retry)
- Off-main parsing/persistence/search; 100k-channel playlists tested; bounded logo loading
- 94 unit test cases + 8 UI tests; playlist self-test with real playback and channel switching

### Phase 1 follow-ups
- ~~http:// playlists/logos and bookmark-based refresh of local files~~ ✅ Phase 1.1
- ~~Actionable import errors (HTTP 884 and other provider codes), sanitized technical details, Test Connection with Xtream account status, cleanup of never-imported playlists~~ ✅ fix/m3u-import-http-884
- `#EXTVLCOPT` user-agent/referrer per channel (some providers require it) — needs a `PlaybackEngine` option
- Faster cold catalog load for 100k channels (lazy paging or a cached snapshot); `#Index` once the target is macOS 15
- Move the Playlists screen into its own window/inspector when Xtream lands

## Phase 2 — Xtream Codes integration ✅
- Onboarding: Xtream Codes Login · Import M3U URL · Import Local M3U File
- Login sheet (server URL with custom port/base path, pasted get.php links, password toggle,
  Test Connection, http warning) with distinct states: connecting, signing in, synchronizing,
  success, authentication failed, account expired/disabled, server unavailable, timeout, cancelled
- `XtreamAPIClient` (lenient JSON, bounded retries with backoff; never retries 401/403/auth answers),
  `XtreamAuthenticationService`, `XtreamSyncService` (live first, ≤ 2 concurrent requests, atomic generations)
- Schema V3: account snapshot on `Playlist`, `ContentCategory`, `Movie`, `Series`, `PlaybackProgress`;
  V2→V3 migration test. Live channels keyed by stream id (`x:<id>`): favorites/history survive syncs
- Credentials only in the Keychain; live URLs built at play time; deleting removes credentials and data
- Account details panel (status, expiry, remaining, connections, formats, last sync; "Not provided" when absent),
  Edit / Reconnect / Refresh; provider-type badges
- Movies & Series foundation: catalog queries, on-demand movie/series details, VOD/episode URLs, resume positions
- Tests: ~65 Xtream unit tests, 6 UI tests (mock panel), performance (10k live / 50k movies / 20k series),
  real-HTTP checks and an Xtream self-test with real playback

### Phase 2 follow-ups
- Make Live TV usable before movies/series finish saving on a first sync (today the generation
  becomes visible atomically when the whole sync commits: ~9 s for 80k items on an M1 Pro, Debug)
- Faster bulk saves for very large VOD catalogs; incremental sync using `last_modified`
- Short EPG (`get_short_epg`) in the player; catch-up (`tv_archive`)

## Phase 3 — Movies & Series ✅
See [docs/vod.md](docs/vod.md).
- New sidebar (Home, Live TV, Movies, Series, Search · Continue Watching, Favorites, Recently Watched ·
  Playlists, Settings), persisted selection, ⌘1–4 / ⌘F / ⌘,
- Home shelves (only real content), Movies and Series poster grids paged from the store
  (categories, playlist filter, search, sorts that the metadata supports)
- Movie and series details fetched on demand and cached; seasons with specials; tolerant of messy data
- VOD player overlay: timeline, ±skip, speed, aspect, audio/subtitle tracks, fullscreen, auto-hiding controls
- Continue Watching with configurable thresholds; auto next episode with countdown
- Unified favorites/history for channels, movies, series and episodes; global ranked search
- ArtworkLoader (memory/disk cache, coalescing, cancellation, downsampling, hashed names)
- Settings (General, Playback, Storage, About); schema V4; M3U movie classification (strict)
- Tests: unit (catalog, details, navigator, progress, controller, artwork, settings, migration),
  UI (mock panel), PERF lines, VOD self-test with real playback

### Phase 3 follow-ups
- Verify Movies & Series against the owner's real provider (only mock panels so far)
- Series from M3U playlists (needs reliable season/episode metadata)
- Trailers; "mark season watched"; poster prefetching for the next grid page

## Phase 4 — Premium UI/UX & native macOS experience ✅
See [docs/ui-ux-audit.md](docs/ui-ux-audit.md), [docs/design-system.md](docs/design-system.md),
[docs/responsive-layout.md](docs/responsive-layout.md), [docs/ui-performance.md](docs/ui-performance.md).
- Design system: semantic dark/light tokens (colors, type, spacing, radii, motion), shared
  components (cards, shelves, buttons, search field, empty/error/loading states)
- Original icon and brand mark (generated by `scripts/brand/make-icon.swift`); brand in the
  sidebar, welcome screen and About
- Per-screen native toolbars; Live TV with collapsible category/channel columns, a compact
  player bar (LIVE badge, tracks, volume that collapses when narrow) and an optional
  stream-information popover
- Home hero from the user's own library (Continue Watching, else newest with a backdrop)
- Cinematic movie/series details, season chips, "Up Next" episode highlight
- Library screens with shared filter/sort bar; compact grouped search (Esc clears);
  playlist cards with an account panel; three-option onboarding; Settings with an
  Appearance tab (appearance, poster size, reduce motion)
- Reduce Motion (system or app setting) honored everywhere
- DEBUG showcase library and screenshot tour (synthetic, offline) for visual verification
- Tests: DesignSystemTests (tokens, WCAG contrast, grid columns, settings, listing, launch
  options) and PremiumUITests (hero → player, Live columns/diagnostics, seasons, filters,
  search, settings tabs, 960×600, onboarding)

### Phase 4 follow-ups
- Window-server captures above the display's size (1728×1117 and larger on a 14" panel) fall
  back to `cacheDisplay`, which omits vibrant sidebar text; check those sizes on a larger display
- Keyboard navigation inside poster grids (arrow keys) beyond Tab/space; String Catalog
- Recent local searches
- A background, in-process real-provider compatibility check (reads the account from the
  Keychain, prints only redacted results, separates account expiry from network failures)
- Release builds don't launch locally: ad-hoc signed with Hardened Runtime, dyld rejects the
  embedded VLCKit ("different Team IDs"); needs a development identity (or an owner decision)

## Phase 5 — EPG, advanced playback & reliability ✅
- TV guide from XMLTV (Xtream `xmltv.php`, M3U `url-tvg`), gzip, time zones, 8-day window,
  local cache, automatic refresh; Xtream short-EPG fallback
- TV Guide screen (paged timeline, days, category filter, search, programme details);
  current programme and progress in Live TV rows and the player bar
- Bounded auto-reconnect with backoff, stall detection, buffering presets, remembered
  audio/subtitle languages, codec/bitrate/frame-rate diagnostics, cleanup on stop/quit
- Fixed: a pause could turn into "buffering" (libVLC cache refill), the cause of the VOD
  self-test's intermittent `FAIL(pause)`
- Headless VLC check, hidden launch probe, Release signing check
- Details: docs/epg-playback.md

### Phase 5 follow-ups
- Release launch needs the owner's Apple Development team (`scripts/release-check.sh`)
- In-process real-provider check (hidden; Keychain reads without UI need a signed build)
- Catch-up/timeshift, reminders and EPG for M3U files without `url-tvg` (out of scope so far)

## 1.0.3 — Live TV full screen, guide day titles ✅
- Fixed: leaving Live TV full screen (Esc/F, bar button, green button, another section) could
  leave the window and the hidden columns out of step. `FullscreenPolicy` decides every request;
  full screen acts on the main window, restores the columns and sidebar, keeps an app that was
  already full screen, and ignores requests during the animation
- Fixed: the TV Guide header said "Yesterday" just after midnight; later day titles count from today
- Release notes: CHANGELOG.md

## 1.0.2 — Stream-drop recovery, stress check ✅
- Fixed: when a stream's connection dropped (live channel, server closing), libVLC reported
  "paused" and the engine passed it on as a pause: no reconnect, no stall detection, the
  channel just sat paused. An unrequested pause is now the end of the stream, so the bounded
  reconnect (1/2/4/8/15 s) runs; a long outage ends in a clear failure after 5 attempts
- `scripts/stress-check.sh` (headless; real `PlayerViewModel` + VLC engine, synthetic media on
  127.0.0.1, a few public streams): MP4/MKV/TS/HLS start, seek, pause, resume, audio and subtitle
  tracks; 120 switches + bursts with memory/thread/descriptor checks; outage, stall, long
  outage, cut movie; prolonged live playback. `verify.sh --full` runs its formats + network phases
- Known limitation: libVLC reports no duration for MPEG-TS movies over HTTP, so `.ts` VOD has
  no seek bar (progress still uses the provider's duration)
- Real-provider compatibility is still unverified (the configured account expired 2026-12-14)

## 1.0.1 — Post-release playback fixes ✅
- Fixed: a stream that a provider refuses with an HTML page or junk data (typical of expired
  accounts) was shown as "playing": black screen, controls auto-hidden, no error. Playback now
  counts only after decoded media; otherwise "Playback Failed" with an explanation within 8 s
  (immediately when libVLC gives up)
- Fixed: the previous movie's last picture stayed visible behind a new or failing stream
- Playback failures now name the provider's account problem (expired/inactive) when known
- Headless regression check for refused/broken streams (401/403/404/HTML/empty/garbage/hang)
- Real provider: the configured demo account is expired (2026-12-14); full real-provider testing
  is pending a new account entered in the app

## Phase 7 — Final release & packaging ✅ (1.0.0)
- Version 1.0.0 (build 1); test switches, sample streams and the developer sidebar are Debug-only
- `scripts/package.sh`: clean signed Release (Apple Development, Hardened Runtime, App Sandbox,
  no get-task-allow), full signature/entitlement/content checks, launch outside the project,
  DMG (designed window) + ZIP + checksums in `dist/`
- Installed in /Applications and verified hidden: launch, existing library and Keychain access
- Limitations: not notarized (personal use), certificate renewal before 2027-12-12, real-provider
  playback unverified (demo account expired 2026-12-14). See docs/packaging.md.

### Later
- Verify real-provider playback with a working account
- Catch-up/timeshift, reminders (see Phase 5 follow-ups)

## Phase 6 — Final Quality Assurance ✅
- Sleep/wake handling (live connection released before sleep, reopened after wake; on-demand
  paused), `--provider-check`, synthetic showcase guide + TV Guide UI test and tour screen,
  `verify.sh --ui` runs every step and lists all failures
- Release signing fixed: the Apple Development identity was invalid because the WWDR G3
  intermediate was missing; installed Apple's intermediate (verified against Apple Root CA).
  `release-check.sh`: app + VLCKit signed by the team, Hardened Runtime on, launch OK
- Verified 2026-12-12/15: 300 unit tests, 32/32 UI tests, 4/4 playback self-tests, tour at
  960×600–2560×1440 dark/light, Release launch, headless VLC leak check (≈128 B per play inside
  VLCKit's VideoToolbox path)
- Release CPU/memory: idle 0.2% / 61 MB, live playback 11.5% avg / 151 MB (Phase 4: 0.1% / 67 MB,
  12.8% / 157 MB)
- Real provider: Keychain access approved for the signed build; the demo account is expired
  (provider-reported 2026-12-14), so no further checks ran. Needs a working account.

### Original Phase 6 scope
- New UI to verify interactively: TV Guide screen, programme rows, playback settings,
  stream information
- Deferred interactive verification (with the owner's permission, `./scripts/verify.sh --ui`):
  all UI tests incl. `PremiumUITests` and the new full-screen test, the four playback
  self-tests, the screenshot tour at every size, manual full-screen/VoiceOver passes
- More settings (buffering, user agent); favorites ordering/folders
- Localization (String Catalog)
- Developer ID signing + notarization if ever shared
- Re-evaluate VLCKit 4.x (official SPM) once it ships a stable release
