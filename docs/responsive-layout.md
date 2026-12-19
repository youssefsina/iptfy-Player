# Responsive layout (Phase 4)

Streamly adapts to the window with adaptive layout, not fixed page sizes. The minimum
window is 900×580 pt. Content stops stretching where long lines or huge cards would hurt
readability.

## Rules per screen

| Screen | Behavior |
|---|---|
| Sidebar | Native `NavigationSplitView` column, 200–280 pt (ideal 220), collapsible (toolbar button) |
| Home | Full-width hero (440 pt tall, text column ≤ 620 pt); horizontal shelves scroll; shelves use the poster size setting |
| Live TV | Categories 180/210 pt, channels 280/300 pt (narrow/wide, switching at 1000 pt). Below 820 pt the categories collapse on their own (the toolbar can still show them for the session) so the player keeps ≥ 320 pt. The player bar has three layouts: full (≥ 600 pt), medium (no volume slider), compact (stop hidden; favorite and tracks move into a "More" menu). Mute, info and full screen always stay. |
| Movies / Series | Category column can be hidden; poster columns come from the measured width (`PosterGrid.count`), ≥ 2 columns, each 1–1.35× the poster size (Small 124, Medium 150, Large 184 pt) |
| Details | Backdrop 440 pt; poster shown only when the header fits ≥ 700 pt (`ViewThatFits`); synopsis ≤ 720 pt wide; season chips scroll horizontally |
| Library | Continue Watching cards 250–320 pt; Favorites uses the poster grid; Recently Watched is a list |
| Search | Field ≤ 720 pt; channel results 240–340 pt cells; posters use the poster grid |
| Playlists | Side by side (list + account panel) from 820 pt, stacked below that; account actions sit at the top of the panel, so they stay visible |
| Settings | Inline: segmented tabs and a form ≤ 720 pt; ⌘, window: 560×470 with toolbar tabs |
| Player (VOD) | Video aspect-fit on black; overlays fade; controls in one row at any width |

## Verification

A DEBUG screenshot tour renders every major screen at each test viewport in dark and light,
with a synthetic offline library (`--showcase`, host `showcase.invalid`, locally drawn
artwork):

```bash
APP="build/DerivedData/Build/Products/Debug/iptfy Player.app/Contents/MacOS/iptfy Player"
"$APP" --showcase-tour=full --appearance=dark --showcase-windowserver | \
  python3 -c 'decode the STREAMLY_TOUR_PNG <name> <base64> lines into files'
```

The tour covers 18 screens (TV Guide added in Phase 6, fed by a synthetic showcase XMLTV) ×
7 sizes × 2 appearances, plus onboarding. Last full run: 2026-12-11. Phase 6 run (2026-12-12):
960×600, 1440×900, 1728×1117 and 2560×1440 in dark and light, 144 captures, no layout
problems found; the TV Guide fits from 960×600 (2 h span) to 2560×1440.

| Viewport (pt) | Result |
|---|---|
| 960×600 | OK after fixes: Live TV collapses categories; player bar compact; Movies 2 columns; Playlists stacked with actions visible |
| 1100×700 | OK; Live player bar in compact layout with "More" |
| 1280×780 | OK (reference size for docs/screenshots/after) |
| 1440×900 | OK |
| 1728×1117 | Layout OK; captured with the fallback renderer (see limitation) |
| 1920×1080 | Layout OK; fallback renderer |
| 2560×1440 | Layout OK after making Home full-width; fallback renderer |

`PremiumUITests.testCompactWindowKeepsControlsReachable` launches at 960×600
(`--window-size=960x600`) and asserts that the grid toolbar, sort, search, category toggle
and the playlist account actions are hittable.

### Problems found by the tour and fixed

- The Live player bar wrapped the resolution label one character per line at narrow
  widths. Resolution now lives in the stream-information popover.
- At 960×600 the Live columns left the player about 400 pt wide, which truncated the title
  and pushed mute and full screen off the bar. Fixed by auto-collapsing categories and
  adding the three bar layouts.
- Home content stopped at 2000 pt and left an empty band on 2560-pt windows. The hero and
  shelves now span the full width.
- The playlist account actions were below the fold at 960×600. They moved to the top of
  the panel.
- Fixture posters broke words mid-word ("CARTOGRAPHE / RS"). The fixture now shrinks its
  font to fit the longest word.

### Capture limitation

`--showcase-windowserver` uses the window server's composited pixels. It needs the window
to fit on screen; the development Mac's display is smaller than 1728×1117 logical points.
Larger sizes fall back to `NSView.cacheDisplay`, which can't render vibrancy (sidebar text),
blur, or video layers. In those captures the sidebar looks empty and the blurred
backgrounds of Continue Watching cards look sharp. These are capture artifacts, not layout
bugs. Check those sizes visually on a larger display.

## Full screen

Live TV full screen hides the category and channel columns and keeps the single video
view; the VOD player is an overlay over the same window. The proven playback lifecycle is
unchanged: one engine and one hosted video view.

`FullscreenPolicy` (unit tested) decides every request, and `RootView` applies it to the
app's main window (never `NSApp.keyWindow`, which can be the stream-information panel, the
full-screen toolbar window or nil in the background):

- Leaving Live TV full screen only takes the window out of full screen if entering put it
  there, so an app that was already full screen stays full screen.
- Requests during the window's full-screen animation are ignored (AppKit drops them, which
  used to leave the hidden columns and the window out of sync).
- The window leaving full screen by any route (green button, ⌃⌘F, Mission Control) ends
  Live TV full screen and restores the sidebar as it was.

`--showcase-tour=1280x780 --showcase-screens=fullscreen --showcase-windowserver` (DEBUG,
opens a window and changes Spaces: owner's permission) walks every enter/exit route and
prints `STREAMLY_FS` lines with the window, sidebar and column state after each step.
