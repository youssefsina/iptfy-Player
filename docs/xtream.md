# Xtream Codes integration — architecture

Streamly talks to Xtream Codes–compatible panels through `player_api.php`.
There is no official specification; field names follow the common
Xtream Codes / XUI responses, and every field is treated as untrusted.

## Flow

```
XtreamLoginSheet ─▶ XtreamLoginViewModel ─▶ XtreamAuthenticating (sign-in check)
                                         └▶ PlaylistLibrary.addXtreamPlaylist
                                               │ Keychain: PlaylistSecrets.xtream (server, username, password)
                                               ▼
                         PlaylistImportService ─▶ XtreamSyncService ─▶ XtreamAPIClient ─▶ PlaylistDownloading
                                               │                                          (ephemeral URLSession,
                                               ▼                                           size cap, redirects, gzip)
                                   PlaylistDatabase+Xtream (generation N)
                                               │ activate on success / discard on failure or cancel
                                               ▼
                         Live TV catalog (same as M3U) · Movie / Series / ContentCategory rows
```

## Services

| Type | Role |
| --- | --- |
| `XtreamServer` | Parses what the user typed or pasted: scheme (http assumed if absent), host, port, base path; strips `get.php`/`player_api.php`, query and userinfo; extracts embedded credentials. Builds API and stream URLs, percent-encoding credentials. |
| `XtreamAPIClient` (`XtreamAPI`) | One method per endpoint: account, live/VOD/series categories and lists, `get_vod_info`, `get_series_info`, `get_short_epg`. Retries transient failures (5xx, timeouts, 429) with capped exponential backoff (`RetryPolicy`, default 3 attempts). Never retries 401/403/404 or account answers. Non-JSON answers → `notXtreamServer` (account) or `invalidResponse` (catalog). |
| `XtreamAuthenticationService` | `auth == 0` → authentication failed; `Expired` or past `exp_date` → expired; any other non-`Active` status → disabled. |
| `XtreamSyncService` | Sign-in check, then live categories + streams, then movies and series (≤ `maxConcurrentRequests`, default 2: providers count API connections). Live rows are saved while VOD lists download. A catalog the panel doesn't implement is recorded as unsupported (`XtreamCapabilities`) instead of failing the sync; an account with nothing at all fails with `emptyLibrary`. |
| `XtreamError` | Typed errors with user messages free of URLs/credentials and a `category` (authentication, expired, disabled, timeout, unavailable, other) used by the login form and account panel to tell account problems from network problems. |

## Lenient decoding

`LenientDecoding.swift`: numbers as strings and strings as numbers, `null`,
`""`, booleans as `0/1/"1"/"true"`, Unix timestamps or `yyyy-MM-dd` dates,
lists sent as arrays, id-keyed objects, `false` or `null`. `LossyList` skips
malformed elements and counts them (reported as "malformed entries skipped").
Only `http(s)` artwork URLs are kept; provider text is stripped of control
characters and length-bounded.

## Storage (schema V3)

- `Playlist`: kind `.xtream`, `sourceHint` = server display name (no
  credentials), account snapshot (`accountStatus`, `accountExpiresAt`, …,
  `accountCheckedAt`), `liveOutputFormat` (`ts`/`m3u8`), catalog counts,
  `xtreamCapabilities`. Values the provider didn't send stay `nil` and are
  shown as "Not provided".
- `Channel`: `xtreamStreamID` (+ optional `streamExtension`); no stream URL
  is stored. `PlaylistLibrary.streamURL(for:)` builds
  `{server}/live/{user}/{pass}/{id}.{format}` from the Keychain at play time.
- `ContentCategory`, `Movie` (`m:<stream_id>`), `Series` (`s:<series_id>`):
  list metadata only; details, seasons and episodes are fetched on demand.
- `PlaybackProgress`: resume positions keyed `(playlistID, contentKey)`.

All rows carry `(playlistID, generation)` like M3U channels: a sync writes a
new generation, activates it only when everything succeeded, and deletes the
old one. Leftovers of an interrupted sync are purged at launch. Favorites,
history and progress are keyed by stable provider ids, so they survive syncs
and credential changes.

## Testing

- Unit: `XtreamClientTests.swift` (URL normalization, parsing, auth, errors,
  retries, cancellation), `XtreamLibraryTests.swift` (sync, Keychain-only
  credentials, deletion, refresh/failure/cancel recovery, duplicates,
  multiple accounts, mixed M3U, login view model, V2→V3 migration),
  `XtreamPerformanceTests.swift` (`PERF xtream` lines).
- UI: `XtreamUITests.swift` against `MockPanelServer` (`/xtream` routes).
- Real HTTP: `scripts/http-integration-check.sh` (gzip JSON, 401, 429, 503
  then success, 10k live list, series details).
- End to end: `--xtream-self-test=<port>` against `server.py` (verify.sh),
  playing two channels through built `/live/` URLs that the mock redirects to
  public test streams.

## Measured performance

Apple M1 Pro, 16 GB, macOS 27.2.1, Debug build, in-memory store
(`XtreamPerformanceTests`):

| Step | Time |
| --- | --- |
| Decode 10,000 live streams (2.6 MB JSON) | 0.17 s |
| Decode 50,000 movies (12.9 MB) | 0.80 s |
| Decode 20,000 series (7.2 MB) | 0.44 s |
| Full sync 10k live + 50k movies + 20k series | 9.0 s (≈ 8.4 s SwiftData saves) |
| Refresh (re-sync + generation swap) | 9.0 s |
| Movie search over 50,000 | 17 ms |
| Series category page (offset 5,000) | 13 ms |
| Restart: bootstrap + load 10k live catalog | 0.35 s |
| Delete account | 0.13 s |

Real-HTTP (local server, Release `-O` build of the networking sources): 10,000
live streams fetched and decoded in 0.08 s.
