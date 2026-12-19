# iptfy Player

A native macOS IPTV player for personal use — Swift, SwiftUI, SwiftData and VLCKit.
No Electron, web views, cross-platform frameworks or backend.

> The app is named **iptfy Player**; the Xcode project, scheme and bundle ID keep the
> internal name `Streamly`.
>
> Status: **1.0.3 — released for personal use** (1.0.3: leaving Live TV full screen restores the
> layout; TV Guide day titles after midnight). Release notes: [CHANGELOG.md](CHANGELOG.md). Build the installer with
> `./scripts/package.sh` (→ `dist/`); installing and updating: [docs/packaging.md](docs/packaging.md).
>
> Phase 5 — TV guide & playback reliability. XMLTV guide with a TV Guide
> screen and programme info in Live TV; bounded auto-reconnect, buffering presets, remembered
> track languages and richer stream information. See [docs/epg-playback.md](docs/epg-playback.md).
>
> Phase 4 — Premium UI/UX. A redesigned, native-feeling interface
> (dark and light) with its own icon and design system: cinematic Home and details,
> a three-panel Live TV with collapsible columns, compact search and library screens.
> See [docs/design-system.md](docs/design-system.md) and
> [docs/responsive-layout.md](docs/responsive-layout.md).
>
> Sign in to an Xtream Codes–compatible
> provider or import your own M3U/M3U8 playlist (URL or file). Watch live
> channels; browse movies and series in poster grids with details, seasons
> and episodes; resume where you stopped (Continue Watching); auto-play the
> next episode; keep favorites and history of everything; search the whole
> library. EPG is next on the [roadmap](ROADMAP.md). Details: [docs/vod.md](docs/vod.md).
> Streamly ships with no channels or subscriptions — only content you provide.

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
open "build/DerivedData/Build/Products/Debug/iptfy Player.app"

# End-to-end playback check (video frames displayed + audio buffers played)
"build/DerivedData/Build/Products/Debug/iptfy Player.app/Contents/MacOS/iptfy Player" \
  --playback-self-test --exit-after-self-test

# End-to-end playlist check, isolated in-memory library: import a synthetic M3U of
# public test streams → categories → search → play ch.1 → switch to ch.2 → favorite
"build/DerivedData/Build/Products/Debug/iptfy Player.app/Contents/MacOS/iptfy Player" \
  --playlist-self-test --exit-after-self-test

# End-to-end Xtream check against the local mock panel (127.0.0.1 only):
# sign-in errors → sync → category → play via /live/ URLs → switch → refresh
python3 -u scripts/http-integration/server.py   # prints a port; then:
"build/DerivedData/Build/Products/Debug/iptfy Player.app/Contents/MacOS/iptfy Player" \
  --xtream-self-test=<port> --exit-after-self-test

# End-to-end Movies & Series check against the same mock panel (real playback of a
# public VOD test stream): grid → sort → search → details → play → seek → pause →
# Continue Watching → resume → series seasons → episode ends → auto next episode
"build/DerivedData/Build/Products/Debug/iptfy Player.app/Contents/MacOS/iptfy Player" \
  --vod-self-test=<port> --exit-after-self-test

# Real HTTP against a local mock IPTV panel (HTTP 884, gzip, redirects,
# 200k-channel chunked playlist, connection test, Xtream API: 401/429/503,
# 10k live list); synthetic data only
./scripts/http-integration-check.sh

# Non-interactive verification (nothing takes over the screen)
./scripts/verify.sh --quick            # Debug build + targeted suites
./scripts/verify.sh                    # --full: Debug + Release, all unit/integration/perf tests, HTTP check
# Interactive: UI tests + the four playback self-tests (asks for confirmation first)
./scripts/verify.sh --ui
./scripts/playback-check.sh            # headless VLC check (no window, no sound)
./scripts/release-check.sh             # Release signatures + hidden launch (needs Config/Signing.local)
./scripts/package.sh                   # 1.0 packages: dist/iptfy Player.app, .dmg, .zip (docs/packaging.md)

