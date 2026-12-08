import AppKit
import Observation

/// What the player is showing. Holds the decrypted stream URL in memory only.
struct NowPlaying: Equatable, Sendable {
    var id: String
    var title: String
    var subtitle: String?
    var url: URL
    var logoURL: URL?
    var number: Int?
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

    /// Give up on a stream that never starts after this long.
    @ObservationIgnored var openingTimeout: Duration = .seconds(30)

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
        engine.play(url: item.url)
        syncFromEngine()
        armWatchdog()
    }

    func retry() {
        guard let nowPlaying else { return }
        let stream = currentStream
        play(nowPlaying)
        currentStream = stream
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
    }
}
