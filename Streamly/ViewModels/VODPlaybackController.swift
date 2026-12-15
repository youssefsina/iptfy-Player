import AppKit
import Foundation
import Observation

/// A movie or episode to play.
struct VODItem: Equatable, Sendable {
    var playlistID: UUID
    /// "m:<stream_id>" or "e:<episode_id>".
    var key: String
    var kind: LibraryItemKind
    var title: String
    var subtitle: String?
    var artworkURL: URL?
    var containerExtension: String?
    /// Movies: `stream_id`.
    var streamID: Int?
    /// Movies classified from M3U playlists.
    var sealedURL: Data?
    var durationHint: Double?
    // Episodes
    var seriesKey: String?
    var seriesTitle: String?
    var seasonNumber: Int?
    var episodeNumber: Int?

    var ref: ChannelRef { ChannelRef(playlistID: playlistID, key: key) }

    static func movie(_ item: CatalogItem, duration: Double? = nil) -> VODItem {
        VODItem(playlistID: item.playlistID, key: item.key, kind: .movie, title: item.title,
                subtitle: item.year.map(String.init), artworkURL: item.artworkURL, containerExtension: item.containerExtension,
                streamID: item.providerID, sealedURL: item.sealedURL, durationHint: duration)
    }

    static func episode(_ episode: EpisodeItem, series: CatalogItem) -> VODItem {
        VODItem(playlistID: series.playlistID, key: episode.key, kind: .episode, title: episode.episode.title,
                subtitle: "\(series.title) · \(episode.code)",
                artworkURL: ArtworkURL.validated(episode.episode.imageURL) ?? series.artworkURL,
                containerExtension: episode.episode.containerExtension,
                durationHint: episode.episode.durationSeconds.map(Double.init),
                seriesKey: series.key, seriesTitle: series.title, seasonNumber: episode.seasonNumber,
                episodeNumber: episode.displayNumber)
    }
}

/// Owns the movie/episode playback session on top of `PlayerViewModel`:
/// builds the URL at play time, resumes, saves progress periodically and
/// on pause/stop/switch/close/quit (never every second), detects completion
/// and runs the next-episode countdown. One stream at a time: every start
/// goes through the single engine, which tears the previous one down.
@MainActor
@Observable
final class VODPlaybackController {
    let library: PlaylistLibrary
    let player: PlayerViewModel
    let settings: AppSettings

    private(set) var item: VODItem?
    /// Seasons of the playing series (for previous/next).
    private(set) var seasons: [SeasonItem] = []
    private(set) var series: CatalogItem?
    /// Seconds left before the next episode starts (nil = no countdown).
    private(set) var countdown: Int?
    /// The episode offered after the current one ends.
    private(set) var upNext: EpisodeItem?
    /// The current item played to the end.
    private(set) var didFinish = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var lastSavedPosition: Double = -1
    @ObservationIgnored private var lastState: PlaybackState = .idle
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored private var watchedSeconds: Double = 0
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?
    /// Called when VOD playback takes the engine (Live TV forgets its channel).
    @ObservationIgnored var onStart: (@MainActor () -> Void)?

