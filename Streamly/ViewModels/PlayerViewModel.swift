import AppKit
import Observation

/// What the player is showing. Holds the decrypted stream URL in memory only.
struct NowPlaying: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Live channel or sample stream: no timeline.
        case live
        /// Movie or episode: seekable timeline, resume.
        case onDemand
    }

    var id: String
    var title: String
    var subtitle: String?
    var url: URL
    var logoURL: URL?
    var number: Int?
    var kind: Kind = .live
    /// Resume position for on-demand media.
    var startAt: Double? = nil
    /// The playlist it comes from (account notices on failure).
    var playlistID: UUID? = nil
}

@MainActor
@Observable
final class PlayerViewModel {
    private(set) var state: PlaybackState = .idle
    private(set) var diagnostics = PlaybackDiagnostics()
    private(set) var tracks = MediaTracks()
    private(set) var nowPlaying: NowPlaying?
    /// Set when a sample `TestStream` is playing.
    private(set) var currentStream: TestStream?

    var volume: Double = 80 {
        didSet { engine.volume = Int(volume) }
    }

    var isMuted = false {
        didSet { engine.isMuted = isMuted }
    }

    var rate: Float = 1 {
        didSet { engine.rate = rate }
    }

    var aspect: VideoAspect = .automatic {
        didSet { engine.aspect = aspect }
    }

    /// Give up on a stream that never starts after this long.
    @ObservationIgnored var openingTimeout: Duration = .seconds(30)
    /// Reconnect streams that drop after they started (Settings ▸ Playback).
    @ObservationIgnored var autoReconnect = true
    @ObservationIgnored var reconnectPolicy = ReconnectPolicy()
    /// Network buffer in ms for the next stream (Settings ▸ Playback).
    @ObservationIgnored var networkCachingMilliseconds = 1500
    /// Remembered track languages ("" = stream default; subtitles also "off").
    @ObservationIgnored var preferredAudioLanguage = ""
    @ObservationIgnored var preferredSubtitleLanguage = ""
    /// Called when the user picks a track, with its language token, so the
    /// choice is remembered for the next streams.
    @ObservationIgnored var onTrackPreferenceChange: (@MainActor (_ isAudio: Bool, _ token: String) -> Void)?
    /// Current settings, read at every start (overrides the properties above).
    @ObservationIgnored var preferences: (@MainActor () -> PlaybackPreferences)?
    /// 1-based reconnection attempt in progress, nil when not reconnecting.
    private(set) var reconnectAttempt: Int?
    /// Reconnections done for the current item (shown in stream information).
    private(set) var reconnectCount = 0
    /// Called after every engine update (the VOD controller tracks progress with it).
    @ObservationIgnored var onEngineUpdate: (@MainActor () -> Void)?

    static let rateChoices: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    @ObservationIgnored private let engine: PlaybackEngine
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var stallMonitor: Task<Void, Never>?
    /// The current item reached `.playing` at least once.
    @ObservationIgnored private var hasPlayed = false
    @ObservationIgnored private var stopRequested = false
    @ObservationIgnored private var attempts = 0
    @ObservationIgnored private var playingSince: ContinuousClock.Instant?
    @ObservationIgnored private var lastProgress: (signature: [Double], at: ContinuousClock.Instant)?
    @ObservationIgnored private var sleptLiveItem: (item: NowPlaying, stream: TestStream?)?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    /// Wait after wake before reopening a live stream (network comes back).
    @ObservationIgnored var wakeDelay: Duration = .seconds(3)
    @ObservationIgnored private var appliedAudioPreference = false
    @ObservationIgnored private var appliedSubtitlePreference = false

    init(engine: PlaybackEngine) {
        self.engine = engine
        engine.volume = Int(volume)
        engine.onChange = { [weak self] in self?.syncFromEngine() }
    }

    var videoView: NSView { engine.videoView }

    var isPlaying: Bool { state == .playing }

    var canControl: Bool { nowPlaying != nil }

    var isLoading: Bool { state == .opening || state == .buffering }

    var isOnDemand: Bool { nowPlaying?.kind == .onDemand }

    var position: Double { diagnostics.positionSeconds }

    /// Known duration in seconds, or nil (live, or not reported yet).
    var duration: Double? { diagnostics.durationSeconds > 0 ? diagnostics.durationSeconds : nil }

    var canSeek: Bool { isOnDemand && diagnostics.isSeekable && duration != nil }

    /// Provider account problem for a playlist (expired/disabled), shown with
    /// a playback failure so the cause isn't left to guessing.
    @ObservationIgnored var accountNotice: ((UUID) -> String?)?