# Visual check with a synthetic offline library (DEBUG builds only)
"build/DerivedData/Build/Products/Debug/iptfy Player.app/Contents/MacOS/iptfy Player" --showcase
# Screenshot tour: prints "STREAMLY_TOUR_PNG <name> <base64>" lines (see docs/responsive-layout.md)
"build/DerivedData/Build/Products/Debug/iptfy Player.app/Contents/MacOS/iptfy Player" \
  --showcase-tour=1280x780 --appearance=dark --showcase-windowserver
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
  - `PlaybackEngine` (protocol) → `VLCPlaybackEngine` (VLCKit): play/stop,
    tracks, mute. Switching streams tears the old one down first (one
    connection at a time). An AVPlayer engine can be added behind the protocol.
  - `SecureStore` (protocol) → `KeychainService`; `PlaylistSecretsStore` keeps
    **one Keychain item per playlist** (source URL, EPG URLs, AES key).
  - Playlists: `M3UParser` (+ HLS detection), `PlaylistTextDecoder`,
    `PlaylistDownloading` → `URLSessionPlaylistDownloader`,
    `PlaylistImporting` → `PlaylistImportService`.
  - `PlaylistDatabase`: bulk inserts, batch deletes and catalog loads on
    background `ModelContext`s (`@concurrent`, never on the main actor).
  - `ArtworkLoader`: posters, backdrops and logos — memory + disk cache (size set
    in Settings), ≤ 6 concurrent requests, coalescing, cancellation, downsampling,
    retry, corrupt-image detection, expiry; hashed file names, no cookies/credentials.
  - VOD: `VODDetailsCache` (on-demand details), `EpisodeNavigator` (seasons,
    specials, next/previous, what to play), `M3UContentClassifier`.
  - `AppSettings` (UserDefaults): appearance, startup screen, playback, cache.
  - Xtream (see [docs/xtream.md](docs/xtream.md)): `XtreamAPI` →
    `XtreamAPIClient`, `XtreamAuthenticating` → `XtreamAuthenticationService`,
    `XtreamSyncing` → `XtreamSyncService`; lenient models in `XtreamModels.swift`.
- **ViewModels** — `PlaylistLibrary` (playlists, imports, catalog, favorites,
  history and progress of every kind, Xtream accounts, VOD details/URLs),
  `LiveTVViewModel` (sections, debounced off-main search, channel switching),
  `PlayerViewModel` (live + on-demand: seek, rate, aspect), `VODPlaybackController`
  (movies/episodes, progress saving, next-episode countdown),
  `CatalogBrowserViewModel` (Movies/Series grids, paged from the store),
  `MovieDetailViewModel`, `SeriesDetailViewModel`, `HomeViewModel`,
  `GlobalSearchViewModel`, `PlaylistEditorViewModel`, `XtreamLoginViewModel`.
- **App** — `AppModel` (composition of the above), `AppNavigation`/`AppSection`
  (sidebar sections, per-section navigation paths), `PlayerKeyboardController`
  (single-key shortcuts, never while typing).
- **Models** — versioned SwiftData schema (`StreamlySchemaV1` → … → `V4`):
  `Playlist` (M3U URL, local file, direct stream or Xtream), `ChannelGroup`,
  `Channel`, `Favorite`, `PlaybackHistory`, since V3 `ContentCategory`,
  `Movie`, `Series`, `PlaybackProgress`; V4 adds kinds/artwork to favorites and
  history, series/season/episode fields and completion to progress, and sealed
  URLs for M3U movies. Current typealiases live in
  `StreamlyModels.swift`.
  Stream URLs are stored AES-GCM-encrypted (key in the Keychain); no secret is
  stored in plain text. See the header of `StreamlySchemaV2.swift` for the design.
- **AppEnvironment** is the composition root; `--ui-testing` /
  `--playlist-self-test` use an isolated store and in-memory secrets.

## Project structure

