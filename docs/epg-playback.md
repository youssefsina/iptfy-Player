# TV guide & playback reliability (Phase 5)

## TV guide (EPG)

**Sources** (provider-supplied only; nothing is invented):
- Xtream Codes accounts: the panel's `xmltv.php`, built at request time from the
  Keychain (`PlaylistLibrary.epgURLs`).
- M3U playlists: the header's `url-tvg` / `x-tvg-url` links (stored in the
  playlist's Keychain item).
- If an Xtream channel isn't covered by the full guide, `get_short_epg` is fetched
  for it on demand: once per channel per 15 minutes, only when the channel is
  shown in the TV Guide.

**Pipeline** (`Services/EPG`):
1. `EPGLoader` downloads through the shared downloader. It handles redirects,
   non-2xx statuses and gzip responses, and also inflates `.xml.gz` files served
   without `Content-Encoding`.
2. It rejects responses that aren't XMLTV (HTML login pages, JSON errors).
3. `XMLTVParser` streams the file and keeps only the playlist's channels:
   - matched by `tvg-id` / `epg_channel_id`, or by display name;
   - only programmes from 6 h ago to 8 days ahead.
4. Text cleanup:
   - invalid XML control bytes are blanked (otherwise the parser would stop
     there);
   - provider text is cleaned and length-limited;
   - overlaps and duplicates are removed.
5. Time zones: XMLTV offsets (`+0100`, `-0500`, `+05:30`) are applied while
   parsing, and a missing offset means UTC. Times are shown in the Mac's time
   zone. Day navigation keeps the local time across DST changes.
6. `EPGCache` stores one binary plist per playlist in `Caches/EPG`. It holds only
   programmes and channel ids/names, never URLs or credentials.

**Refresh:**
- Cached guides load at launch.
- A guide is downloaded again when older than Settings ▸ Playback ▸ TV Guide
  (6 h / 12 h / daily / manually).
- A failing source isn't retried automatically within the interval. The last
  good guide stays visible, with a banner.

**UI:**
- Live TV rows show the programme on air and its progress; the player bar shows
  it next to the status.
- The **TV Guide** section has a paged timeline whose span follows the window
  width (2–8 h), a now line, Earlier / Now / Later, days from Yesterday to +6,
  a category filter, "With Guide Only", and search across channel names and the
  day's programme titles.
- Programme details include Watch Channel.
- Empty, loading and failed states distinguish "no guide in your playlists",
  "guide has nothing for your channels" and download errors (with the reason,
  never a URL).

**Performance:** measured with the large-guide unit test (Debug build).

| Measurement | Result |
|---|---|
| Parse a 29 MB XMLTV file (2,000 channels × 100 programmes), keeping 500 channels | 2.9 s, off the main actor |
| 500 now/next lookups (binary search) | 1.3 ms |

## Playback reliability

- **Reconnection:**
  - A stream that drops after it started is reconnected: up to 5 attempts, waiting
    1, 2, 4, 8 and 15 s. Live streams that stop sending data for 15 s count as a
    drop.
  - On-demand media resumes at the same position.
  - Streams that never started are not retried (an offline channel or a refused
    account isn't hammered). A user stop or a channel switch cancels a pending
    reconnect.
  - Every attempt goes through `engine.play`, which tears down first: one
    connection at a time.
  - The count resets after 30 s of stable playback.
- **Buffering:** Low 0.6 s, Normal 1.5 s, High 3 s, Maximum 6 s (libVLC
  `network-caching`), applied to the next stream.
  - Headless switching measurement between two public HLS streams, 8 switches,
    time from switching to the first picture: median 3.55 s at 1.5 s vs 3.05 s at
    0.6 s (fastest 1.54 s vs 1.03 s). Network-dependent.
- **Tracks:** choosing an audio or subtitle track remembers its language (or
  "Off"). The next streams pick a matching track once, when tracks appear; the
  user's later choices are not overridden.
- **Stream information** (optional, Settings ▸ Playback):
  - video and audio codecs, frame rate, channels and sample rate;
  - input bitrate, computed from bytes read, because libVLC's own field stays 0
    for many HLS streams;
  - dropped pictures and reconnections.
  - Numbers only, never URLs.
- **Cleanup:** `stop()` releases the media, and quitting the app stops playback.
- **Pause fix:** after a pause, libVLC keeps reporting `buffering` while it fills
  its cache. The engine used to turn that into "buffering" (or "playing" if
  libVLC also called it playing), so a pause didn't stay a pause. A pause the
  user asked for now holds until `resume()`. This was found with
  `scripts/playback-check.sh`, failing 5 of 5 runs before the fix and passing
  after; it was the cause of the intermittent VOD self-test `FAIL(pause)`.

## Non-interactive checks

| Script | What it does |
|---|---|
| `scripts/playback-check.sh [rounds]` | Real VLCKit with dummy audio/video (no window, no sound): play → seek → pause holds 4 s → resume. `PLAYBACK_CHECK_MODE=switch` measures switch latency per buffering preset. |
| `scripts/release-check.sh` | Builds Release, checks signatures and team IDs, and runs `--launch-probe` (hidden; exits before any window). |
