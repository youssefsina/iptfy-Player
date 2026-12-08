import AppKit
import Observation

@MainActor
@Observable
final class PlayerViewModel {
    private(set) var state: PlaybackState = .idle
    private(set) var diagnostics = PlaybackDiagnostics()
    private(set) var currentStream: TestStream?

    var volume: Double = 80 {
        didSet { engine.volume = Int(volume) }
    }

    @ObservationIgnored private let engine: PlaybackEngine

    init(engine: PlaybackEngine) {
        self.engine = engine
        engine.volume = Int(volume)
        engine.onChange = { [weak self] in self?.syncFromEngine() }
    }

    var videoView: NSView { engine.videoView }

    var isPlaying: Bool { state == .playing }

    var canControl: Bool { currentStream != nil }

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
        currentStream = stream
        engine.play(url: stream.url)
        syncFromEngine()
    }

    func togglePlayPause() {
        switch state {
        case .playing, .buffering: engine.pause()
        case .paused: engine.resume()
        case .stopped, .ended, .failed, .idle, .opening:
            if let currentStream { engine.play(url: currentStream.url) }
        }
        syncFromEngine()
    }

    func stop() {
        engine.stop()
        syncFromEngine()
    }

    private func syncFromEngine() {
        state = engine.state
        diagnostics = engine.diagnostics
    }
}
