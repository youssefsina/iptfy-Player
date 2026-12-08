import AppKit
@testable import Streamly

@MainActor
final class MockPlaybackEngine: PlaybackEngine {
    var state: PlaybackState = .idle
    var diagnostics = PlaybackDiagnostics()
    var tracks = MediaTracks()
    var volume = 0
    var isMuted = false
    var onChange: (@MainActor () -> Void)?
    let videoView = NSView()

    private(set) var playedURLs: [URL] = []
    private(set) var pauseCount = 0
    private(set) var resumeCount = 0
    private(set) var stopCount = 0
    private(set) var selectedAudioIDs: [Int] = []
    private(set) var selectedSubtitleIDs: [Int] = []
    /// Number of streams the engine would hold open right now (must stay ≤ 1).
    private(set) var openStreams = 0
    private(set) var maxConcurrentStreams = 0

    func play(url: URL) {
        // Mirrors the real engine: tear down before opening the next stream.
        openStreams = 0
        playedURLs.append(url)
        openStreams += 1
        maxConcurrentStreams = max(maxConcurrentStreams, openStreams)
        state = .opening
        onChange?()
    }

    func pause() { pauseCount += 1; state = .paused; onChange?() }
    func resume() { resumeCount += 1; state = .playing; onChange?() }
    func stop() { stopCount += 1; openStreams = 0; state = .stopped; onChange?() }
    func selectAudioTrack(id: Int) { selectedAudioIDs.append(id); tracks.currentAudioID = id; onChange?() }
    func selectSubtitleTrack(id: Int) { selectedSubtitleIDs.append(id); tracks.currentSubtitleID = id; onChange?() }

    /// Simulates the engine reporting a new state asynchronously.
    func emit(_ newState: PlaybackState) { state = newState; onChange?() }

    func emit(tracks newTracks: MediaTracks) { tracks = newTracks; onChange?() }
}
