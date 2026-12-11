# UI/UX audit (Phase 4)

This audit was made before the redesign, from the Phase 3 app (`73ceb70`) running the
synthetic **showcase** library (`--showcase`, see [design-system.md](design-system.md#visual-testing)):
35 channels in 8 categories, 28 movies, 10 series with seasons and specials, favorites,
history and progress. No real provider, credentials or viewing history was used.
Screenshots: [`docs/screenshots/before/`](screenshots/before) (1280 × 780 pt window).

Capture note: `--showcase-tour` renders the window with `cacheDisplay`, which cannot render
the native sidebar *material* (it shows as flat black or white in the "before" images). The
real app shows the translucent sidebar there; this is a capture artifact, not a bug.

## Reference points

These are the patterns we took from each reference. No branding, assets or complete layouts
were copied.

| Reference | Used for |
|---|---|
| Apple TV (macOS) | Cinematic hero with backdrop, horizontal shelves, restrained typography, details pages that lead with the backdrop |
| Infuse | Library organization: poster grids with adjustable size, progress on posters, "Up Next" episode emphasis |
| IINA | Player: video first, floating auto-hiding control bar, compact track/speed menus, native fullscreen |
| Plex | Continue Watching and "On Deck" ordering, remaining-time labels |
| IBO Player, Hot Player, Smarters Pro | IPTV navigation: category → channel → player columns, channel numbers, quick favorites, account status |
| macOS HIG | Sidebars (source list, ~200–240 pt), toolbars with contextual items, standard controls, Settings tabs, accessibility, Reduce Motion |

## Findings by screen

Each finding has a severity: **H** (hurts use or looks broken), **M** (clearly unpolished)
or **L** (detail).

### Global
- **H** The toolbar is identical everywhere (Search, Add Playlist, Refresh All), even on
  Settings and details pages. On Settings, the inline `TabView` puts a tab picker in the
  toolbar, and the selected tab label renders white on white ("General" is invisible).
- **M** Titles are duplicated: the toolbar says "Movies" or "Playlists" and the page repeats it
  as a large heading right below.
- **M** There is no design system beyond a few constants (`Theme`). Colors are system
  defaults; card corner radii and spacing vary (8, 10, 14, 16 pt…).
- **M** There is no brand identity: the app icon is empty (the asset catalog has no images),
  and there is no brand mark in the sidebar, onboarding or About.
- **M** The minimum window size is 980 × 620, so the 960 × 600 target can't be reached.
- **L** The sidebar has no section label for the first group, so it reads as Library, Manage
  and an unlabeled group. The developer streams are always visible in Debug builds.

### Home
- **H** There is no featured content. A large "Good Afternoon" greeting and a counts line take
  the top quarter of the screen.
- **M** Live TV cards put logos in 16:9 cards, with a "★ Favorite" label on every card
  (redundant: the shelf is favorites plus recents).
- **M** Recently Watched and Continue Watching crop 2:3 posters into 16:9, so poster titles are
  cut ("THE LANTERN…"). Backdrops, when available, should be used instead.
- **L** "Your Playlists" cards at the bottom duplicate the Playlists screen.

### Live TV
- **M** The category and channel columns have fixed widths (220 + 320 pt) and can't be hidden
  individually, so at 960 pt the video gets ~380 pt.
- **M** The player bar mixes controls with technical data (the resolution "1920×1080" is always
  shown) and has a separate Stop button that duplicates pause.
- **L** The "now playing" indicator is an animated speaker symbol that never stops animating.
  It should respect Reduce Motion.

### Movies / Series grid
- **M** Every poster has a 1 pt border plus a 2 pt accent border and a scale effect on hover:
  heavy for a grid.
- **M** The in-page title ("Movies 28 movies") duplicates the toolbar.
- **M** Poster size isn't adjustable, and the grid can't be denser on large displays.
- **L** The category column is a fixed 220 pt.

### Movie / series details
- **M** The primary action ("Play", "Continue S1 · E3") is a gray bordered button. The
  primary/secondary distinction is weak.
- **M** The description runs the full width (lines of 150+ characters at 1440 pt and up).
- **L** "Released 2022" repeats the year badge right above it.
- **L** Episode rows repeat the series plot when the provider has no episode plot. There is no
  "Up Next" highlight for the episode to resume.

### Player
- Good base: black background, top bar with Back and title, timeline, auto-hide.
- **L** The Back button pill and the fullscreen button in the top bar duplicate the fullscreen
  button in the bottom bar.

### Continue Watching / Favorites / Recently Watched
- **M** These are built from the same 16:9 cards as Home, so poster art is cropped. There's no
  sort in Favorites, and the Recently Watched actions are hidden in context menus.

### Search
- **L** It is already compact and grouped. Result rows need hover and selection states, and the
  empty state should suggest what can be searched.

### Playlists
- **H** The account panel is pinned to the bottom half of the window. With one playlist,
  ~45% of the screen is empty, and at 780 pt height the account action buttons are clipped.
- **M** The enable switch has no visible label. "Remaining 26685 days" is shown for accounts
  that never expire in practice.
- **M** The page title "Playlists" repeats the toolbar title. A second "Add" button repeats the
  toolbar's Add.

### Onboarding
- **M** It's functional but generic: a TV symbol, three full-width gray buttons, a drop zone,
  and no brand. The description line runs too wide at 1280 pt.

### Settings
- **H** In the inline version, the selected tab label is invisible (see Global).
- **M** There is no Appearance tab: poster size and Reduce Motion aren't available. The
  appearance picker sits in General.

### Accessibility
- **M** Selected states mostly rely on color (accent border on cards).
- **L** Some icon-only buttons have no tooltip (player track menus have one; channel
  row stars have one; the toolbar Add menu has one).
- **L** The animated "now playing" symbol and the poster scale animation ignore Reduce Motion.

## Redesign plan

1. **Design system**
   - Semantic tokens (`AppColors`, `AppTypography`, `AppSpacing`, `AppRadius`, `AppMotion`) with
     dark and light values.
   - Components rebuilt on the tokens: cards, shelves, section headers, buttons, states, search
     field.
   - `Theme` stays as a thin compatibility layer.
2. **Brand**
   - Original "stream" mark: three rounded bars of decreasing length forming a play shape.
   - Generated app icon in all sizes; brand mark in the sidebar, onboarding and About.
3. **Window, sidebar and toolbar**
   - Opaque token-colored sidebar with Discover / Library / Manage sections.
   - Contextual toolbar items per screen, with no duplicated page titles.
   - Minimum window size 900 × 580.
4. **Home:** hero from a real library item with a backdrop (Continue Watching first, then
   Recently Added), then shelves with proper aspect ratios.
5. **Live TV**
   - Collapsible category and channel columns (toolbar toggles).
   - Compact channel rows.
   - Cleaner player bar, with diagnostics moved to a popover.
6. **Grids**
   - Borderless posters with a subtle hover lift.
   - Adjustable poster size (Small / Medium / Large), shared by the toolbar and Settings.
7. **Details**
   - Accent primary button and a text width limit.
   - Duplicate metadata removed.
   - "Up Next" episode highlight.
8. **Library screens**
   - Posters for movies and series, landscape art only where it exists.
   - Visible actions; sort in Favorites.
9. **Playlists:** card list plus a scrollable detail panel, a labeled Enable switch, and
   buttons that wrap at narrow widths.
10. **Onboarding:** branded welcome with three option cards and a drop zone.
11. **Settings:** native tabs (General, Playback, Appearance, Storage, About). The inline
    version uses an in-page segmented control.
12. **States:** shared Empty, Error and Loading views.
13. **Motion and accessibility**
    - Every animation goes through `AppMotion` and respects Reduce Motion.
    - Selection uses shape and weight, not only color.

Results, with after screenshots, are in [design-system.md](design-system.md),
[responsive-layout.md](responsive-layout.md) and [ui-performance.md](ui-performance.md).

## Outcome

Every H and M finding above was addressed. Selected states now also change shape or
weight: thicker borders, filled season chips, bold labels, and "On/Off" text next to
switches. Of the L items, the player's top-bar fullscreen button is still duplicated in
the bottom bar, on purpose (it's reachable from either edge). Remaining work is listed
under Phase 4 follow-ups in [ROADMAP.md](../ROADMAP.md).

| Before | After |
|---|---|
| ![](screenshots/before/home-dark.jpg) | ![](screenshots/after/home-dark.jpg) |
| ![](screenshots/before/movie-dark.jpg) | ![](screenshots/after/movie-dark.jpg) |
| ![](screenshots/before/show-dark.jpg) | ![](screenshots/after/show-dark.jpg) |
| ![](screenshots/before/movies-light.jpg) | ![](screenshots/after/movies-light.jpg) |
| ![](screenshots/before/playlists-light.jpg) | ![](screenshots/after/playlists-light.jpg) |
| ![](screenshots/before/onboarding-dark.jpg) | ![](screenshots/after/onboarding-dark.jpg) |
| ![](screenshots/before/settings-dark.jpg) | ![](screenshots/after/settings-dark.jpg) |
| ![](screenshots/before/search-dark.jpg) | ![](screenshots/after/search-dark.jpg) |

All screenshots use the synthetic showcase library (`showcase.invalid`, locally drawn
artwork). None contain real credentials, provider URLs or viewing history. The
`docs/screenshots/after/` folder also holds both appearances of every screen, plus
960×600 and 2560×1440 samples.
