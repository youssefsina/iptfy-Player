# Streamly design system (Phase 4)

Everything visual goes through semantic tokens in `Streamly/Views/DesignSystem/`.
Screens never hard-code colors, font sizes, spacing or radii. Unit tests in
`StreamlyTests/DesignSystemTests.swift` guard the tokens: scale, ordering, contrast,
motion budget and grid adaptation.

```text
Views/DesignSystem/
├── Tokens/
│   ├── AppColors.swift      semantic dynamic colors (dark/light)
│   ├── AppTypography.swift  type styles (SF system font)
│   ├── AppSpacing.swift     AppSpacing, AppRadius, AppLayout
│   └── AppMotion.swift      durations, reduce-motion helpers, environment key
└── Components/
    ├── MediaCards.swift     ArtworkImage, PosterCard, LandscapeCard, ChannelTile,
    │                        Shelf, SectionHeader, PosterGrid, MetadataBadge,
    │                        WatchProgressBar, CardBadges (+ legacy `Theme` shim)
    ├── Buttons.swift        PrimaryButtonStyle, SecondaryButtonStyle,
    │                        CircleIconButtonStyle, .hoverHighlight()
    ├── SearchField.swift    rounded field, clear button, Escape handling
    ├── States.swift         EmptyStateView, ErrorStateView, LoadingStateView,
    │                        SkeletonPosterGrid, SheetHeader
    └── BrandMark.swift      BrandMarkShape, BrandMark, BrandLockup
```

Components that are specific to one screen stay next to that screen, for example
`ChannelRow` (LiveTV), `EpisodeRow`/`SeasonChip` (Details), `LibraryFilterBar` (Library),
`PlaylistRow` (Playlists) and `PlaybackDiagnosticsView` (Player). They are still built only
from tokens. We did not create a wrapper per component when a native control does the job,
for example `Picker(.segmented)`, `Toggle(.switch)`, `Menu` and `Form(.grouped)`.

## Color

Dark is the primary direction. Light mirrors the same hierarchy. Values are resolved per
appearance through `NSColor(name:dynamicProvider:)`, so dark, light and "System" all work
without extra code.

| Token | Dark | Light | Use |
|---|---|---|---|
| `background` | `#101114` | `#F5F5F7` | window / page |
| `sidebar` | `#17181C` | `#EBEBEF` | sidebar, category columns |
| `surface` | `#1E2025` | `#FFFFFF` | cards, rows, panels |
| `elevated` | `#272930` | `#FFFFFF` | hover, popovers |
| `placeholder` | `#24262C` | `#E3E3E8` | artwork not loaded |
| `textPrimary` | `#F5F5F7` | `#1C1C1F` | titles, body |
| `textSecondary` | `#A0A2AA` | `#5E6068` | descriptions |
| `textTertiary` | `#6E7079` | `#8E9098` | counts, timestamps |
| `border` | `#2C2E35` | `#DCDCE2` | hairlines |
| `accent` | `#5F62F0` | `#5155E0` | primary actions, selection, progress |
| `favorite` / `live` / `warning` / `danger` / `positive` | | | status colors |

**Accent.** The suggested `#6366F1` gave white button labels only 4.47:1 contrast. The
contrast test caught it, so dark uses `#5F62F0` (4.68:1). Light uses `#5155E0` (5.6:1). The
asset-catalog `AccentColor` uses the same pair, so system controls (switches, selection) match.

**Contrast, checked by tests.** Primary text is at least 7:1 and secondary text at least
4.5:1 on every surface, in both appearances. Text placed on artwork always sits on a dark
scrim: the Home hero forces a dark color scheme for its text, and details pages fade the
backdrop into the page.

## Typography

SF (system font) only. The scale is compact on purpose, close to macOS defaults.

