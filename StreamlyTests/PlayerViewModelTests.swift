import Foundation
import Testing
@testable import Streamly

@MainActor
struct PlayerViewModelTests {
    let engine = MockPlaybackEngine()
    let stream = TestStream.catalog[0]

    @Test func initialStateIsIdle() {
        let vm = PlayerViewModel(engine: engine)
        #expect(vm.state == .idle)
        #expect(vm.canControl == false)
        #expect(vm.statusText == "Select a stream")
    }

    @Test func playForwardsURLAndTracksStream() {
        let vm = PlayerViewModel(engine: engine)
        vm.play(stream)
        #expect(engine.playedURLs == [stream.url])
        #expect(vm.currentStream == stream)
        #expect(vm.state == .opening)
    }

    @Test func engineStateChangesPropagate() {
        let vm = PlayerViewModel(engine: engine)
        // Propagation only: reconnection (on by default) is covered by
        // PlaybackRecoveryTests and would show "Reconnecting…" here.
        vm.preferences = { PlaybackPreferences(autoReconnect: false) }
        vm.play(stream)
        engine.emit(.playing)
        #expect(vm.isPlaying)
        engine.emit(.failed("boom"))
        #expect(vm.statusText == "Error: boom")
    }

    @Test func togglePlayPauseCyclesBetweenPauseAndResume() {
        let vm = PlayerViewModel(engine: engine)
        vm.play(stream)
        engine.emit(.playing)
        vm.togglePlayPause()
        #expect(engine.pauseCount == 1)
        #expect(vm.state == .paused)
        vm.togglePlayPause()
        #expect(engine.resumeCount == 1)
        #expect(vm.state == .playing)
    }

    @Test func toggleAfterStopRestartsCurrentStream() {
        let vm = PlayerViewModel(engine: engine)
        vm.play(stream)
        vm.stop()
        #expect(engine.stopCount == 1)
        vm.togglePlayPause()
        #expect(engine.playedURLs == [stream.url, stream.url])
    }

    @Test func volumeIsForwardedToEngine() {
        let vm = PlayerViewModel(engine: engine)
        #expect(engine.volume == 80)
        vm.volume = 35
        #expect(engine.volume == 35)
    }
}
