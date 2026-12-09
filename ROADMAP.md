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

## Phase 2 — Player experience
- Seek (VOD), aspect ratio/crop, last-channel toggle, on-screen overlay controls in full screen
- Auto-reconnect for live streams with backoff
- Picture-in-Picture / floating window
- Evaluate `AVPlayerEngine` as a secondary engine for HLS where it performs better

## Phase 3 — Xtream Codes & EPG
- Xtream API client (`URLSession`, async/await): live, VOD, series categories
- XMLTV EPG download, parsing and caching; now/next in channel list; guide grid
- Background refresh of playlists and EPG

## Phase 4 — Library & polish
- Resume positions for VOD; favorites ordering/folders
- Settings window (buffering, default engine, user agent, theme)
- Accessibility, localization (String Catalog), app icon

## Phase 5 — Hardening & distribution (optional)
- Performance profiling with Instruments on large playlists (10k+ channels)
- Crash/log collection via `OSLog`
- Developer ID signing + notarization if the app is ever shared outside this Mac
- Re-evaluate VLCKit 4.x (official SPM) once it ships a stable release
