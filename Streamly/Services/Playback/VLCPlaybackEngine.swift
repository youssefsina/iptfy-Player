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
    /// libVLC says "playing" as soon as its input runs, even when the server
    /// sent something that isn't media (an HTML page from a refusing provider,
    /// garbage): playback only counts once a picture or audio was decoded.
    private var currentMediaDecoded = false
    private var undecodedPlayingSince: Date?
    /// How long libVLC may "play" without decoding anything before it fails.
    static let undecodedTimeout: TimeInterval = 8
    static let notPlayableMessage = "The server answered, but not with a playable stream. The provider may have refused the request (for example, an expired account), or the format isn't supported."
    /// Whether the current stop was requested by us (vs. libVLC giving up).
    private var stopRequested = false
    private var desiredVolume = 100
    private var desiredMute = false
    private var desiredRate: Float = 1
    /// Resume position to enforce once the media is playing and seekable
    /// (`start-time` isn't honored by every demuxer, e.g. some HLS streams).
    private var pendingStart: Double?
    /// Set by `pause()`: libVLC also reports "paused" on its own when some
    /// on-demand streams (HLS) reach their end.
    private var pauseRequested = false
    /// Bytes read at the last bitrate sample.
    private var lastReadSample: (bytes: Int64, time: Date)?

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


    /// `headless`: dummy audio and video outputs (no sound, no picture), for
    /// non-interactive checks that must not disturb the user.
    init(headless: Bool = false) {
        vlcVideoView = VLCVideoView(frame: .zero)
        vlcVideoView.backColor = .black
        vlcVideoView.fillScreen = false
        if headless {
            player = VLCMediaPlayer(library: VLCLibrary(options: ["--aout=dummy", "--vout=dummy", "--no-video-title-show"]))
        } else {
            player = VLCMediaPlayer(videoView: vlcVideoView)
        }
        super.init()
        player.delegate = self
    }

    var rate: Float {
        get { desiredRate }
        set {
            desiredRate = max(0.25, min(4, newValue))
            player.rate = desiredRate
        }
    }

    var aspect: VideoAspect = .automatic {
        didSet { applyAspect() }
    }

    var networkCachingMilliseconds = 1500

    func play(url: URL, startAt: Double?) {
        // Tear down the previous stream first: VLCMediaPlayer.stop() joins the
        // input thread, so its network connection is closed before we open
        // the next one (never two concurrent stream connections).
        if player.media != nil {
            player.stop()
        }
        let media = VLCMedia(url: url)
        // Network caching in ms; IPTV streams benefit from a little headroom.
        media.addOptions(["network-caching": max(200, min(20_000, networkCachingMilliseconds))])
        pendingStart = nil
        if let startAt, startAt.isFinite, startAt > 1 {
            media.addOption(":start-time=\(String(format: "%.1f", startAt))")
            pendingStart = startAt
        }
        player.media = media
        diagnostics = PlaybackDiagnostics()
        tracks = MediaTracks()
        lastReadSample = nil
        awaitingNewMedia = true
        pauseRequested = false
        currentMediaPlayed = false
        currentMediaDecoded = false
        undecodedPlayingSince = nil
        // libVLC keeps showing the previous media's last picture: keep the
        // surface transparent (black container) until this media decodes video.
        vlcVideoView.alphaValue = 0
        stopRequested = false
        state = .opening
        player.play()
        startStatsTimer()
    }

    /// Seeks to the pending resume position once possible.
    private func applyPendingStart() {
        guard let target = pendingStart, player.isPlaying, player.isSeekable else { return }
        pendingStart = nil
        let current = (player.time.value?.doubleValue ?? 0) / 1000
        if current < target - 3 {
            player.time = VLCTime(int: Int32(clamping: Int(target * 1000)))
        }
    }

    func pause() {
        guard player.isPlaying else { return }
        pauseRequested = true
        player.pause()
    }

    func resume() {
        pauseRequested = false
        if state == .ended, player.isSeekable { player.time = VLCTime(int: 0) }
        player.play()
    }

    /// Whether the position is within the last moments of a known duration.
    private var isAtEnd: Bool {
        let length = (player.media?.length.value?.doubleValue ?? 0) / 1000
        let position = (player.time.value?.doubleValue ?? 0) / 1000
        return length > 0 && position >= length - 2
    }

    func stop() {
        pendingStart = nil
        awaitingNewMedia = false
        stopRequested = true
        player.stop()
        // Release the media (and its demuxer/network state) right away.
        player.media = nil
        stopStatsTimer()
        tracks = MediaTracks()
        state = .stopped
    }

    func seek(to seconds: Double) {
        guard player.media != nil, player.isSeekable, seconds.isFinite else { return }
        var target = max(0, seconds)
        if diagnostics.durationSeconds > 0 { target = min(target, max(0, diagnostics.durationSeconds - 1)) }
        player.time = VLCTime(int: Int32(clamping: Int(target * 1000)))
        diagnostics.positionSeconds = target
    }

    private func applyAspect() {
        switch aspect {
        case .automatic:
            vlcVideoView.fillScreen = false
            player.videoAspectRatio = nil
        case .fill:
            player.videoAspectRatio = nil
            vlcVideoView.fillScreen = true
        case .ratio16x9, .ratio4x3, .ratio21x9:
            vlcVideoView.fillScreen = false
            // libVLC copies the string.
            let text = strdup(aspect.rawValue)
            player.videoAspectRatio = text
            free(text)
        }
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
        next.durationSeconds = max(0, (player.media?.length.value?.doubleValue ?? 0) / 1000)
        next.isSeekable = player.isSeekable
        if let stats = player.media?.statistics {
            next.decodedVideoFrames = Int(stats.decodedVideo)
            next.displayedPictures = Int(stats.displayedPictures)
            next.decodedAudioBlocks = Int(stats.decodedAudio)
            next.playedAudioBuffers = Int(stats.playedAudioBuffers)
            next.lostPictures = Int(stats.lostPictures)
            // Bitrate from the bytes read since the last sample (libVLC's own
            // bitrate field stays 0 for many HLS streams).
            let now = Date()
            let read = max(Int64(stats.readBytes), Int64(stats.demuxReadBytes))
            if let last = lastReadSample, read >= last.bytes {
                let seconds = now.timeIntervalSince(last.time)
                if seconds >= 1.5 {
                    let kbps = Double(read - last.bytes) * 8 / 1000 / seconds
                    next.inputBitrateKbps = next.inputBitrateKbps == 0 ? kbps : next.inputBitrateKbps * 0.6 + kbps * 0.4
                    lastReadSample = (read, now)
                }
            } else {
                lastReadSample = (read, now)
            }
        }
        let missingInfo = next.videoCodec == nil || next.audioCodec == nil || next.frameRate == 0 || next.audioChannels == 0
        if missingInfo, let info = player.media?.tracksInformation {
            for case let track as [String: Any] in info {
                let type = track[VLCMediaTracksInformationType] as? String
                let codec = (track[VLCMediaTracksInformationCodec] as? NSNumber).flatMap { CodecName.describe(fourCC: $0.uint32Value) }
                if type == VLCMediaTracksInformationTypeVideo {
                    next.videoCodec = next.videoCodec ?? codec
                    let rate = (track[VLCMediaTracksInformationFrameRate] as? NSNumber)?.doubleValue ?? 0
                    let denominator = (track[VLCMediaTracksInformationFrameRateDenominator] as? NSNumber)?.doubleValue ?? 0
                    if rate > 0, denominator > 0 { next.frameRate = rate / denominator }
                } else if type == VLCMediaTracksInformationTypeAudio {
                    next.audioCodec = next.audioCodec ?? codec
                    next.audioChannels = max(next.audioChannels, (track[VLCMediaTracksInformationAudioChannelsNumber] as? NSNumber)?.intValue ?? 0)
                    next.audioSampleRate = max(next.audioSampleRate, (track[VLCMediaTracksInformationAudioRate] as? NSNumber)?.intValue ?? 0)
                }
            }
        }
        diagnostics = next
        refreshTracks()
        checkDecoded()
        if pendingStart != nil { applyPendingStart() }
    }

    private func mapState(_ vlcState: VLCMediaPlayerState) -> PlaybackState {
        switch vlcState {
        case .opening: return .opening
        // libVLC reports "buffering" repeatedly during normal playback, and
        // also right after a pause (it keeps filling its cache): a pause the
        // user asked for stays a pause until `resume()`.
        case .buffering:
            if pauseRequested { return .paused }
            return player.isPlaying ? .playing : .buffering
        case .playing: return .playing
        case .paused: return !pauseRequested && player.isSeekable && isAtEnd ? .ended : .paused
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
        if next == .playing {
            if currentMediaDecoded {
                currentMediaPlayed = true
            } else {
                // Running but nothing decoded yet: still loading (see checkDecoded).
                if undecodedPlayingSince == nil { undecodedPlayingSince = Date() }
                next = .buffering
            }
        }
        // libVLC often reports an unreachable/refused stream as stopped/ended
        // (or paused) rather than error: if it never played and we didn't stop
        // or pause it, it failed.
        let endedByItself = vlcState == .stopped || vlcState == .ended || (vlcState == .paused && !pauseRequested)
        if endedByItself, !stopRequested, !currentMediaPlayed {
            next = .failed(undecodedPlayingSince == nil ? Self.openFailureMessage : Self.notPlayableMessage)
        }
        state = next
        if state == .playing, previous != .playing { didStartPlaying() }
        if vlcState == .esAdded { refreshTracks() }
        if case .failed = state { stopStatsTimer() }
        if state == .ended { stopStatsTimer() }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        guard !awaitingNewMedia else { return }
        checkDecoded()
        guard currentMediaDecoded else { return }
        if player.isPlaying { currentMediaPlayed = true }
        if state != .playing, player.isPlaying, !pauseRequested {
            state = .playing
            didStartPlaying()
        }
    }

    /// First decoded picture or audio: the stream really plays. libVLC
    /// "playing" for too long without either: the server didn't send media.
    private func checkDecoded() {
        if vlcVideoView.alphaValue == 0, !awaitingNewMedia, let stats = player.media?.statistics, stats.displayedPictures > 0 || stats.decodedVideo > 0 {
            vlcVideoView.alphaValue = 1
        }
        guard !currentMediaDecoded, !awaitingNewMedia, !stopRequested else { return }
        if let stats = player.media?.statistics, stats.decodedVideo > 0 || stats.decodedAudio > 0 {
            currentMediaDecoded = true
            if player.isPlaying, !pauseRequested, state == .buffering || state == .opening {
                currentMediaPlayed = true
                state = .playing
                didStartPlaying()
            }
            return
        }
        if let since = undecodedPlayingSince, Date().timeIntervalSince(since) > Self.undecodedTimeout {
            stopRequested = true
            player.stop()
            player.media = nil
            stopStatsTimer()
            state = .failed(Self.notPlayableMessage)
        }
    }

    private func didStartPlaying() {
        // libVLC creates the audio output lazily; re-apply user settings.
        player.audio?.volume = Int32(desiredVolume)
        player.audio?.isMuted = desiredMute
        if desiredRate != 1, player.isSeekable { player.rate = desiredRate }
        applyAspect()
    }
}
