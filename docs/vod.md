# Movies, Series & Video on Demand (Phase 3)

How Streamly browses and plays movies and series, remembers where you
stopped, and keeps provider data, credentials and artwork safe.

## Navigation

`AppSection` (App/AppNavigation.swift) lists the main window's sections:

| Group      | Sections                                              |
|------------|-------------------------------------------------------|
| Main       | Home, Live TV, Movies, Series, Search                 |
| Library    | Continue Watching, Favorites, Recently Watched        |
| Manage     | Playlists, Settings                                   |
| Developer  | public test streams (Debug builds or `--developer`)   |

- `AppNavigation` keeps the selected section and one `NavigationStack` path
  per section, so going back to Movies returns to the same details screen.
- The selection is saved (`AppSettings.lastSection`). Settings → General →
  Open at Launch picks Home, Live TV, Movies, Series or the last section used.
- Live TV keeps its Phase 1/2 layout with its own category column
  (All / Favorites / Recently Watched / playlist groups), then the channel
  list and the player.

## Catalog browsing

`CatalogBrowserViewModel` drives both the Movies and the Series screens
(`Views/Catalog/CatalogBrowserView.swift`).

- **Database-backed paging.** `PlaylistDatabase.catalogPage(_:offset:limit:)`
  returns `CatalogItem` value snapshots, 120 per page. The full library is
  never loaded into memory. The grid asks for the next page when one of the
  last 24 cards appears.
- **Several playlists.** There is one cursor per playlist. Pages are merged
  in sort order (a k-way merge on `CatalogItem.areInIncreasingOrder`, which
  uses the same comparison as the SwiftData sort, including natural number
  order). Pick a single playlist with the playlist filter.
- **Filters.** Category, playlist and search. Search is debounced by 250 ms
  and runs in the store against the folded `searchText`, so it ignores case,
  diacritics, Arabic hamza/ta marbuta forms and spacing.
- **Sorting.** Provider order, Title A–Z / Z–A, Recently Added, Release
  Year, Rating. `CatalogMetadata` records whether a playlist actually has
  added dates, years or ratings. A sort whose data doesn't exist isn't
  offered, and missing values sort last.
- **States.** The grid shows loading, empty (no VOD playlists, no results
  for a search, empty category) and failed states, each with a message.
- **Cards** (`PosterCard`, `Views/DesignSystem`) show a 2:3 poster with a
  placeholder, the title, year and rating, a favorite star, a progress bar
  or watched check, a hover lift and a context menu.

## Details

Details are fetched on demand and cached by `VODDetailsCache`. The cache is
an actor with a 30-minute TTL, a 300-entry cap and coalescing of identical
requests. It is cleared when a playlist is refreshed or deleted.

- **Movie details** (`MovieDetailViewModel`, `MovieDetailView`)
  - Content: backdrop, poster, title, original title, year, genre, duration,
    rating, plot, director, cast and country.
  - Play button: Play, Resume (only with a valid saved position, using the
    resume preference) and Play from Beginning.
  - Other actions: Favorites and Mark as Watched/Unwatched.
  - If the details request fails, the list metadata is still shown with a
    note. A title that left the provider's catalog shows "no longer
    available".
- **Series details** (`SeriesDetailViewModel`, `SeriesDetailView`)
  - Content: backdrop, poster, plot, genre, year, rating and cast.
  - Play button: Start Watching / Continue SxEy / Play Next / Watch Again,
    chosen by `EpisodeNavigator.playTarget`.
  - Seasons: a season picker that includes Specials.
  - Episodes: number, title, still, plot, duration, a progress bar or
    watched check, and a context menu.
- **Inconsistent provider data** (`EpisodeNavigator.seasons(from:)`)
  - Seasons are sorted by number, with Specials (season 0) last.
  - Episodes are sorted by episode number, then provider order. An episode
    without a number uses its position.
  - Duplicate ids and id-less entries are dropped, and so are empty seasons.
  - Missing seasons (gaps) are tolerated.

## Playback

The VOD player (`Views/Player/VODPlayerView.swift`) is a full-window overlay
on top of the navigation. It uses the same `PlayerViewModel` and engine as
Live TV, so only one stream ever plays. While it's shown, the Live TV screen
doesn't host the video view (`PlayerScreen(showsSurface:)`), so the VLC
drawable is never recreated or shared.

