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
    /// Set between `play(url:)` and the new media's first state report, so a
    /// late "stopped" from the previous media isn't mistaken for the new one.
    private var awaitingNewMedia = false
    /// Whether the current media ever reached `.playing`.
    private var currentMediaPlayed = false
    /// Whether the current stop was requested by us (vs. libVLC giving up).
    private var stopRequested = false
    private var desiredVolume = 100
    private var desiredMute = false

    private(set) var state: PlaybackState = .idle {
        didSet { if state != oldValue { onChange?() } }
    }

    private(set) var diagnostics = PlaybackDiagnostics() {
        didSet { if diagnostics != oldValue { onChange?() } }
    }

    private(set) var tracks = MediaTracks() {
        didSet { if tracks != oldValue { onChange?() } }
    }

    var onChange: (@MainActor () -> Void)?

    var videoView: NSView { vlcVideoView }

    var volume: Int {
        get { desiredVolume }
        set {
            desiredVolume = max(0, min(100, newValue))
            player.audio?.volume = Int32(desiredVolume)
        }
    }

    var isMuted: Bool {
        get { desiredMute }
        set {
            desiredMute = newValue
            player.audio?.isMuted = newValue
        }
    }

    static var libraryVersion: String { VLCLibrary.shared().version }

    static let openFailureMessage = "This stream couldn't be played. The server may be unreachable, the channel offline, the credentials expired, or the format unsupported."


    override init() {
        vlcVideoView = VLCVideoView(frame: .zero)
        vlcVideoView.backColor = .black
        vlcVideoView.fillScreen = false
        player = VLCMediaPlayer(videoView: vlcVideoView)
        super.init()
        player.delegate = self
    }

    func play(url: URL) {
        // Tear down the previous stream first: VLCMediaPlayer.stop() joins the
        // input thread, so its network connection is closed before we open
        // the next one (never two concurrent stream connections).
        if player.media != nil {
            player.stop()
        }
        let media = VLCMedia(url: url)
        // Network caching in ms; IPTV streams benefit from a little headroom.
        media.addOptions(["network-caching": 1500])
        player.media = media
        diagnostics = PlaybackDiagnostics()
        tracks = MediaTracks()
        awaitingNewMedia = true
        currentMediaPlayed = false
        stopRequested = false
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
        awaitingNewMedia = false
        stopRequested = true
        player.stop()
        stopStatsTimer()
        tracks = MediaTracks()
        state = .stopped
    }

    func selectAudioTrack(id: Int) {
        player.currentAudioTrackIndex = Int32(id)
        refreshTracks()
    }

    func selectSubtitleTrack(id: Int) {
        player.currentVideoSubTitleIndex = Int32(id)
        refreshTracks()
    }

    private func refreshTracks() {
        func makeTracks(names: [Any]?, ids: [Any]?) -> [MediaTrack] {
            guard let names, let ids, names.count == ids.count else { return [] }
            return zip(names, ids).compactMap { name, id in
                guard let id = (id as? NSNumber)?.intValue else { return nil }
                let label = (name as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Track \(id)"
                return MediaTrack(id: id, name: label)
            }
        }
        var next = MediaTracks()
        next.audio = makeTracks(names: player.audioTrackNames, ids: player.audioTrackIndexes)
        next.subtitles = makeTracks(names: player.videoSubTitlesNames, ids: player.videoSubTitlesIndexes)
        next.currentAudioID = next.audio.isEmpty ? nil : Int(player.currentAudioTrackIndex)
        next.currentSubtitleID = next.subtitles.isEmpty ? nil : Int(player.currentVideoSubTitleIndex)
        tracks = next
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
        refreshTracks()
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
        case .error: return .failed(Self.openFailureMessage)
        case .esAdded: return state
        @unknown default: return state
        }
    }
}

// VLCKit 3 delivers delegate callbacks on the main thread.
extension VLCPlaybackEngine: @preconcurrency VLCMediaPlayerDelegate {
    func mediaPlayerStateChanged(_ aNotification: Notification) {
        let vlcState = player.state
        if awaitingNewMedia {
            // Ignore the previous media's teardown notifications.
            if vlcState == .stopped || vlcState == .ended { return }
            awaitingNewMedia = false
        }
        let previous = state
        var next = mapState(vlcState)
        if next == .playing { currentMediaPlayed = true }
        // libVLC often reports an unreachable/refused stream as stopped/ended
        // rather than error: if it never played and we didn't stop it, it failed.
        if (vlcState == .stopped || vlcState == .ended), !stopRequested, !currentMediaPlayed {
            next = .failed(Self.openFailureMessage)
        }
        state = next
        if state == .playing, previous != .playing {
            // libVLC creates the audio output lazily; re-apply user settings.
            player.audio?.volume = Int32(desiredVolume)
            player.audio?.isMuted = desiredMute
        }
        if vlcState == .esAdded { refreshTracks() }
        if case .failed = state { stopStatsTimer() }
        if state == .ended { stopStatsTimer() }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        guard !awaitingNewMedia else { return }
        if player.isPlaying { currentMediaPlayed = true }
        if state != .playing, player.isPlaying { state = .playing }
    }
}
