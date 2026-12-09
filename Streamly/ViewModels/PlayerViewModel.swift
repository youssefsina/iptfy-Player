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
    /// Called after every engine update (the VOD controller tracks progress with it).
    @ObservationIgnored var onEngineUpdate: (@MainActor () -> Void)?

    static let rateChoices: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    @ObservationIgnored private let engine: PlaybackEngine
    @ObservationIgnored private var watchdog: Task<Void, Never>?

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

    var failureMessage: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    var statusText: String {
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
        currentStream = nil
        nowPlaying = item
        tracks = MediaTracks()
        diagnostics = PlaybackDiagnostics()
        if rate != 1 { rate = 1 }
        engine.play(url: item.url, startAt: item.kind == .onDemand ? item.startAt : nil)
        syncFromEngine()
        armWatchdog()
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

    func toggleMute() { isMuted.toggle() }

    func changeVolume(by delta: Double) {
        volume = min(100, max(0, volume + delta))
        if isMuted, delta > 0 { isMuted = false }
    }

    func selectAudioTrack(_ id: Int) { engine.selectAudioTrack(id: id) }

    func selectSubtitleTrack(_ id: Int) { engine.selectSubtitleTrack(id: id) }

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
        onEngineUpdate?()
    }
}