- **Controls**
  - Top bar: back (Esc), title and subtitle, fullscreen.
  - Bottom bar: an interactive timeline (scrubbing seeks on release),
    elapsed and remaining time, ±skip (5/10/15/30 s), play/pause, and
    previous/next episode.
  - Sound and picture: mute, volume, audio and subtitle track menus,
    speed (0.5×–2×) and aspect (Automatic, Fill, 16:9, 4:3, 2.35:1).
- **Overlay behavior.** Controls hide after 3 s and come back when the
  pointer moves. They stay up while a menu is open and while paused.
- **States.** Loading/buffering, error with Retry (on-demand media resumes
  at the current position), and Finished.
- **Engine** (`VLCPlaybackEngine`)
  - Start position: `:start-time` is used, plus a seek once the media is
    seekable (some HLS demuxers ignore `start-time`).
  - Seeking and info: `seek(to:)`, rate, aspect, and duration/seekable in
    the diagnostics.
  - End of media: libVLC sometimes reports "paused" at the end of HLS VOD.
    That case maps to `.ended` when nobody asked to pause.
- **Live streams** never show a timeline, and `seek`/`skip` do nothing
  (`canSeek` needs on-demand media that reports itself seekable).

### Keyboard

| Key            | Action                                              |
|----------------|-----------------------------------------------------|
| Space          | Play / pause                                        |
| ← / →          | Skip back / forward (on-demand only)                |
| ↑ / ↓          | Volume (VOD, or Live TV in fullscreen)              |
| M              | Mute                                                |
| F              | Fullscreen                                          |
| Esc            | Leave fullscreen / close the player                 |
| ⇧⌘← / ⇧⌘→      | Previous / next episode                             |
| ⌘↑ / ⌘↓        | Previous / next channel (Live TV)                   |
| ⌘F             | Search                                              |
| ⌘1 … ⌘4        | Home, Live TV, Movies, Series                       |
| ⌘,             | Settings                                            |

The single-key shortcuts come from `PlayerKeyboardController`, an `NSEvent`
local monitor. It ignores keys while a text field is being edited, while a
sheet is open, when the window isn't the main window, and when a modifier
is held. That way typing "f" or "m" in a search field never toggles
fullscreen or mute. The ⌘ shortcuts are menu commands (Playback and View
menus).

## Continue Watching & progress

`PlaybackProgress` (schema V4) stores the following, keyed by
`(playlistID, contentKey)`:

- Kind, title, subtitle and artwork.
- Position, duration, finished flag and `completedAt`.
- `seriesKey`, season and episode numbers.
- Container extension and last update date.

Rules live in `ProgressPolicy`, so they're easy to change:

| Setting              | Default | Meaning                                                    |
|----------------------|---------|------------------------------------------------------------|
| `minimumSeconds`     | 30 s    | Shorter plays and earlier positions aren't saved           |
| `completionFraction` | 0.95    | Past 95 % (or at end of media) counts as watched           |
| `saveInterval`       | 15 s    | Periodic save while playing…                               |
| `minimumChange`      | 5 s     | …only if the position moved at least this much             |

- **When progress is saved:** periodically, and on pause, stop, switching
  title, closing the player, a stream error and app quit
  (`willTerminateNotification`).
- **Accidental reopens:** a few seconds of an accidental reopen never
  overwrite a real saved position.
- **Continue Watching** shows unfinished movies and episodes, newest first.
  - Finished movies leave the list.
  - For a series, the next episode is offered on the series page and in the
    end-of-episode card.
  - Items from disabled playlists are hidden; deleting a playlist removes
    them.
