import Foundation
import SwiftData

/// Live output format of an Xtream account ("auto" = provider default).
enum LiveOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case automatic = "auto"
    case mpegTS = "ts"
    case hls = "m3u8"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic (Provider Default)"
        case .mpegTS: "MPEG-TS"
        case .hls: "HLS (M3U8)"
        }
    }

    /// Formats offered for an account: automatic plus those the provider
    /// reports (or both, when it doesn't say).
    static func choices(reported: [String]) -> [LiveOutputFormat] {
        let reported = Set(reported.map { $0.lowercased() })
        let concrete = [LiveOutputFormat.mpegTS, .hls].filter { reported.isEmpty || reported.contains($0.rawValue) }
        return [.automatic] + concrete
    }
}

/// Movies & Series: catalog pages from the store, details fetched on demand
/// (and cached), play URLs built at play time from the Keychain (Xtream) or
/// unsealed (M3U), never stored or logged.
extension PlaylistLibrary {
    /// Enabled playlists that have movies or series.
    func vodPlaylists(_ kind: ContentKind) -> [PlaylistInfo] {
        playlists.filter { $0.isEnabled && $0.currentGeneration > 0 && (kind == .movie ? $0.movieCount > 0 : $0.seriesCount > 0) }
    }

    /// A fetch-on-demand client for an Xtream playlist (details, EPG).
    func xtreamClient(for id: UUID) -> (any XtreamAPI)? {
        guard let login = xtreamLogin(for: id) else { return nil }
        return makeXtreamClient(login)
    }

    func xtreamClient(for id: UUID, transport: PlaylistDownloading) -> (any XtreamAPI)? {
        guard let login = xtreamLogin(for: id) else { return nil }
        return XtreamAPIClient(login: login, transport: transport)
    }

    /// The live format to request: the user's choice, or the provider default.
    func resolvedLiveFormat(_ playlistID: UUID) -> String {
        let stored = model(playlistID)?.liveOutputFormat ?? LiveOutputFormat.mpegTS.rawValue
        if stored != LiveOutputFormat.automatic.rawValue { return stored }
        let reported = playlist(playlistID)?.account?.outputFormats ?? []
        return XtreamAccount(isAuthenticated: true, allowedOutputFormats: reported).preferredLiveFormat
    }

    // MARK: Catalog

    func categories(_ kind: ContentKind, playlistID: UUID) async throws -> [ContentCategorySummary] {
        guard let generation = playlist(playlistID)?.currentGeneration, generation > 0 else { return [] }
        return try await database.contentCategories(playlistID: playlistID, generation: generation, kind: kind)
    }

    func movieCategories(_ playlistID: UUID) async throws -> [ContentCategorySummary] {
        try await categories(.movie, playlistID: playlistID)
    }

    func seriesCategories(_ playlistID: UUID) async throws -> [ContentCategorySummary] {
        try await categories(.series, playlistID: playlistID)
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

    /// The live row for a stable key, if the provider still lists it.
    func catalogItem(playlistID: UUID, key: String) async -> CatalogItem? {
        guard let generation = playlist(playlistID)?.currentGeneration, generation > 0 else { return nil }
        return try? await database.catalogItem(playlistID: playlistID, generation: generation, key: key)
    }

    // MARK: Details (on demand, cached)

    /// Provider details of a movie; nil for M3U movies (no details API).
    func movieInfo(_ item: CatalogItem) async throws -> XtreamMovieInfo? {
        guard item.kind == .movie, item.sealedURL == nil, let client = xtreamClient(for: item.playlistID) else { return nil }
        let streamID = item.providerID
        let value = try await details.value(for: VODDetailsCache.key(item.playlistID, item.key)) {
            .movie(try await client.movieInfo(streamID: streamID))
        }
        if case .movie(let info) = value { return info }
        return nil
    }

    func seriesInfo(playlistID: UUID, seriesID: Int) async throws -> XtreamSeriesInfo? {
        guard let client = xtreamClient(for: playlistID) else { return nil }
        let value = try await details.value(for: VODDetailsCache.key(playlistID, "s:\(seriesID)")) {
            .series(try await client.seriesInfo(seriesID: seriesID))
        }
        if case .series(let info) = value { return info }
        return nil
    }

    // MARK: Play URLs (built now, never stored or logged)

    func playURL(for item: CatalogItem, containerExtension: String? = nil) throws -> URL {
        if let sealed = item.sealedURL {
            guard let stored = try secrets.secrets(for: item.playlistID) else { throw PlaylistImportError.secureStorage }
            return try stored.cipher.open(sealed)
        }
        guard let login = xtreamLogin(for: item.playlistID) else { throw PlaylistImportError.secureStorage }
        return login.server.movieStreamURL(login.credentials, streamID: item.providerID,
                                           containerExtension: Self.safeExtension(containerExtension ?? item.containerExtension))
    }

    func movieURL(_ movie: MovieSummary, containerExtension: String? = nil) throws -> URL {
        guard let login = xtreamLogin(for: movie.playlistID) else { throw PlaylistImportError.secureStorage }
        return login.server.movieStreamURL(login.credentials, streamID: movie.streamID,
                                           containerExtension: Self.safeExtension(containerExtension ?? movie.containerExtension))
    }

    func episodeURL(_ episode: XtreamEpisode, playlistID: UUID) throws -> URL {
        try episodeURL(id: episode.id, containerExtension: episode.containerExtension, playlistID: playlistID)
    }

    func episodeURL(id: String, containerExtension: String?, playlistID: UUID) throws -> URL {
        guard let login = xtreamLogin(for: playlistID) else { throw PlaylistImportError.secureStorage }
        return login.server.episodeStreamURL(login.credentials, episodeID: id, containerExtension: Self.safeExtension(containerExtension))
    }

    /// Provider extensions are untrusted: letters/digits only, short.
    nonisolated static func safeExtension(_ ext: String?) -> String {
        guard let ext = ext?.trimmingCharacters(in: .whitespaces).lowercased(), !ext.isEmpty, ext.count <= 8,
              ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return "mp4" }
        return ext
    }

    // MARK: Phase 2 constants (see ProgressPolicy)

    static var finishedFraction: Double { ProgressPolicy.standard.completionFraction }
    static var minimumResumeSeconds: Double { ProgressPolicy.standard.minimumSeconds }
}
