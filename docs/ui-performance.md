# UI performance (Phase 4)

All numbers below were measured on the development Mac (MacBook Pro, Apple silicon) on
2026-12-11. They are single runs, so expect a few milliseconds of variation. Nothing here is
estimated.

## Data-path timings vs Phase 3

Source: the `PERF` lines of `VODPerformanceTests`, `XtreamPerformanceTests` and
`LargePlaylistTests` (Debug build, in-memory store, 10k live / 50k movies / 20k series).

```bash
xcodebuild test … -only-testing:StreamlyTests/MemoryHeavySuites/VODPerformanceTests \
  -only-testing:StreamlyTests/MemoryHeavySuites/XtreamPerformanceTests \
  -only-testing:StreamlyTests/MemoryHeavySuites/LargePlaylistTests
```

| Operation | Phase 3 | Phase 4 |
|---|---|---|
| Movies grid, first page (120 of 50,000) | 17–18 ms | 20 ms |
| Next 10 pages (→ 1,320 cards) | 100–110 ms | 116 ms |
| Sort first page A–Z / Z–A / Recently Added / Rating | 35 / 66 / 18 / 20 ms | 36 / 69 / 18 / 21 ms |
| Category filter (12,500) | 18–19 ms | 20 ms |
| In-grid movie search over 50,000 | 37–38 ms | 39 ms |
| Series grid, first page | 10–12 ms | 10 ms |
| Global search (4 queries) | 33–61 ms | 37–60 ms |
| Favorite toggle (2,000 favorites) | ~0.6 ms | ~0.66 ms (2,000 in 1.33 s) |
| Record a playback (history of 500) | ~5 ms | ~5.2 ms (600 in 3.14 s) |
| Save a progress position | ~3 ms | ~3.2 ms |
| Reload favorites + history + Continue Watching | 49–54 ms | 52 ms |
| Home shelves (2,000 favorites, 1,000 in progress) | 15 ms | 15 ms |

The redesign didn't change the persistence, paging or search code. The differences are
within run-to-run noise. Home now picks a hero with at most one cached details request,
and only when the inputs change (see `HomeViewModel.loadFeatured`).

## Running-app CPU and memory

Phase 6 (2026-12-15), team-signed Release build, same method:

| Scenario | CPU avg / max | Memory |
|---|---|---|
| Idle on welcome screen, empty library (`--ui-testing`) | 0.2% / 1.0% | 61 MB (peak 62) |
| Live playback, public HLS test stream (`--playlist-self-test`) | 11.5% / 15.3% | 151 MB (peak 164) |

Phase 4 baseline:

Sampled with `top -pid <pid> -s 2` (15 samples = 30 s, after a warm-up) by a small script.
`%CPU` is relative to one core.

| Scenario | Build | CPU avg / max | Memory |
|---|---|---|---|
| Idle on Home, showcase library (35 channels, 38 VOD titles) | Debug | 0.1% / 0.7% | 111 MB (peak 132) |
| Idle on welcome screen, empty library | Release* | 0.1% / 0.7% | 67 MB |
| Live playback, real VLCKit, public HLS test stream (`--playlist-self-test`) | Debug | 11.2% / 17.7% | 82 MB (peak 98) |
| Live playback, same | Release* | 12.8% / 17.2% | 157 MB |
| Screen tour: every screen incl. Movies/Series grids, details, player, at 1280×780 and 1920×1080 | Debug | 65% / 137% | 266 MB end, 430 MB peak |

\* A scratch copy of the Release app, re-signed ad hoc without the hardened-runtime flag,
because the Release build itself can't launch locally (see Known limitations).

The screen tour isn't a pure browsing measurement. Every screen is also rendered to a PNG,
base64-encoded and printed, which accounts for much of the CPU and the peak memory. A
browsing-only number with a large real catalog still has to come from Instruments, with the
owner's library (not done).

Idle CPU stays near zero: nothing polls or animates continuously while idle. The
now-playing waveform runs only on the playing row and stops with Reduce Motion.

## Artwork cache disk use

- Showcase run (all screens, two window sizes): 3.9–7.8 MB per run in its own temporary
  folder. Earlier runs' folders are now deleted at the next showcase launch.
- The owner's real cache (sizes only, no file names): `Caches/Artwork` 11 MB,
  `Caches/ChannelLogos` 1.2 MB. The limit is set in Settings ▸ Storage (default unchanged).

## Not measured

- Instruments traces (Time Profiler, SwiftUI, Animation Hitches) of scrolling and resizing.
  These need an interactive session; the numbers above come from `top` and the PERF tests.
- Memory with the owner's large real catalog. Automated tests use synthetic data only.

## Known limitations found while measuring

- **The Release build doesn't launch from the build folder on this Mac.** It is ad-hoc
  signed with Hardened Runtime, and dyld refuses to map the embedded VLCKit framework
  ("different Team IDs"). The signing settings are unchanged in Phase 4, so this predates the redesign. Debug works
  because its main binary isn't signed with the runtime flag. Fixes, either:
  - sign with an Apple Development / Developer ID identity (the app and framework then
    share a team; none is installed now), or
  - add `com.apple.security.cs.disable-library-validation`. This weakens a protection,
    so it needs the owner's decision.