- **What progress survives:** refresh (stable keys `m:<id>` / `e:<id>`),
  credential changes (the playlist id doesn't change), restart and
  migration. Live TV never writes progress.

### Next episode

When an episode ends:

1. `VODPlaybackController.finish` marks it watched.
2. It finds the next episode, crossing into the next season but never
   auto-playing Specials after a finale.
3. It shows the Up Next card.
4. With **Play next episode automatically** on (Settings → Playback), a
   countdown starts (5–30 s, 10 by default). Play Now and Cancel are always
   available.

Switching titles stops the previous stream first, so two streams never play
at once (checked by `MockPlaybackEngine.maxConcurrentStreams`).

## Favorites & history

- **Favorites.** One `Favorite` model (V4 adds `kindRaw`, artwork and
  subtitle) covers channels, movies and series. The Favorites screen
  filters by All / Live TV / Movies / Series. Live TV's own Favorites
  category still lists channels only.
- **Recently Watched** (`PlaybackHistory`, V4 adds kind and `seriesKey`)
  holds channels, movies and episodes, newest first, capped at 500.
  - You can remove one entry or clear everything after a confirmation.
  - Resume appears where a position exists.
  - Opening an episode goes to its series.
- **No collisions.** Every identity is `(playlistID, key)`, so two
  providers with the same stream id never collide.

## Global search

`GlobalSearchViewModel` (⌘F, sidebar Search) searches channels (in memory,
off the main actor), movies and series (in the store), and categories.

- **Local only.** Nothing goes to the provider while you type. Input is
  debounced by 200 ms and a new query cancels the previous one.
- **Ranking:** exact title, then prefix, then word prefix, then contains
  (`SearchRanking`).
- **Results** are grouped by type, 12 per group, with "Show More". Return
  opens the first result.
- **Matching** folds Unicode like everywhere else, so "Elephants Reve"
  matches "Éléphants Rêve" and "الاخباريه" matches "الإخبارية".

## Artwork

`ArtworkLoader` (Services/Images) replaces Phase 2's `LogoImageLoader`.

- **Memory cache.** An `NSCache` limited by decoded size (96 MB).
- **Disk cache.**
  - Size limit set in Settings (100 MB–1 GB, 300 MB by default) and
    trimmed oldest-first to 80 %.
  - Entries expire after 7 days. Settings → Storage can clear it.
- **Downloads.**
  - At most 6 at a time (`AsyncSemaphore`).
  - Identical requests are coalesced. A request is cancelled when its last
    waiter goes away.
  - One retry on transient errors. Failed URLs then rest for 10 minutes.
- **Decoding.** Images are downsampled with ImageIO to a size bucket
  (64…2048 px). Corrupt, truncated or oversized (> 8 MB) images are
  rejected and never cached.
- **Privacy and safety.**
  - Cache file names are SHA-256 hashes of the URL, so no token or host
    appears on disk.
  - The session is ephemeral: no cookies, no URL cache.
  - Authentication challenges are refused, so stored credentials are
    never sent to an image host. Server trust keeps default certificate
    validation.
  - Redirects are allowed only to http(s) URLs without userinfo.
  - URLs are validated (`ArtworkURL.validated`): http(s) only, a host, and
    no embedded credentials.
  - Image URLs are never logged.

## M3U playlists

`M3UContentClassifier` moves an M3U entry to Movies only when its address
has the unambiguous Xtream VOD shape `/movie/<user>/<pass>/<id>.<ext>` with
a video-file extension (mp4, mkv, avi…).

- **What's ignored.** Names, groups and keywords are never used, so a
  channel called "Movies 24" stays a channel, and so does a `.ts` or
  `.m3u8` entry under `/movie/`.
- **Storage.** These movies are stored as `Movie` rows with their URL
  sealed by the playlist's key (`encryptedStreamURL`), and their group
  titles become categories.
- **Series stay channels.** M3U files don't carry reliable season/episode
  structure. Use the Xtream login, or an Xtream-style M3U link (which is
  imported through the API), to get Series.

Provider differences stay in the adapters (`XtreamSyncService`, the import
service and the classifier). The Movies and Series UI only sees
`CatalogItem`, `XtreamMovieInfo` and `SeasonItem`.

## Settings

Settings are reachable from the sidebar and with ⌘, (`SettingsView`). They're
stored in `UserDefaults`, and UI tests use an isolated suite.

- **General:** appearance (System/Dark/Light) and the startup screen.
- **Playback**
  - Default volume and skip interval.
  - The resume preference (ask, always resume, always start over), auto
    next episode and the countdown length.
  - The live stream format for each Xtream account: Automatic or a format
    the provider reports. M3U playlists keep their own addresses.
- **Storage:** artwork cache size, its usage, Clear Artwork Cache, and
  library counts and database size.
- **About:** version, build, VLCKit/libVLC version and acknowledgments
  (LGPL).

No account names, URLs or credentials appear in Settings.

## Security

- **Provider metadata is untrusted.**
  - Every field is decoded leniently.
  - Text is shown as plain text, never as HTML.
  - Artwork URLs are validated.
  - Container extensions are reduced to ≤ 8 alphanumerics before they go
    into a stream URL (`safeExtension`).
- **Stream URLs** are built at play time from the Keychain (Xtream) or
  opened from the sealed copy (M3U). They're never logged or shown, and
  never kept in view models longer than playback.
- **Rest of the app.** The existing HTTP warning, sandbox, ATS and TLS rules
  are unchanged. No entitlements were added in Phase 3.

## Testing

- **Unit tests**
  - Movies and Series: catalog paging/sort/search/merge, details, seasons,
    favorites, identity collisions, the M3U classifier.
  - Playback and progress: `EpisodeNavigator`, progress rules, the VOD
    controller with `MockPlaybackEngine`, and a V3→V4 migration.
  - Artwork, settings and navigation: the artwork loader with a fake
    fetcher, settings, and navigation.
  - Performance: `VODPerformanceTests` prints `PERF vod` lines.
- **UI tests** (`MoviesSeriesUITests`) against `MockPanelServer`: sidebar,
  Home, Movies grid, search, details, favorites, the player overlay, series
  seasons, global search and Settings.
- **`--vod-self-test=<port>`** (in verify.sh) uses
  `scripts/http-integration/server.py`. Movie and episode URLs redirect to
  the public Big Buck Bunny HLS stream, so the test plays real video: grid,
  sort, search, details, play, seek, pause (saved), close (Continue
  Watching), resume at the saved position, series seasons, then the last
  episode of season 1 ending → countdown → season 2 starting by itself.

## Performance

Measured on this development Mac (MacBook Pro, Apple silicon, Debug build,
in-memory store) by `VODPerformanceTests`, `XtreamPerformanceTests` and
`LargePlaylistTests` (`PERF` lines). The account has 10,000 live channels,
50,000 movies and 20,000 series. These are single runs, so expect a few
milliseconds of variation.

| Operation                                                    | Time      |
|--------------------------------------------------------------|-----------|
| Movies grid, first page (120 of 50,000, + categories/metadata) | 17–18 ms |
| Next 10 pages (→ 1,320 cards)                                 | 100–110 ms |
| Sort first page: A–Z / Z–A / Recently Added / Rating          | 35 / 66 / 18 / 20 ms |
| Category filter (12,500 movies)                               | 18–19 ms  |
| In-grid search over 50,000                                    | 37–38 ms  |
| Series grid, first page (of 20,000)                           | 10–12 ms  |
| Global search (channels + movies + series + categories)       | 33–61 ms  |
| Series details: 5 seasons × 24 episodes + specials (mock fetch) | 2 ms    |
| Season switching (×6)                                         | < 0.1 ms  |
| Home shelves (2,000 favorites, 1,000 in progress)             | 15 ms     |
| Reload favorites + history + Continue Watching                | 49–54 ms  |
| Favorite toggle (with 2,000 favorites)                        | ~0.6 ms   |
| Record a playback (history of 500)                            | ~5 ms     |
| Save a progress position                                      | ~3 ms     |
| Movie start, VOD self-test (public HLS, network included)     | 4.7–5.3 s |

**Fixed during Phase 3 by measuring:**

- **Favorites.** Each favorite toggle used to refetch every favorite,
  the history and Continue Watching (about 22 ms per click with 2,000
  favorites, so 44 s for 2,000 toggles). It now updates the lists in place
  (1.1 s for 2,000).
- **History.** Recording a playback refetched favorites too (about 47 ms
  per playback). It now reloads only history (about 5 ms).

**Phase 2 baseline** (numbers from the Phase 2 report; current numbers from this run). The Phase 2 code paths are
unchanged by Phase 3, and their numbers stay in line with Phase 2:

| Operation                                | Phase 2 baseline | Now (Phase 3) |
|------------------------------------------|------------------|---------------|
| Decode 10k live / 50k movies / 20k series | 0.17 / 0.80 / 0.44 s | 0.18 / 0.90 / 0.46 s |
| Full sync of the large account           | ~9.0 s           | 9.1 s         |
| Movie search over 50,000 (database)      | 17 ms            | 18 ms         |
| Restart (bootstrap + live catalog)       | 0.35 s           | 0.37 s        |
| Delete account                           | 0.13 s           | 0.13 s        |

Not measured: CPU, memory and artwork-cache numbers in the running app
(Instruments profiling is planned for Phase 5), and startup time with a real
provider.

## Limitations

- **Real providers not verified.** Movies and Series have only been checked
  against synthetic mock panels and public test streams. Providers differ:
  please report titles that don't open.
- **M3U series stay channels.** Movies in M3U files are recognized only by
  the Xtream VOD address shape.
- **Missing metadata.** Release years and ratings depend on the provider.
  When they're missing, those sorts aren't offered.
- **No trailers or EPG.** There's no trailer playback, and no EPG, recording
  or catch-up (later phases).