    init(library: PlaylistLibrary, player: PlayerViewModel, settings: AppSettings) {
        self.library = library
        self.player = player
        self.settings = settings
        player.onEngineUpdate = { [weak self] in self?.engineDidUpdate() }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveProgress() }
        }
    }

    var isActive: Bool { item != nil }

    var previousEpisode: EpisodeItem? {
        guard let item, item.kind == .episode else { return nil }
        return EpisodeNavigator.previous(before: String(item.key.dropFirst(2)), in: seasons)
    }

    var nextEpisode: EpisodeItem? {
        guard let item, item.kind == .episode else { return nil }
        return EpisodeNavigator.next(after: String(item.key.dropFirst(2)), in: seasons)
    }

    // MARK: Starting

    /// Plays a movie or episode from `position` (nil = from the beginning).
    func play(_ next: VODItem, from position: Double?, seasons: [SeasonItem] = [], series: CatalogItem? = nil) {
        saveProgress()
        cancelCountdown()
        errorMessage = nil
        let url: URL
        do {
            url = try makeURL(next)
        } catch {
            errorMessage = "This title's address couldn't be unlocked from the Keychain. Refresh the playlist and try again."
            item = next
            player.stop()
            return
        }
        if !seasons.isEmpty { self.seasons = seasons } else if next.kind == .movie { self.seasons = [] }
        if let series { self.series = series } else if next.kind == .movie { self.series = nil }
        item = next
        didFinish = false
        upNext = nil
        lastSavedPosition = position ?? 0
        watchedSeconds = 0
        lastTick = nil
        onStart?()
        player.play(NowPlaying(id: "\(next.playlistID.uuidString)/\(next.key)", title: next.title, subtitle: next.subtitle,
                               url: url, logoURL: next.artworkURL, kind: .onDemand, startAt: position, playlistID: next.playlistID))
        library.recordPlayback(LibraryEntry(playlistID: next.playlistID, key: next.key, kind: next.kind, title: next.title,
                                            subtitle: next.subtitle, artworkURL: next.artworkURL, seriesKey: next.seriesKey))
        startPeriodicSaving()
    }

    func playEpisode(_ episode: EpisodeItem, from position: Double? = nil) {
        guard let series else { return }
        play(.episode(episode, series: series), from: position)
    }

    func playNextEpisode() {
        guard let next = upNext ?? nextEpisode else { return }
        playEpisode(next, from: resumePosition(for: next.key))
    }

    func playPreviousEpisode() {
        guard let previous = previousEpisode else { return }
        playEpisode(previous, from: resumePosition(for: previous.key))
    }

    private func resumePosition(for key: String) -> Double? {
        guard let item else { return nil }
        return library.resumePosition(playlistID: item.playlistID, contentKey: key)
    }

    private func makeURL(_ item: VODItem) throws -> URL {
        if item.kind == .episode {
            return try library.episodeURL(id: String(item.key.dropFirst(2)), containerExtension: item.containerExtension,
                                          playlistID: item.playlistID)
        }
        if let sealed = item.sealedURL {
            guard let stored = try library.secrets.secrets(for: item.playlistID) else { throw PlaylistImportError.secureStorage }
            return try stored.cipher.open(sealed)
        }
        guard let login = library.xtreamLogin(for: item.playlistID), let streamID = item.streamID else {
            throw PlaylistImportError.secureStorage
        }
        return login.server.movieStreamURL(login.credentials, streamID: streamID,
                                           containerExtension: PlaylistLibrary.safeExtension(item.containerExtension))
    }

    // MARK: Closing

    /// Saves the position, stops the stream and dismisses the player.
    func close() {
        saveProgress()
        cancelCountdown()
        saveTask?.cancel()
        saveTask = nil
        let wasPlaying = item != nil
        item = nil
        if wasPlaying { player.stop() }
        upNext = nil
        didFinish = false
        errorMessage = nil
    }

    func togglePlayPause() {
        player.togglePlayPause()
        if player.state == .paused { saveProgress() }
    }

    // MARK: Progress

    private func engineDidUpdate() {
        guard let item else { return }
        let state = player.state
        let now = Date()
        if lastState == .playing, let lastTick { watchedSeconds += min(2, now.timeIntervalSince(lastTick)) }
        lastTick = now
        let previous = lastState
        lastState = state
        guard state != previous else { return }
        switch state {
        case .paused, .stopped:
            if previous == .playing { saveProgress() }
        case .ended:
            finish(item)
        case .failed:
            // Keep the last good position so Retry/Resume continue from it.
            if previous == .playing { saveProgress() }
        default:
            break
        }
    }

    private func startPeriodicSaving() {
        saveTask?.cancel()
        let interval = library.progressPolicy.saveInterval
        saveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                if self.player.state == .playing,
                   abs(self.player.position - self.lastSavedPosition) >= self.library.progressPolicy.minimumChange {
                    self.saveProgress()
                }
            }
        }
    }

    /// Writes the current position (ignored for accidental short plays).
    func saveProgress(reachedEnd: Bool = false) {
        guard let item, !didFinish || reachedEnd else { return }
        let position = player.position
        // Nothing reported yet (still opening): keep what's stored.
        guard reachedEnd || position > 0 else { return }
        let duration = player.duration ?? item.durationHint
        library.recordProgress(ProgressUpdate(
            playlistID: item.playlistID, key: item.key, kind: item.kind, title: item.title, subtitle: item.subtitle,
            artworkURL: item.artworkURL, position: position, duration: duration, watchedSeconds: watchedSeconds,
            reachedEnd: reachedEnd, seriesKey: item.seriesKey, seasonNumber: item.seasonNumber,
            episodeNumber: item.episodeNumber, containerExtension: item.containerExtension
        ))
        lastSavedPosition = position
    }

    private func finish(_ item: VODItem) {
        saveProgress(reachedEnd: true)
        didFinish = true
        guard item.kind == .episode, let next = nextEpisode else { return }
        upNext = next
        if settings.autoPlayNextEpisode { startCountdown(seconds: settings.nextEpisodeCountdown) }
    }

    // MARK: Next-episode countdown

    func startCountdown(seconds: Int) {
        countdownTask?.cancel()
        countdown = max(1, seconds)
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, let remaining = self.countdown else { return }
                if remaining <= 1 {
                    self.countdown = nil
                    self.playNextEpisode()
                    return
                }
                self.countdown = remaining - 1
            }
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }
}
