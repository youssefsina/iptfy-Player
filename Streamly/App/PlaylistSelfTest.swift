import AppKit
import Foundation

/// End-to-end check of the Phase 1 pipeline with real playback, enabled with
/// `--playlist-self-test` (always in an isolated in-memory library):
/// import a synthetic M3U of public test streams → catalog → search →
/// play channel 1 → switch to channel 2 → favorite. Prints one
/// `STREAMLY_PLAYLIST_SELFTEST PASS|FAIL …` line to stdout.
@MainActor
final class PlaylistSelfTest {
    private let liveTV: LiveTVViewModel
    private let timeout: Duration

    init(liveTV: LiveTVViewModel, timeout: Duration = .seconds(60)) {
        self.liveTV = liveTV
        self.timeout = timeout
    }

    static var fixture: String {
        let streams = TestStream.catalog
        return """
        #EXTM3U x-tvg-url="https://epg.example.invalid/guide.xml"
        #EXTINF:-1 tvg-id="bipbop" tvg-chno="1" group-title="Apple",Apple BipBop
        \(streams[0].url.absoluteString)
        #EXTINF:-1 tvg-id="bbb" tvg-chno="2" group-title="Blender",Big Buck Bunny — بيغ باك باني
        \(streams[1].url.absoluteString)
        #EXTINF:-1 tvg-id="broken",Entry without URL
        #EXTINF:-1 tvg-id="bbb-dup" group-title="Blender",Duplicate of BBB
        \(streams[1].url.absoluteString)
        """
    }

    func run() async {
        let library = liveTV.library
        let player = liveTV.player
        var notes: [String] = []
        let clock = ContinuousClock()

        func fail(_ reason: String) {
            finish("FAIL(\(reason))", notes: notes)
        }

        print("STREAMLY_PLAYLIST_SELFTEST START libvlc=\(VLCPlaybackEngine.libraryVersion)")

        // 1. Import.
        let importStart = clock.now
        guard let id = try? library.addTextPlaylist(name: "Self-Test", text: Self.fixture),
              let job = library.job(for: id) else { return fail("import-start") }
        await job.wait()
        guard case .finished(let summary) = job.state else { return fail("import \(job.state)") }
        notes.append("import=\(summary.channelCount)ch/\(summary.groupCount)grp/\(summary.skippedCount)skip/\(summary.duplicateCount)dup in \(clock.now - importStart)")
        guard summary.channelCount == 2, summary.groupCount == 2, summary.skippedCount == 1, summary.duplicateCount == 1 else {
            return fail("summary")
        }

        // 2. Catalog, categories and search.
        liveTV.selection = .all
        await liveTV.refreshVisibleChannels()
        guard liveTV.visibleChannels.count == 2 else { return fail("catalog") }
        liveTV.selection = .group(GroupKey(playlistID: id, name: "Blender"))
        await liveTV.refreshVisibleChannels()
        guard liveTV.visibleChannels.map(\.name) == ["Big Buck Bunny — بيغ باك باني"] else { return fail("category") }
        liveTV.selection = .all
        liveTV.searchText = "باني"
        await liveTV.refreshVisibleChannels()
        guard liveTV.visibleChannels.count == 1 else { return fail("search-arabic") }
        liveTV.searchText = ""
        await liveTV.refreshVisibleChannels()
        notes.append("navigation+search=ok")

        // 3. Play channel 1.
        let first = liveTV.visibleChannels[0]
        liveTV.play(first)
        guard await waitForPlayback(title: first.name) else { return fail("play-1 \(player.statusText)") }
        notes.append("ch1=\(describe(player.diagnostics))")

        // 4. Switch to channel 2 via "next channel".
        liveTV.playNext()
        let second = liveTV.visibleChannels[1]
        guard player.nowPlaying?.title == second.name else { return fail("switch") }
        guard await waitForPlayback(title: second.name) else { return fail("play-2 \(player.statusText)") }
        notes.append("ch2=\(describe(player.diagnostics))")

        // 5. Favorites and history.
        liveTV.toggleFavorite(second)
        liveTV.selection = .favorites
        await liveTV.refreshVisibleChannels()
        guard liveTV.visibleChannels.map(\.id) == [second.id] else { return fail("favorites") }
        guard library.recents.first == second.ref else { return fail("history") }
        notes.append("favorites+history=ok")

        finish("PASS", notes: notes)
    }

    private func waitForPlayback(title: String) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        let player = liveTV.player
        while ContinuousClock.now < deadline {
            let d = player.diagnostics
            if player.nowPlaying?.title == title, player.state == .playing,
               d.videoSize.width > 0, d.displayedPictures > 25,
               d.audioTrackCount > 0, d.playedAudioBuffers > 25, d.positionSeconds >= 3 {
                return true
            }
            if case .failed = player.state { return false }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    private func describe(_ d: PlaybackDiagnostics) -> String {
        "\(Int(d.videoSize.width))x\(Int(d.videoSize.height)),pics=\(d.displayedPictures),audioBuf=\(d.playedAudioBuffers),pos=\(String(format: "%.1f", d.positionSeconds))s"
    }

    private func finish(_ result: String, notes: [String]) {
        print("STREAMLY_PLAYLIST_SELFTEST \(result) \(notes.joined(separator: " "))")
        fflush(stdout)
        if LaunchOptions.exitAfterSelfTest {
            liveTV.player.stop()
            NSApplication.shared.terminate(nil)
        }
    }
}
