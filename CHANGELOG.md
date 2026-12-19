# Changelog

Versions of iptfy Player for macOS. Dates are build dates; the app is signed for personal use
and not yet notarized or publicly distributed (see [docs/packaging.md](docs/packaging.md)).

## 1.0.3 — 2026-12-19 (build 4)

### Fixed
- **Leaving Live TV full screen.** Exiting with Esc, F, the bar button or the window's green
  button, or switching to another section while full screen, could leave the window and the
  hidden channel columns out of step, so the app came back without its sidebar or columns.
  Full screen now always acts on the main window, and leaving it restores the columns and
  sidebar exactly as they were.
- **An app that was already full screen stays full screen** when you leave Live TV full screen,
  instead of dropping back to a window.
- **Repeated presses during the full-screen animation** are ignored instead of desynchronizing
  the layout.
- **TV Guide day title.** Just after midnight the guide said "Yesterday" while showing today, and
  titles for days two or more ahead were counted from the wrong day.

### Internal
- `FullscreenPolicy` decides every full-screen request; 7 new tests cover it, plus 2 for the
  guide's day titles.
- A hidden, Debug-only full-screen reproduction in the showcase (`--showcase-screens=fullscreen`).

## 1.0.2 — 2026-12-15 (build 3)

### Fixed
- **Dropped live streams reconnect.** When a server closed the connection, libVLC reported
  "paused" and the channel sat paused. An unrequested pause now counts as the end of the stream,
  so the bounded reconnect (1, 2, 4, 8, 15 s) runs; a long outage ends in a clear failure after
  5 attempts.

### Internal
- `scripts/stress-check.sh`: headless format, track, switching, memory and outage checks.

### Known limitation
- libVLC reports no duration for MPEG-TS movies over HTTP, so `.ts` movies have no seek bar.

## 1.0.1 — 2026-12-15 (build 2)

### Fixed
- **No black screen on refused streams.** A stream refused with an HTML page or junk data
  (typical of expired accounts) showed as playing. Playback now counts only after decoded media;
  otherwise "Playback Failed" appears with an explanation within 8 seconds.
- The previous movie's last picture no longer stays visible behind a new or failing stream.
- Playback failures name the provider's account problem (expired or inactive) when it is known.

### Internal
- Headless regression check for refused and broken streams.

## 1.0.0 — 2026-12-15 (build 1)

First release.

- Sign in to an Xtream Codes–compatible account, or import an M3U/M3U8 playlist from a link or
  a file. Credentials stay in the macOS Keychain.
- Live TV with categories, channel list and player; movies and series in poster grids with
  details, seasons and episodes.
- TV Guide from the provider's XMLTV guide, with what's on now and next in Live TV.
- Continue Watching, next-episode autoplay, favorites, history and library-wide search.
- Light and dark appearance, poster sizes, Reduce Motion, buffering presets, remembered audio
  and subtitle languages, stream information.
- Signed Release build (Hardened Runtime, App Sandbox), DMG and ZIP packages with checksums.
