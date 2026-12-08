# Streamly Roadmap

## Phase 0 — Environment & foundation ✅
- Xcode 27.2, Swift 6.4.2, macOS 27.2 SDK verified on Apple Silicon
- Xcode project (app, unit tests, UI tests), macOS 14 target, Sandbox + Hardened Runtime
- VLCKit 3.7.3 integrated through a local SwiftPM binary package
- MVVM + Services skeleton: PlaybackEngine/VLCPlaybackEngine, KeychainService, SwiftData `Playlist`
- Playback proof of concept with public HLS test streams + automated self-test
- Docs, git repository

## Phase 1 — Playlists (next)
- Add/edit/delete playlists (M3U URL, local M3U file) stored with SwiftData
- M3U/M3U8 parser service (`#EXTINF`, `tvg-id`, `tvg-logo`, `group-title`) with unit tests on fixture files
- `Channel` and `ChannelGroup` models; import as a background task (`ModelActor`)
- Optional credentials per playlist stored in the Keychain
- Sidebar: playlists → groups → channels; search

## Phase 2 — Player experience
- Full player controls: seek (VOD), audio/subtitle track selection, aspect ratio, full screen
- Keyboard shortcuts, channel up/down, last-channel toggle
- Error handling & auto-reconnect for live streams; buffering indicator
- Picture-in-Picture / floating window
- Evaluate `AVPlayerEngine` as a secondary engine for HLS where it performs better

## Phase 3 — Xtream Codes & EPG
- Xtream API client (`URLSession`, async/await): live, VOD, series categories
- XMLTV EPG download, parsing and caching; now/next in channel list; guide grid
- Background refresh of playlists and EPG

## Phase 4 — Library & polish
- Favorites, recently watched, resume positions for VOD
- Channel logos with an image cache
- Settings window (buffering, default engine, user agent, theme)
- Accessibility, localization (String Catalog), app icon

## Phase 5 — Hardening & distribution (optional)
- Performance profiling with Instruments on large playlists (10k+ channels)
- Crash/log collection via `OSLog`
- Developer ID signing + notarization if the app is ever shared outside this Mac
- Re-evaluate VLCKit 4.x (official SPM) once it ships a stable release
