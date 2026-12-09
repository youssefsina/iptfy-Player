import Foundation
import SwiftData

/// Movies & Series foundation (Phase 2). The browsing UI is Phase 3; these
/// are the provider interfaces it will use: catalog pages from the store,
/// details fetched on demand, play URLs built at play time from the
/// Keychain, and resume positions keyed like favorites ("m:<id>", "e:<id>").
extension PlaylistLibrary {
    /// A fetch-on-demand client for an Xtream playlist (details, EPG).
    func xtreamClient(for id: UUID, transport: PlaylistDownloading = URLSessionPlaylistDownloader()) -> (any XtreamAPI)? {
        guard let login = xtreamLogin(for: id) else { return nil }
        return XtreamAPIClient(login: login, transport: transport)
    }

    func movieCategories(_ playlistID: UUID) async throws -> [ContentCategorySummary] {
        guard let generation = playlist(playlistID)?.currentGeneration, generation > 0 else { return [] }
        return try await database.contentCategories(playlistID: playlistID, generation: generation, kind: .movie)
    }

    func seriesCategories(_ playlistID: UUID) async throws -> [ContentCategorySummary] {
        guard let generation = playlist(playlistID)?.currentGeneration, generation > 0 else { return [] }
        return try await database.contentCategories(playlistID: playlistID, generation: generation, kind: .series)
    }

    func movies(_ playlistID: UUID, categoryID: String? = nil, search: String = "", offset: Int = 0, limit: Int = 200) async throws -> [MovieSummary] {
        guard let generation = playlist(playlistID)?.currentGeneration, generation > 0 else { return [] }
        return try await database.movies(playlistID: playlistID, generation: generation, categoryID: categoryID,
                                         search: search, offset: offset, limit: limit)
    }

    func series(_ playlistID: UUID, categoryID: String? = nil, search: String = "", offset: Int = 0, limit: Int = 200) async throws -> [SeriesSummary] {
        guard let generation = playlist(playlistID)?.currentGeneration, generation > 0 else { return [] }
        return try await database.series(playlistID: playlistID, generation: generation, categoryID: categoryID,
                                         search: search, offset: offset, limit: limit)
    }

    /// Play URL of a movie (built now, never stored or logged).
    func movieURL(_ movie: MovieSummary, containerExtension: String? = nil) throws -> URL {
        guard let login = xtreamLogin(for: movie.playlistID) else { throw PlaylistImportError.secureStorage }
        return login.server.movieStreamURL(login.credentials, streamID: movie.streamID,
                                           containerExtension: containerExtension ?? movie.containerExtension ?? "mp4")
    }

    /// Play URL of an episode from `seriesInfo`.
    func episodeURL(_ episode: XtreamEpisode, playlistID: UUID) throws -> URL {
        guard let login = xtreamLogin(for: playlistID) else { throw PlaylistImportError.secureStorage }
        return login.server.episodeStreamURL(login.credentials, episodeID: episode.id,
                                             containerExtension: episode.containerExtension ?? "mp4")
    }

    // MARK: Playback progress & resume

    /// Considered finished past this fraction (credits).
    static let finishedFraction = 0.95
    /// Positions shorter than this aren't worth resuming.
    static let minimumResumeSeconds = 30.0

    func saveProgress(playlistID: UUID, contentKey: String, title: String, position: Double, duration: Double?) {
        guard position.isFinite, position >= 0 else { return }
        var descriptor = FetchDescriptor<PlaybackProgress>(predicate: #Predicate { $0.playlistID == playlistID && $0.contentKey == contentKey })
        descriptor.fetchLimit = 1
        let finished = duration.map { $0 > 0 && position / $0 >= Self.finishedFraction } ?? false
        if let existing = try? context.fetch(descriptor).first {
            existing.positionSeconds = position
            if let duration, duration.isFinite, duration > 0 { existing.durationSeconds = duration }
            existing.isFinished = finished
            existing.title = title
            existing.updatedAt = .now
        } else {
            let progress = PlaybackProgress(playlistID: playlistID, contentKey: contentKey, title: title,
                                            positionSeconds: position, durationSeconds: duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
            progress.isFinished = finished
            context.insert(progress)
        }
        save()
    }

    /// Where to resume, or nil to start from the beginning.
    func resumePosition(playlistID: UUID, contentKey: String) -> Double? {
        var descriptor = FetchDescriptor<PlaybackProgress>(predicate: #Predicate { $0.playlistID == playlistID && $0.contentKey == contentKey })
        descriptor.fetchLimit = 1
        guard let progress = try? context.fetch(descriptor).first, !progress.isFinished,
              progress.positionSeconds >= Self.minimumResumeSeconds else { return nil }
        return progress.positionSeconds
    }

    func clearProgress(playlistID: UUID, contentKey: String) {
        try? context.delete(model: PlaybackProgress.self, where: #Predicate { $0.playlistID == playlistID && $0.contentKey == contentKey })
        save()
    }
}
