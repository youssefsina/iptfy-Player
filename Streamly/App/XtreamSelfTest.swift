import AppKit
import Foundation

/// End-to-end Xtream check with real HTTP and real playback, enabled with
/// `--xtream-self-test=<port>` (isolated in-memory library and secrets):
/// sign in to the local mock panel (127.0.0.1 only, synthetic account) →
/// sync live/movies/series → browse a category → play channel 1 through the
/// built `/live/<user>/<pass>/<id>.<ext>` URL (the mock redirects it to a
/// public test stream) → switch channel → refresh keeps favorites.
/// Prints one `STREAMLY_XTREAM_SELFTEST PASS|FAIL …` line.
@MainActor
final class XtreamSelfTest {
    private let liveTV: LiveTVViewModel
    private let port: Int

    init(liveTV: LiveTVViewModel, port: Int) {
        self.liveTV = liveTV
        self.port = port
    }

    func run() async {
        let library = liveTV.library
        let player = liveTV.player
        let playback = PlaylistSelfTest(liveTV: liveTV)
        var notes: [String] = []
        let clock = ContinuousClock()
        func fail(_ reason: String) { finish("FAIL(\(reason))", notes: notes) }

        print("STREAMLY_XTREAM_SELFTEST START")
        guard case .success(let parsed) = XtreamServer.parse("http://127.0.0.1:\(port)/xtream") else { return fail("server") }
        let login = XtreamLogin(server: parsed.server, credentials: XtreamCredentials(username: "synthetic-user", password: "synthetic+pass/1"))

        // 1. Sign-in errors are told apart.
        var wrong = login
        wrong.credentials.username = "wrong-user"
        do { _ = try await library.xtreamAuthenticator.authenticate(wrong); return fail("auth-accepted-wrong") }
        catch { guard (error as? XtreamError)?.category == .authentication else { return fail("auth-category \(error)") } }
        var expired = login
        expired.credentials.username = "expired-user"
        do { _ = try await library.xtreamAuthenticator.authenticate(expired); return fail("expired-accepted") }
        catch { guard (error as? XtreamError)?.category == .expired else { return fail("expired-category") } }
        notes.append("auth-errors=ok")

        // 2. Add + sync.
        let start = clock.now
        guard let id = try? library.addXtreamPlaylist(name: "Xtream Self-Test", login: login),
              let job = library.job(for: id) else { return fail("add") }
        await job.wait()
        guard case .finished(let summary) = job.state, let xtream = summary.xtream else { return fail("sync \(job.state)") }
        notes.append("sync=\(summary.channelCount)live/\(xtream.movieCount)vod/\(xtream.seriesCount)series in \(clock.now - start)")
        guard summary.channelCount == 2, xtream.movieCount == 2, xtream.seriesCount == 1,
              library.playlist(id)?.account?.status == "Active" else { return fail("summary") }

        // 3. Browse a provider category.
        liveTV.selection = .group(GroupKey(playlistID: id, name: "Self-Test Demo"))
        await liveTV.refreshVisibleChannels()
        guard liveTV.visibleChannels.count == 2 else { return fail("category") }

        // 4. Play through the Xtream live URL (HLS targets: m3u8 format).
        library.setLiveOutputFormat(id, "m3u8")
        let first = liveTV.visibleChannels[0]
        liveTV.play(first)
        guard await playback.waitForPlayback(title: first.name) else { return fail("play-1 \(player.statusText) \(playback.describe(player.diagnostics))") }
        notes.append("ch1=\(playback.describe(player.diagnostics))")
        liveTV.playNext()
        let second = liveTV.visibleChannels[1]
        guard await playback.waitForPlayback(title: second.name) else { return fail("play-2 \(player.statusText) \(playback.describe(player.diagnostics))") }
        notes.append("ch2=\(playback.describe(player.diagnostics))")

        // 5. Favorite survives a refresh.
        liveTV.toggleFavorite(second)
        library.refresh(id)
        await library.job(for: id)?.wait()
        guard library.playlist(id)?.currentGeneration == 2, library.isFavorite(second.ref) else { return fail("refresh-favorite") }
        notes.append("refresh+favorite=ok")

        // 6. Movie and series details on demand.
        if let client = library.xtreamClient(for: id),
           let movie = try? await library.movies(id).first,
           let info = try? await client.movieInfo(streamID: movie.streamID), info.durationSeconds != nil,
           let show = try? await library.series(id).first,
           let seasons = try? await client.seriesInfo(seriesID: show.seriesID).seasons, !seasons.isEmpty {
            notes.append("vod-details=ok")
        } else {
            return fail("details")
        }

        finish("PASS", notes: notes)
    }

    private func finish(_ result: String, notes: [String]) {
        print("STREAMLY_XTREAM_SELFTEST \(result) \(notes.joined(separator: " "))")
        fflush(stdout)
        if LaunchOptions.exitAfterSelfTest {
            liveTV.player.stop()
            NSApplication.shared.terminate(nil)
        }
    }
}
