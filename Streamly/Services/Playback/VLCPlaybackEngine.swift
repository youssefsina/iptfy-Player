import AppKit
import VLCKit

/// `PlaybackEngine` backed by VLCKit (libVLC 3).
///
/// This is the only file in the app (besides tests) that imports VLCKit.
@MainActor
final class VLCPlaybackEngine: NSObject, PlaybackEngine {
    private let player: VLCMediaPlayer
    private let vlcVideoView: VLCVideoView
    private var statsTimer: Timer?

    private(set) var state: PlaybackState = .idle {
        didSet { if state != oldValue { onChange?() } }
    }

    private(set) var diagnostics = PlaybackDiagnostics() {
        didSet { if diagnostics != oldValue { onChange?() } }
    }

    var onChange: (@MainActor () -> Void)?

    var videoView: NSView { vlcVideoView }

    var volume: Int {
        get { Int(player.audio?.volume ?? 0) }
        set { player.audio?.volume = Int32(max(0, min(100, newValue))) }
    }

    static var libraryVersion: String { VLCLibrary.shared().version }

    override init() {
        vlcVideoView = VLCVideoView(frame: .zero)
        vlcVideoView.backColor = .black
        vlcVideoView.fillScreen = false
        player = VLCMediaPlayer(videoView: vlcVideoView)
        super.init()
        player.delegate = self
    }

    func play(url: URL) {
        let media = VLCMedia(url: url)
        // Network caching in ms; IPTV streams benefit from a little headroom.
        media.addOptions(["network-caching": 1500])
        player.media = media
        diagnostics = PlaybackDiagnostics()
        state = .opening
        player.play()
        startStatsTimer()
    }

    func pause() {
        guard player.isPlaying else { return }
        player.pause()
    }

    func resume() {
        player.play()
    }

    func stop() {
        player.stop()
        stopStatsTimer()
        state = .stopped
    }

    // MARK: - Statistics

    private func startStatsTimer() {
        stopStatsTimer()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDiagnostics() }
        }
    }

    private func stopStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = nil
    }

    private func refreshDiagnostics() {
        var next = diagnostics
        next.videoSize = player.videoSize
        next.audioTrackCount = max(0, Int(player.numberOfAudioTracks))
        next.positionSeconds = (player.time.value?.doubleValue ?? 0) / 1000
        if let stats = player.media?.statistics {
            next.decodedVideoFrames = Int(stats.decodedVideo)
            next.displayedPictures = Int(stats.displayedPictures)
            next.decodedAudioBlocks = Int(stats.decodedAudio)
            next.playedAudioBuffers = Int(stats.playedAudioBuffers)
        }
        diagnostics = next
    }

    private func mapState(_ vlcState: VLCMediaPlayerState) -> PlaybackState {
        switch vlcState {
        case .opening: return .opening
        // libVLC reports "buffering" repeatedly during normal playback.
        case .buffering: return player.isPlaying ? .playing : .buffering
        case .playing: return .playing
        case .paused: return .paused
        case .stopped: return .stopped
        case .ended: return .ended
        case .error: return .failed("libVLC could not play this stream.")
        case .esAdded: return state
        @unknown default: return state
        }
    }
}

// VLCKit 3 delivers delegate callbacks on the main thread.
extension VLCPlaybackEngine: @preconcurrency VLCMediaPlayerDelegate {
    func mediaPlayerStateChanged(_ aNotification: Notification) {
        state = mapState(player.state)
        if case .failed = state { stopStatsTimer() }
        if state == .ended { stopStatsTimer() }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        if state != .playing, player.isPlaying { state = .playing }
    }
}
