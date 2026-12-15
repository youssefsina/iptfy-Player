import Foundation
import Testing
@testable import Streamly

@MainActor
struct PlaybackRecoveryTests {
    private let live = NowPlaying(id: "live:1", title: "Live", url: URL(string: "http://stream.example.invalid/live/1.ts")!)

    private func makePlayer() -> (PlayerViewModel, MockPlaybackEngine) {
        let engine = MockPlaybackEngine()
        let player = PlayerViewModel(engine: engine)
        player.reconnectPolicy = ReconnectPolicy(delays: [.milliseconds(5), .milliseconds(5), .milliseconds(5)],
                                                 stableAfter: .milliseconds(200), stallTimeout: .seconds(60))
        return (player, engine)
    }

    private func waitUntil(_ condition: () -> Bool, timeout: Double = 3) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    @Test func droppedLiveStreamReconnectsWithinTheLimit() async {
        let (player, engine) = makePlayer()
        player.play(live)
        engine.emit(.playing)
        engine.emit(.failed("connection lost"))
        #expect(player.reconnectAttempt == 1)
        #expect(player.statusText.hasPrefix("Reconnecting (attempt 1 of 3)"))
        #expect(await waitUntil { engine.playedURLs.count == 2 })
        // Each failed attempt continues the bounded sequence…
        engine.emit(.failed("still down"))
        #expect(await waitUntil { engine.playedURLs.count == 3 })
        engine.emit(.failed("still down"))
        #expect(await waitUntil { engine.playedURLs.count == 4 })
        engine.emit(.failed("still down"))
        try? await Task.sleep(for: .milliseconds(60))
        // …and stops after three attempts, leaving the error for Retry.
        #expect(engine.playedURLs.count == 4)
        #expect(player.reconnectAttempt == nil)
        #expect(player.failureMessage == "still down")
        #expect(engine.maxConcurrentStreams == 1, "never two connections")
        #expect(player.reconnectCount == 3)
    }

    @Test func recoveringResetsTheAttemptsAfterStablePlayback() async {
        let (player, engine) = makePlayer()
        player.play(live)
        engine.emit(.playing)
        engine.emit(.ended)  // a live stream "ending" is a drop
        #expect(await waitUntil { engine.playedURLs.count == 2 })
        engine.emit(.playing)
        #expect(player.reconnectAttempt == nil)
        #expect(player.statusText == "Playing")
        try? await Task.sleep(for: .milliseconds(250))
        engine.emit(decodedFrames: 10)  // progress update after the stable period
        engine.emit(.stopped)
        #expect(player.reconnectAttempt == 1, "count started over")
    }

    @Test func streamsThatNeverPlayedAreNotRetried() async {
        let (player, engine) = makePlayer()
        player.play(live)
        engine.emit(.failed("offline"))
        try? await Task.sleep(for: .milliseconds(40))
        #expect(engine.playedURLs.count == 1)
        #expect(player.reconnectAttempt == nil)
    }

    @Test func userStopAndDisabledSettingPreventReconnects() async {
        let (player, engine) = makePlayer()
        player.play(live)
        engine.emit(.playing)
        player.stop()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(engine.playedURLs.count == 1)

        player.autoReconnect = false
        player.preferences = { PlaybackPreferences(autoReconnect: false) }
        player.play(live)
        engine.emit(.playing)
        engine.emit(.failed("lost"))
        try? await Task.sleep(for: .milliseconds(40))
        #expect(engine.playedURLs.count == 2)
    }

    @Test func switchingChannelCancelsAPendingReconnect() async {
        let (player, engine) = makePlayer()
        player.reconnectPolicy.delays = [.milliseconds(80)]
        player.play(live)
        engine.emit(.playing)
        engine.emit(.failed("lost"))
        var other = live
        other.id = "live:2"
        other.url = URL(string: "http://stream.example.invalid/live/2.ts")!
        player.play(other)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(engine.playedURLs.map(\.lastPathComponent) == ["1.ts", "2.ts"])
    }

    @Test func onDemandResumesWhereItDroppedButNotAtTheEnd() async {
        let (player, engine) = makePlayer()
        var movie = live
        movie.kind = .onDemand
        player.play(movie)
        engine.emit(.playing)
        engine.emit(position: 300, duration: 600)
        engine.emit(.ended)
        #expect(await waitUntil { engine.playedURLs.count == 2 })
        #expect(engine.startPositions.last == 300)

        engine.emit(.playing)
        engine.emit(position: 598, duration: 600)
        engine.emit(.ended)  // a real end
        try? await Task.sleep(for: .milliseconds(40))
        #expect(engine.playedURLs.count == 2)
    }

    @Test func stalledLiveStreamIsReconnected() async {
        let (player, engine) = makePlayer()
        player.reconnectPolicy.stallTimeout = .milliseconds(150)
        player.play(live)
        engine.emit(.playing)
        engine.emit(decodedFrames: 5)
        // No progress after that: the monitor stops the engine and reconnects.
        #expect(await waitUntil({ engine.playedURLs.count == 2 }, timeout: 8))
        #expect(engine.stopCount >= 1)
        #expect(engine.maxConcurrentStreams == 1)
    }

    @Test func bufferingSettingReachesTheEngine() {
        let (player, engine) = makePlayer()
        player.preferences = { PlaybackPreferences(networkCachingMilliseconds: BufferingPreference.high.milliseconds) }
        player.play(live)
        #expect(engine.cachingPerPlay == [3000])
        player.preferences = { PlaybackPreferences(networkCachingMilliseconds: BufferingPreference.low.milliseconds) }
        player.play(live)
        #expect(engine.cachingPerPlay == [3000, 600])
    }