```
Streamly.xcodeproj              Xcode project (folders are synchronized groups:
                                new files in these folders are picked up automatically)
Streamly/
  App/                          StreamlyApp (+ menu commands), AppEnvironment, persistence,
                                launch options, playback & playlist self-tests
  Models/Schema/                Versioned SwiftData schemas + migration plan
  Models/                       TestStream catalog
  ViewModels/                   PlaylistLibrary (+Collections, +VOD), LiveTV, Player, VODPlaybackController,
                                CatalogBrowser, ContentDetail, Search/Home, PlaylistEditor
  Views/                        RootView (sidebar + sections + VOD overlay), PlayerScreen, VideoSurfaceView
  Views/LiveTV/                 Main sidebar, Live TV category column, channel list, logo view
  Views/Home/ Catalog/ Details/ Home shelves; Movies/Series grids; movie and series details
  Views/Player/                 Movie/episode player overlay
  Views/Library/ Search/        Continue Watching, Favorites, Recently Watched; global search
  Views/Settings/               Settings (General/Playback/Appearance/Storage/About)
  Views/DesignSystem/           Tokens/ (colors, type, spacing, motion) and Components/ (cards, buttons, states)
  App/Showcase/                 DEBUG-only synthetic library + screenshot tour (offline)
  Views/Playlists/              Playlists screen, add/edit sheet, onboarding
  Services/Playback/            PlaybackEngine protocol, VLCPlaybackEngine
  Services/Playlists/           M3U parser, decoder, downloader, import service, search folding
  Services/Persistence/         PlaylistDatabase (background SwiftData), legacy secrets migrator
  Services/Xtream/              Lenient decoding, Xtream models, API client + auth, sync service
  Services/Images/              ArtworkLoader (memory/disk cache, fetcher)
  Services/Concurrency/         AsyncSemaphore
  Services/VOD/                 VODDetailsCache, EpisodeNavigator
  Services/Settings/            AppSettings
  Services/Security/            SecureStore, KeychainService, PlaylistSecrets/cipher, Redactor
  Resources/                    Assets.xcassets
StreamlyTests/                  Unit tests (Swift Testing)
StreamlyUITests/                UI tests (XCTest / XCUITest)
Config/Streamly.entitlements    App Sandbox + outgoing network + user-selected files (read-only)
Packages/VLCKitBinary/          Local SwiftPM wrapper around VLCKit.xcframework
scripts/fetch-vlckit.sh         Download + verify VLCKit
scripts/verify.sh               --quick / --full (default) / --ui verification
```

## Using your Xtream Codes account

1. **Xtream Codes Login** on the welcome screen (or ⇧⌘N, or Playlists → Add).
2. Enter the server URL exactly as your provider gave it (port and path
   included, e.g. `http://line.example.com:8080`), your username and password.
   Pasting a full `get.php?username=…&password=…` link fills everything in.
3. **Test Connection** shows the account status without adding anything;
   **Add Playlist** signs in, then downloads the live, movie and series lists.
   Errors say whether the password was rejected, the account expired or is
   disabled, or the server couldn't be reached.
4. Playlists → select the account for **Account** details (exactly what the
   provider reports; "Not provided" otherwise), **Edit…** credentials,
   **Reconnect** (sign-in only) and **Refresh**.

Your username and password are stored in the Keychain only and sent only to
that server. http:// servers work but the form warns that credentials travel
unencrypted. Use only accounts you're authorized to use; Streamly respects the
provider's answers (expired, disabled, connection limits) and never works
around them.

## Using your playlist

1. Launch Streamly → **Import M3U URL** (or **Import Local M3U File**, or drop a
   file/link onto the window). ⌘N adds more playlists later.
2. Enter a name and the URL your provider gave you → **Import**. Progress is
   shown; you can cancel. The summary lists channels, groups, duplicates removed
   and invalid entries skipped.
3. Browse categories in the sidebar, search (names, numbers, categories,
   playlists — Arabic/French/English, accent- and case-insensitive), click a
   channel to play, double-click (or Return) for full screen.