    var failureMessage: String? {
        guard case .failed(let message) = state else { return nil }
        if let id = nowPlaying?.playlistID, let notice = accountNotice?(id) { return "\(notice)\n\n\(message)" }
        return message
    }

    var statusText: String {
        if let reconnectAttempt {
            return "Reconnecting (attempt \(reconnectAttempt) of \(reconnectPolicy.maxAttempts))…"
        }
        switch state {
        case .idle: return "Select a stream"
        case .opening: return "Opening…"
        case .buffering: return "Buffering…"
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .stopped: return "Stopped"
        case .ended: return "Ended"
        case .failed(let message): return "Error: \(message)"
        }
    }

    func play(_ stream: TestStream) {
        play(NowPlaying(id: "sample:\(stream.id)", title: stream.name, subtitle: "Sample stream", url: stream.url))
        currentStream = stream
    }

    /// Starts a new item. The engine tears down the previous stream first.
    func play(_ item: NowPlaying) {
        attempts = 0
        reconnectCount = 0
        hasPlayed = false
        start(item)
    }

    /// Opens `item`; on reconnects `hasPlayed` is kept so failed attempts
    /// continue the bounded sequence.
    private func start(_ item: NowPlaying) {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = nil
        currentStream = nil
        nowPlaying = item
        tracks = MediaTracks()
        diagnostics = PlaybackDiagnostics()
        stopRequested = false
        playingSince = nil
        lastProgress = nil
        appliedAudioPreference = false
        appliedSubtitlePreference = false
        if rate != 1 { rate = 1 }
        if let current = preferences?() {
            networkCachingMilliseconds = current.networkCachingMilliseconds
            autoReconnect = current.autoReconnect
            preferredAudioLanguage = current.audioLanguage
            preferredSubtitleLanguage = current.subtitleLanguage
        }
        engine.networkCachingMilliseconds = networkCachingMilliseconds
        engine.play(url: item.url, startAt: item.kind == .onDemand ? item.startAt : nil)
        syncFromEngine()
        armWatchdog()
        armStallMonitor()
    }

    func retry() {
        guard var nowPlaying else { return }
        let stream = currentStream
        // On-demand media restarts where it failed.
        if nowPlaying.kind == .onDemand, position > 1 { nowPlaying.startAt = position }
        play(nowPlaying)
        currentStream = stream
    }

    func seek(to seconds: Double) {
        guard canSeek else { return }
        let target = min(max(0, seconds), max(0, (duration ?? seconds) - 1))
        engine.seek(to: target)
        syncFromEngine()
    }

    func skip(by seconds: Double) {
        guard canSeek else { return }
        seek(to: position + seconds)
    }

    func togglePlayPause() {
        switch state {
        case .playing, .buffering: engine.pause()
        case .paused: engine.resume()
        case .stopped, .ended, .failed, .idle, .opening:
            if nowPlaying != nil { retry() }
        }
        syncFromEngine()
    }

    func stop() {
        watchdog?.cancel()
        cancelRecovery()
        stopRequested = true
        engine.stop()
        syncFromEngine()
    }

    /// Stops and forgets the current item (e.g. its playlist was deleted).
    func clear() {
        stop()
        nowPlaying = nil
        currentStream = nil
        state = .idle
    }

    // MARK: - System sleep

    /// Before the Mac sleeps: a live stream is stopped (its connection would
    /// die anyway and the provider's slot is freed) and reopened on wake;
    /// on-demand media is paused (resume reconnects at the same position).
    func systemWillSleep() {
        wakeTask?.cancel()
        guard let item = nowPlaying else { return }
        let active = state == .playing || state == .buffering || state == .opening || reconnectAttempt != nil
        guard active else { return }
        if item.kind == .live {
            sleptLiveItem = (item, currentStream)
            stop()
        } else if state == .playing || state == .buffering {
            engine.pause()
            syncFromEngine()
        }
    }

