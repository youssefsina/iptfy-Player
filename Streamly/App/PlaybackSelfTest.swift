import AppKit
import Foundation

/// Development-only check that proves end-to-end playback: video frames are
/// decoded and displayed, and audio buffers are played to the output device.
/// Enabled with `--playback-self-test`; prints one line starting with
/// `STREAMLY_SELFTEST` to stdout.
@MainActor
final class PlaybackSelfTest {
    private let viewModel: PlayerViewModel
    private let timeout: TimeInterval
    private var timer: Timer?
    private let start = Date()
    private(set) var finished = false

    init(viewModel: PlayerViewModel, timeout: TimeInterval = 45) {
        self.viewModel = viewModel
        self.timeout = timeout
    }

    func run(stream: TestStream) {
        print("STREAMLY_SELFTEST START stream=\(stream.url.absoluteString) libvlc=\(VLCPlaybackEngine.libraryVersion)")
        viewModel.play(stream)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    private func check() {
        let d = viewModel.diagnostics
        let passed = viewModel.state == .playing
            && d.videoSize.width > 0
            && d.displayedPictures > 25
            && d.audioTrackCount > 0
            && d.playedAudioBuffers > 25
            && d.positionSeconds >= 3

        if passed {
            finish(result: "PASS", diagnostics: d)
        } else if case .failed = viewModel.state {
            finish(result: "FAIL", diagnostics: d)
        } else if Date().timeIntervalSince(start) > timeout {
            finish(result: "FAIL(timeout)", diagnostics: d)
        }
    }

    private func finish(result: String, diagnostics d: PlaybackDiagnostics) {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        print("""
        STREAMLY_SELFTEST \(result) state=\(viewModel.statusText) \
        video=\(Int(d.videoSize.width))x\(Int(d.videoSize.height)) \
        decodedVideo=\(d.decodedVideoFrames) displayedPictures=\(d.displayedPictures) \
        audioTracks=\(d.audioTrackCount) decodedAudio=\(d.decodedAudioBlocks) \
        playedAudioBuffers=\(d.playedAudioBuffers) position=\(String(format: "%.1f", d.positionSeconds))s
        """)
        fflush(stdout)
        if LaunchOptions.exitAfterSelfTest {
            viewModel.stop()
            NSApplication.shared.terminate(nil)
        }
    }
}