| Style | Size / weight | Use |
|---|---|---|
| `hero` | 34 bold | Home hero, details title |
| `pageTitle` | 26 bold | onboarding |
| `sectionTitle` | 17 semibold | shelves, "Episodes" |
| `panelTitle` | 15 semibold | panels, sheets, column headers |
| `synopsis` | 14 | descriptions (line spacing 3, max 720 pt wide) |
| `body` / `bodyEmphasized` | 13 / 13 semibold | rows, forms |
| `mediaTitle` | 13 medium | card titles |
| `secondary` | 12 | secondary lines |
| `metadata` | 11 medium | year, counts, timestamps |
| `badge` | 10 bold | LIVE, WATCHING, UP NEXT |
| `playerTitle`, `timecode` | 15 semibold, 12 mono digits | player overlays |

## Spacing, radii, layout

- **Spacing:** 4, 8, 12, 16, 20, 24, 32, 40, 48 (`xxs` … `huge`). The page margin is 24.
  `pageMargin(for:)` narrows it to 16 below 760 pt and widens it to 32 above 1400 pt.
- **Radii** (continuous corners): badge 5, control 8, poster 8, card 10, panel 12, dialog 14,
  video 0.
- **Layout:**
  - Posters are 2:3.
  - Poster sizes are Small 124 / Medium 150 / Large 184 pt minimum (columns grow up to
    1.35×). Users choose the size in Settings ▸ Appearance or from the grid toolbar.
  - Sidebar 200–280 pt (ideal 220).
  - Live columns: categories 180/210, channels 260/300.
  - Minimum window 900×580.
  - Content stops growing at 2000 pt.

Shadows appear only on posters in details and on hover lift. Cards use a 0.5 pt hairline,
not heavy borders.

## Motion

Durations: `hover` 140 ms, `standard` 200 ms, `fade` 180 ms, `emphasized` spring 250 ms. All
fall within the 120–250 ms budget, which a test enforces.

`\.streamlyReduceMotion` combines the system Reduce Motion setting with Settings ▸
Appearance ▸ Reduce motion. With either one on:
- hover zoom, column slide transitions and the poster fade are turned off;
- the now-playing waveform stops animating;
- the star change becomes instant.

Nothing animates on list updates, and no animation touches the video surface.

## Branding

The mark is a rounded play triangle cut into five horizontal "stream" bands, on an indigo
squircle (#7A7DF7 → #4F46E5 → #1E1B4B). `scripts/brand/make-icon.swift` draws it with
CoreGraphics and writes every AppIcon size (16–1024 px) plus `docs/screenshots/app-icon.png`:

```bash
swift scripts/brand/make-icon.swift Streamly/Resources/Assets.xcassets/AppIcon.appiconset
```

In the app, `BrandMark` and `BrandLockup` draw the same mark as a SwiftUI shape. It appears
in the sidebar header and on the welcome screen, and Settings ▸ About shows the app icon.

## States

- **`LoadingStateView`:** spinner and caption, for short waits. **`SkeletonPosterGrid`:**
  grid placeholders while the first page loads.
- **`EmptyStateView`:** symbol, title, explanation and optional actions, for example
  "No Favorites" or "No Results for '…'".
- **`ErrorStateView`:** title, sanitized message, optional details and actions such as
  Try Again or Playlists.

Each screen keeps its existing specific messages (Xtream account versus network errors,
expired accounts, HTTP status mapping). These views only present them. Messages come from
`Redactor`-sanitized sources and never contain URLs or credentials.

## Visual testing fixtures (DEBUG only)

`--showcase` runs an isolated store with an in-process Xtream panel on `showcase.invalid`
(`App/Showcase/`):

- 35 channels with locally drawn logos;
- 28 movies and 10 series, with seasons, specials, Arabic and French titles;
- favorites, history and progress.

Artwork is rendered locally by `ShowcaseArtworkFetcher`, and a still-frame engine stands in
for VLC. Nothing touches the network.

`--showcase-tour=quick|full|WxH-WxH` captures every screen and prints
`STREAMLY_TOUR_PNG <name> <base64>` lines (the app is sandboxed). Options:
- `--appearance=dark|light`
- `--showcase-screens=home-live-…` (a set of screen names)
- `--showcase-windowserver` (real composited pixels; needs the window to fit on screen)
- `--showcase-empty` (onboarding)

All values are single tokens.