    func systemDidWake() {
        guard let slept = sleptLiveItem else { return }
        sleptLiveItem = nil
        let delay = wakeDelay
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            // Only if the user didn't start something else meanwhile.
            guard !Task.isCancelled, let self, self.nowPlaying == slept.item, self.state == .stopped else { return }
            self.play(slept.item)
            self.currentStream = slept.stream
        }
    }

    func toggleMute() { isMuted.toggle() }

    func changeVolume(by delta: Double) {
        volume = min(100, max(0, volume + delta))
        if isMuted, delta > 0 { isMuted = false }
    }

    func selectAudioTrack(_ id: Int) {
        engine.selectAudioTrack(id: id)
        appliedAudioPreference = true
        if let track = engine.tracks.audio.first(where: { $0.id == id }), id >= 0 {
            onTrackPreferenceChange?(true, TrackLanguageMatcher.token(for: track.name))
        }
    }

    func selectSubtitleTrack(_ id: Int) {
        engine.selectSubtitleTrack(id: id)
        appliedSubtitlePreference = true
        let token = id < 0 ? TrackLanguagePreference.off
            : engine.tracks.subtitles.first(where: { $0.id == id }).map { TrackLanguageMatcher.token(for: $0.name) }
        if let token { onTrackPreferenceChange?(false, token) }
    }

    /// Applies remembered languages once per item, when the tracks appear.
    private func applyTrackPreferences() {
        if !appliedAudioPreference, tracks.audio.count > 1 {
            appliedAudioPreference = true
            if let track = TrackLanguageMatcher.match(tracks.audio, preference: preferredAudioLanguage),
               track.id != tracks.currentAudioID {
                engine.selectAudioTrack(id: track.id)
            }
        }
        if !appliedSubtitlePreference, !tracks.subtitles.isEmpty {
            appliedSubtitlePreference = true
            if let track = TrackLanguageMatcher.match(tracks.subtitles, preference: preferredSubtitleLanguage),
               track.id != tracks.currentSubtitleID {
                engine.selectSubtitleTrack(id: track.id)
            }
        }
    }

    // MARK: - Recovery

    private func cancelRecovery() {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = nil
        stallMonitor?.cancel()
        stallMonitor = nil
    }

    /// Whether the current state is a drop worth reconnecting.
    private var droppedAfterPlaying: Bool {
        guard hasPlayed, !stopRequested, let nowPlaying else { return false }
        switch state {
        case .failed: return true
        case .stopped: return true
        case .ended:
            // A live stream never "ends"; on-demand media ends early only on a drop.
            guard nowPlaying.kind == .onDemand else { return true }
            guard let duration else { return false }
            return position < duration - 5
        default: return false
        }
    }

    private func scheduleReconnect() {
        guard autoReconnect, reconnectTask == nil, var item = nowPlaying else { return }
        attempts += 1
        guard let delay = reconnectPolicy.delay(forAttempt: attempts) else { return }
        reconnectAttempt = attempts
        if item.kind == .onDemand, position > 1 { item.startAt = position }
        let stream = currentStream
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.reconnectCount += 1
            self.start(item)
            self.currentStream = stream
        }
    }

    /// Live streams can stall without an error (the connection hangs).
    private func armStallMonitor() {
        stallMonitor?.cancel()
        guard nowPlaying?.kind == .live else { return }
        let policy = reconnectPolicy
        stallMonitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: min(policy.stallTimeout / 3, .seconds(5)))
                guard !Task.isCancelled, let self else { return }
                guard self.state == .playing || self.state == .buffering, self.hasPlayed,
                      let last = self.lastProgress else { continue }
                if ContinuousClock.now - last.at >= policy.stallTimeout {
                    self.stallMonitor = nil
                    // The engine reports "stopped"; the sync schedules a reconnect.
                    self.engine.stop()
                    if self.reconnectTask == nil { self.state = .failed("The stream stopped sending data.") }
                    return
                }
            }
        }
    }

    private func trackProgress() {
        let signature = [diagnostics.positionSeconds, Double(diagnostics.decodedVideoFrames), Double(diagnostics.decodedAudioBlocks)]
        if lastProgress?.signature != signature {
            lastProgress = (signature, .now)
        }
        if state == .playing {
            if playingSince == nil { playingSince = .now }
            if attempts > 0, let since = playingSince, ContinuousClock.now - since >= reconnectPolicy.stableAfter {
                attempts = 0
            }
        } else {
            playingSince = nil
        }
    }

    private func armWatchdog() {
        watchdog?.cancel()
        let timeout = openingTimeout
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self, self.isLoading else { return }
            self.engine.stop()
            self.state = .failed("The stream didn't start in time. The channel may be offline or the connection too slow.")
        }
    }

    private func syncFromEngine() {
        state = engine.state
        diagnostics = engine.diagnostics
        tracks = engine.tracks
        if !isLoading { watchdog?.cancel() }
        if state == .playing {
            hasPlayed = true
            reconnectAttempt = nil
        }
        trackProgress()
        applyTrackPreferences()
        if droppedAfterPlaying, reconnectTask == nil {
            if autoReconnect, attempts < reconnectPolicy.maxAttempts {
                scheduleReconnect()
            }
        }
        onEngineUpdate?()
    }
}