    @Test func rememberedLanguagesAreAppliedAndUserChoicesSaved() {
        let (player, engine) = makePlayer()
        var saved: [(Bool, String)] = []
        player.onTrackPreferenceChange = { saved.append(($0, $1)) }
        player.preferences = { PlaybackPreferences(audioLanguage: "français", subtitleLanguage: "off") }
        player.play(live)
        engine.emit(tracks: MediaTracks(
            audio: [MediaTrack(id: 1, name: "English - [English]"), MediaTrack(id: 2, name: "Track 2 - [Français]")],
            subtitles: [MediaTrack(id: -1, name: "Disable"), MediaTrack(id: 3, name: "English")],
            currentAudioID: 1, currentSubtitleID: 3))
        #expect(engine.selectedAudioIDs == [2])
        #expect(engine.selectedSubtitleIDs == [-1])
        // Applied once per item: later track updates don't override the user.
        engine.emit(tracks: engine.tracks)
        #expect(engine.selectedAudioIDs == [2])

        player.selectAudioTrack(1)
        player.selectSubtitleTrack(3)
        #expect(saved.map(\.0) == [true, false])
        #expect(saved.map(\.1) == ["english", "english"])
        player.selectSubtitleTrack(-1)
        #expect(saved.last?.1 == "off")
    }

    @Test func languageTokensAndMatching() {
        #expect(TrackLanguageMatcher.token(for: "English - [eng]") == "english")
        #expect(TrackLanguageMatcher.token(for: "Track 1 - [Français]") == "français")
        #expect(TrackLanguageMatcher.token(for: "Deutsch") == "deutsch")
        let tracks = [MediaTrack(id: -1, name: "Disable"), MediaTrack(id: 4, name: "Arabic - [ara]"), MediaTrack(id: 5, name: "Track 5 - [English]")]
        #expect(TrackLanguageMatcher.match(tracks, preference: "english")?.id == 5)
        #expect(TrackLanguageMatcher.match(tracks, preference: "ara")?.id == 4)
        #expect(TrackLanguageMatcher.match(tracks, preference: "off")?.id == -1)
        #expect(TrackLanguageMatcher.match(tracks, preference: "") == nil)
        #expect(TrackLanguageMatcher.match(tracks, preference: "japanese") == nil)
    }

    @Test func playbackSettingsPersistWithSafeDefaults() {
        let defaults = UserDefaults(suiteName: "PlaybackRecoveryTests-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        #expect(settings.buffering == .normal && settings.autoReconnect && settings.showsDiagnostics)
        #expect(settings.guideRefresh == .twelveHours && settings.showsProgramInfo)
        #expect(settings.preferredAudioLanguage == "" && settings.preferredSubtitleLanguage == "")
        settings.buffering = .maximum
        settings.autoReconnect = false
        settings.preferredSubtitleLanguage = "off"
        settings.guideRefresh = .manual
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.buffering == .maximum && !reloaded.autoReconnect)
        #expect(reloaded.preferredSubtitleLanguage == "off" && reloaded.guideRefresh == .manual)
        defaults.set("bogus", forKey: "buffering")
        defaults.set(7, forKey: "guideRefresh")
        let fallback = AppSettings(defaults: defaults)
        #expect(fallback.buffering == .normal && fallback.guideRefresh == .twelveHours)
    }

    @Test func sleepStopsLiveAndWakeReopensIt() async {
        let (player, engine) = makePlayer()
        player.wakeDelay = .milliseconds(10)
        player.play(live)
        engine.emit(.playing)
        player.systemWillSleep()
        #expect(engine.stopCount == 1 && engine.openStreams == 0, "connection released before sleep")
        try? await Task.sleep(for: .milliseconds(40))
        #expect(engine.playedURLs.count == 1, "no reconnect while asleep")
        player.systemDidWake()
        #expect(await waitUntil { engine.playedURLs.count == 2 })
        #expect(engine.maxConcurrentStreams == 1)

        // Stopped by the user before sleeping: nothing reopens.
        player.stop()
        player.systemWillSleep()
        player.systemDidWake()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(engine.playedURLs.count == 2)
    }

    @Test func sleepPausesOnDemandWithoutReopening() async {
        let (player, engine) = makePlayer()
        player.wakeDelay = .milliseconds(10)
        var movie = live
        movie.kind = .onDemand
        player.play(movie)
        engine.emit(.playing)
        engine.emit(position: 120, duration: 600)
        player.systemWillSleep()
        #expect(engine.pauseCount == 1 && player.state == .paused)
        player.systemDidWake()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(engine.playedURLs.count == 1)
        #expect(player.state == .paused)
    }

    @Test func failureNamesTheProviderAccountProblem() {
        let (player, engine) = makePlayer()
        let playlistID = UUID()
        player.accountNotice = { $0 == playlistID ? "Your provider reports that this account expired." : nil }
        var item = live
        item.playlistID = playlistID
        player.play(item)
        engine.emit(.failed("boom"))
        #expect(player.failureMessage == "Your provider reports that this account expired.\n\nboom")
        // No notice for another playlist or without one.
        item.playlistID = UUID()
        player.play(item)
        engine.emit(.failed("boom"))
        #expect(player.failureMessage == "boom")
    }

    @Test func codecNamesAreReadable() {
        func fourCC(_ text: String) -> UInt32 {
            text.utf8.enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        }
        #expect(CodecName.describe(fourCC: fourCC("h264")) == "H.264")
        #expect(CodecName.describe(fourCC: fourCC("mp4a")) == "AAC")
        #expect(CodecName.describe(fourCC: fourCC("hevc")) == "HEVC")
        #expect(CodecName.describe(fourCC: fourCC("xyz1")) == "XYZ1")
        #expect(CodecName.describe(fourCC: 0) == nil)
    }
}