4. Shortcuts: Space play/pause · ⌘↑/⌘↓ previous/next channel · ⌘. stop ·
   ⌃⌘M mute · ⌥⌘= / ⌥⌘- volume · ⌘D favorite · ⇧⌘F full-screen player ·
   ⌘F search · ⌘R refresh all · Esc leaves full screen.
5. **Playlists** (sidebar → Manage) to edit, refresh, enable/disable or delete.

Notes: both https:// and http:// playlist URLs work; for http the form warns
that the connection (and the credentials in the URL) isn't encrypted. Local
files keep a read-only security-scoped bookmark, so **Refresh** re-reads them
without asking again. If a URL turns out to be a single HLS stream (or a media
stream), it's added as one channel instead of being parsed as a catalog.

### When an import fails
The sheet shows a specific message (not just "import failed"), with **Retry**,
**Edit Source**, **Test Connection** and **Close** (which removes a playlist that
never imported, together with its Keychain item). **Technical Details** lists
what the server answered: status, selected headers, body type and a short
scrubbed excerpt of an error page, never a full URL or credential. **Copy
Details** / **Copy Report** produce text that's safe to send to a provider.
**Test Connection** (also in a playlist's context menu) checks the playlist URL
(first 64 KB only) and, for Xtream-style `get.php?username=…&password=…` URLs,
the provider's documented `player_api.php` account endpoint: sign-in, status,
expiry, connections and allowed output formats. A failed refresh keeps the
channels you already had.

**Xtream-style links** (`…/get.php?username=…&password=…&type=m3u_plus`)
entered in the M3U form are detected: by default Streamly imports them
through the provider's Xtream Codes API with the same server and account
(live TV, movies and series), which works even when the M3U download is
refused. Turn off "Use the Xtream Codes API" to download the M3U file
instead; if that fails, the error screen offers **Use Xtream API**. Editing a
failing M3U playlist with such a link switches it to the API as well.

**HTTP 884** isn't a standard HTTP status. IPTV panels use it to refuse the
M3U export (`get.php`), typically when playlist downloads are disabled for the
line, region or output format, often while the account and its API still
work. Streamly reports it as a failure and doesn't try to get around it (no
retries with other identities). Test Connection tells you whether the account
itself is active; if it is, the provider has to enable M3U access for your line
(or, for a disallowed `output=`, use one of the formats it lists).

### Manual check with your own playlist
Import (URL or file) → summary counts look right → categories in the sidebar
match your provider's groups → search a few names/numbers (incl. Arabic) →
play a channel (video + audio) → ⌘↓/⌘↑ to switch → a dead channel shows an error
with Retry → favorite one, quit, relaunch: it's still there. Your URL stays in
the Keychain; the app only ever displays the server name.

## Security & signing

- App Sandbox enabled; only outgoing network connections, user-selected
  read-only files and app-scoped bookmarks to them are allowed. Hardened
  Runtime is enabled.
- App Transport Security allows plain http (IPTV providers commonly use it);
  https certificate validation is unchanged.
- Playlist URLs, EPG URLs, Xtream server/username/password and the
  per-playlist encryption key live in the Keychain (one item per playlist);
  M3U stream URLs are stored AES-GCM-encrypted, Xtream stream URLs aren't
  stored at all (built at play time). Deleting a playlist removes its item.
  Logs, error messages and UI only ever show a redacted `scheme://host`.
- UI tests and self-tests run against an isolated store with in-memory
  secrets; they never read or write your library or Keychain.
- Signed "to run locally" (ad-hoc). No Apple Developer account is required for
  personal use. See ROADMAP for notarization if you ever distribute it.

## Test streams

Used only for development:
- Apple BipBop HLS example (`devstreaming-cdn.apple.com`), published by Apple for developers.
- Big Buck Bunny HLS (`test-streams.mux.dev`), Mux's public test stream; film © Blender Foundation, CC-BY.
