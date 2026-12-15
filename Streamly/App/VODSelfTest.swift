import AppKit
import Foundation

/// End-to-end Movies & Series check with real HTTP and real playback,
/// enabled with `--vod-self-test=<port>` (isolated in-memory library and
/// secrets, mock panel on 127.0.0.1 from scripts/http-integration/server.py;
/// movie/episode URLs redirect to a public VOD test stream):
/// sync → browse/sort/search movies → movie details → play → seek → pause/
/// resume → close (progress saved, Continue Watching) → resume → series
/// details (seasons, numbering) → play the last episode of season 1 near
/// its end → countdown → next season starts automatically.
/// Prints one `STREAMLY_VOD_SELFTEST PASS|FAIL …` line with timings.
@MainActor
final class VODSelfTest {
    private let model: AppModel
    private let port: Int
    private var notes: [String] = []

    init(model: AppModel, port: Int) {
        self.model = model
        self.port = port
    }

    private func ms(_ duration: Duration) -> String {
        let c = duration.components
        return "\(c.seconds * 1000 + c.attoseconds / 1_000_000_000_000_000)ms"
    }

    func run() async {
        let library = model.library
        let player = model.player
        let vod = model.vod
        let clock = ContinuousClock()
        let playback = PlaylistSelfTest(liveTV: model.liveTV)
        func fail(_ reason: String) { finish("FAIL(\(reason))") }

        print("STREAMLY_VOD_SELFTEST START")
        model.settings.autoPlayNextEpisode = true
        model.settings.nextEpisodeCountdown = 5
        guard case .success(let parsed) = XtreamServer.parse("http://127.0.0.1:\(port)/xtream") else { return fail("server") }
        let login = XtreamLogin(server: parsed.server, credentials: XtreamCredentials(username: "synthetic-user", password: "synthetic+pass/1"))
        guard let id = try? library.addXtreamPlaylist(name: "VOD Self-Test", login: login), let job = library.job(for: id) else { return fail("add") }
        await job.wait()
        guard case .finished = job.state, library.playlist(id)?.movieCount == 2, library.playlist(id)?.seriesCount == 1 else {
            return fail("sync")
        }

        // 1. Browse: grid page, sort, search.
        await model.movies.reloadNow()
        guard model.movies.items.count == 2, model.movies.totalCount == 2 else { return fail("grid \(model.movies.items.count)") }
        notes.append("movieGrid=\(model.movies.lastLoadDuration.map(ms) ?? "?")")
        model.movies.sort = .titleDescending
        await model.movies.waitForPendingLoad()
        guard model.movies.items.first?.title == "Demo Movie 2" else { return fail("sort") }
        model.search.query = "demo movie"
        await model.search.runNow()
        guard model.search.movies.count == 2, model.search.series.isEmpty else { return fail("search") }
        notes.append("search=\(model.search.lastDuration.map(ms) ?? "?")")

        // 2. Movie details on demand.
        guard let movie = model.movies.items.first(where: { $0.title == "Demo Movie" }) else { return fail("movie") }
        let details = MovieDetailViewModel(route: ContentRoute(movie), library: library)
        await details.load()
        guard details.info?.durationSeconds == 596, details.info?.originalName == "Demo Movie (Original)",
              details.resumePosition == nil else { return fail("details") }
        notes.append("details=\(details.loadDuration.map(ms) ?? "?")")

        // 3. Play, seek, pause/resume, close.
        guard let item = details.vodItem() else { return fail("vod-item") }
        let start = clock.now
        model.play(item, resume: nil)
        guard await playback.waitForPlayback(title: item.title) else { return fail("play \(player.statusText) \(playback.describe(player.diagnostics))") }
        notes.append("movieStart=\(ms(clock.now - start)) \(playback.describe(player.diagnostics))")
        #if DEBUG
        if SelfTestSnapshot.enabled {
            try? await Task.sleep(for: .seconds(1))
            SelfTestSnapshot.capture("vod-playing")
            await SelfTestSnapshot.resize(to: CGSize(width: 960, height: 600))
            SelfTestSnapshot.capture("vod-playing")
            await SelfTestSnapshot.resize(to: CGSize(width: 1440, height: 900))
            SelfTestSnapshot.capture("vod-playing")
            // A provider answering with an HTML page instead of video.
            let refused = VODItem(playlistID: id, key: "m:203", kind: .movie, title: "Refused Movie", containerExtension: "mkv", streamID: 203)
            model.vod.play(refused, from: nil)
            _ = await waitUntil({ if case .failed = player.state { return true }; return false }, timeout: 20)
            try? await Task.sleep(for: .seconds(1))
            SelfTestSnapshot.capture("vod-refused")
            print("STREAMLY_VOD_REFUSED state=\(player.state)")
            model.vod.play(item, from: nil)
            _ = await waitUntil({ player.state == .playing }, timeout: 30)
            print("STREAMLY_VOD_SURFACE window=\(NSApp.keyWindow.map { "\($0.frame.size)" } ?? "?") video=\(player.videoView.frame.size) superview=\(player.videoView.superview?.frame.size ?? .zero) subviews=\(player.videoView.subviews.map { "\(type(of: $0)) \($0.frame)" })")
        }
        #endif
        guard await waitUntil({ player.canSeek && (player.duration ?? 0) > 500 }) else { return fail("seekable dur=\(player.duration ?? 0)") }
        player.seek(to: 120)
        guard await waitUntil({ player.position >= 118 && player.position < 150 && player.state == .playing }, timeout: 20) else {
            return fail("seek pos=\(player.position)")
        }
        notes.append("seek=ok(\(Int(player.position))s)")
        vod.togglePlayPause()
        guard await waitUntil({ player.state == .paused }) else { return fail("pause") }
        guard let saved = library.progress(playlistID: id, key: movie.key), saved.position >= 118 else { return fail("pause-save") }
        vod.togglePlayPause()
        guard await waitUntil({ player.state == .playing }) else { return fail("resume") }
        vod.close()
        guard !vod.isActive, library.continueWatching.contains(where: { $0.key == movie.key }),
              let resume = library.resumePosition(playlistID: id, contentKey: movie.key), resume >= 118 else {
            return fail("continue-watching")
        }
        notes.append("continueWatching=ok(\(Int(resume))s)")

        // 4. Resume from Continue Watching starts at the saved position.
        guard let entry = library.continueWatching.first(where: { $0.key == movie.key }) else { return fail("cw-entry") }
        model.resume(entry)
        guard await waitUntil({ vod.item?.key == movie.key && player.state == .playing && player.position >= resume - 5 }, timeout: 40) else {
            return fail("resume-position \(player.position)")
        }
        notes.append("resume=ok(\(Int(player.position))s)")
        vod.close()

        // 5. Series details: seasons ordered, numbering fixed, specials last.
        await model.series.reloadNow()
        guard let show = model.series.items.first else { return fail("series") }
        let seriesDetails = SeriesDetailViewModel(route: ContentRoute(show), library: library)
        let seriesStart = clock.now
        await seriesDetails.load()
        notes.append("seriesDetails=\(ms(clock.now - seriesStart))")
        let seasons = seriesDetails.seasons
        guard seasons.map(\.number) == [1, 2, 0], seasons[0].episodes.map(\.episode.id) == ["9001", "9002"],
              seriesDetails.playTarget?.action == .start else { return fail("seasons \(seasons.map(\.number))") }

        // 6. Last episode of season 1 → ends → countdown → season 2 episode 1.
        let last = seasons[0].episodes[1]
        guard let episodeItem = seriesDetails.vodItem(last) else { return fail("episode-item") }
        vod.play(episodeItem, from: nil, seasons: seasons, series: show)
        guard await playback.waitForPlayback(title: last.episode.title) else { return fail("episode \(player.statusText)") }
        guard await waitUntil({ player.canSeek && (player.duration ?? 0) > 500 }) else { return fail("episode-seekable") }
        var stateLog: [String] = []
        let previousHook = player.onEngineUpdate
        player.onEngineUpdate = {
            previousHook?()
            let text = "\(player.state)@\(Int(player.position))"
            if stateLog.last != text, !stateLog.contains(text) { stateLog.append(text) }
        }
        player.seek(to: (player.duration ?? 596) - 4)
        guard await waitUntil({ vod.countdown != nil || vod.didFinish }, timeout: 40) else { return fail("ended \(player.statusText) pos=\(Int(player.position)) dur=\(Int(player.duration ?? 0)) \(stateLog)") }
        guard vod.upNext?.episode.id == "9003" else { return fail("up-next") }
        guard library.progress(playlistID: id, key: last.key)?.isFinished == true else { return fail("episode-finished") }
        notes.append("countdown=\(vod.countdown ?? -1)s")
        guard await waitUntil({ vod.item?.key == "e:9003" && player.state == .playing }, timeout: 45) else {
            return fail("auto-next \(vod.item?.key ?? "nil") \(player.statusText)")
        }
        notes.append("autoNext=ok")
        let target = EpisodeNavigator.playTarget(seasons: seasons, progress: library.episodeProgress(playlistID: id, seriesKey: show.key))
        guard target?.episode.episode.id == "9003" else { return fail("series-target") }
        vod.close()

        notes.append("artwork=\(ArtworkLoader.shared.statistics)")
        finish("PASS")
    }

    private func waitUntil(_ condition: () -> Bool, timeout: Double = 30) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return condition()
    }

    private func finish(_ result: String) {
        print("STREAMLY_VOD_SELFTEST \(result) \(notes.joined(separator: " "))")
        fflush(stdout)
        if LaunchOptions.exitAfterSelfTest {
            model.vod.close()
            model.player.stop()
            NSApplication.shared.terminate(nil)
        }
    }
}
