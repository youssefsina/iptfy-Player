import Foundation
import Observation

/// Identifies a movie or series to open, from anywhere (grid, favorites,
/// history, search). Carries what's needed to draw a header immediately.
struct ContentRoute: Hashable, Sendable, Identifiable {
    var id: String { "\(playlistID.uuidString)/\(key)" }
    let playlistID: UUID
    /// "m:<id>" or "s:<id>".
    let key: String
    let kind: ContentKind
    let title: String
    let artworkURL: URL?
    /// The catalog row, when the caller already has it.
    var item: CatalogItem?

    init(_ item: CatalogItem) {
        playlistID = item.playlistID
        key = item.key
        kind = item.kind
        title = item.title
        artworkURL = item.artworkURL
        self.item = item
    }

    init?(_ entry: LibraryEntry) {
        switch entry.kind {
        case .movie: kind = .movie; key = entry.key
        case .series: kind = .series; key = entry.key
        case .episode:
            guard let seriesKey = entry.seriesKey else { return nil }
            kind = .series; key = seriesKey
        case .channel: return nil
        }
        playlistID = entry.playlistID
        title = entry.kind == .episode ? (entry.subtitle?.components(separatedBy: " · ").first ?? entry.title) : entry.title
        artworkURL = entry.kind == .episode ? nil : entry.artworkURL
        item = nil
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Movie details: list metadata immediately, provider details on demand
/// (cached), resume state, favorite.
@MainActor
@Observable
final class MovieDetailViewModel {
    enum Phase: Equatable { case loading, loaded, unavailable }

    let route: ContentRoute
    let library: PlaylistLibrary
    private(set) var item: CatalogItem?
    private(set) var info: XtreamMovieInfo?
    private(set) var phase: Phase = .loading
    /// Set when details couldn't be fetched (list metadata is still shown).
    private(set) var detailsError: String?
    @ObservationIgnored private(set) var loadDuration: Duration?

    init(route: ContentRoute, library: PlaylistLibrary) {
        self.route = route
        self.library = library
        item = route.item
    }

    var title: String { info?.name ?? item?.title ?? route.title }
    var posterURL: URL? { ArtworkURL.validated(info?.posterURL) ?? item?.artworkURL ?? route.artworkURL }
    var backdropURL: URL? { ArtworkURL.validated(info?.backdropURL) ?? posterURL }
    var year: Int? { info?.year ?? item?.year }
    var rating: Double? { info?.rating ?? item?.rating }
    var duration: Double? { info?.durationSeconds.map(Double.init) }
    var progress: ProgressEntry? {
        _ = library.progressRevision
        return library.progress(playlistID: route.playlistID, key: route.key)
    }
    var resumePosition: Double? {
        guard let progress, !progress.isFinished, progress.position >= library.progressPolicy.minimumSeconds else { return nil }
        return progress.position
    }
    var isFavorite: Bool { library.isFavorite(key: route.key, playlistID: route.playlistID) }

    func load() async {
        let clock = ContinuousClock()
        let started = clock.now
        if item == nil { item = await library.catalogItem(playlistID: route.playlistID, key: route.key) }
        guard let item else {
            phase = .unavailable
            return
        }
        phase = .loaded
        do {
            info = try await library.movieInfo(item)
            detailsError = nil
        } catch is CancellationError {
        } catch {
            detailsError = "More details aren't available from the provider right now."
        }
        loadDuration = clock.now - started
    }

    func toggleFavorite() {
        guard let item else { return }
        var entry = LibraryEntry(item)
        if let genre = info?.genre, entry.subtitle == nil {
            entry = LibraryEntry(playlistID: entry.playlistID, key: entry.key, kind: entry.kind, title: entry.title,
                                 subtitle: genre, artworkURL: entry.artworkURL)
        }
        library.toggleFavorite(entry)
    }

    func vodItem() -> VODItem? {
        guard let item else { return nil }
        var vod = VODItem.movie(item, duration: duration)
        if let ext = info?.containerExtension { vod.containerExtension = ext }
        if let poster = posterURL { vod.artworkURL = poster }
        return vod
    }

    func markWatched(_ watched: Bool) {
        guard let item else { return }
        library.setWatched(ProgressUpdate(playlistID: item.playlistID, key: item.key, kind: .movie, title: item.title,
                                          artworkURL: posterURL, position: duration ?? 0, duration: duration), watched: watched)
    }
}

/// Series details with on-demand seasons/episodes.
@MainActor
@Observable
final class SeriesDetailViewModel {
    enum Phase: Equatable { case loading, loaded, unavailable }
    enum EpisodesPhase: Equatable { case loading, loaded, empty, failed(String) }

    let route: ContentRoute
    let library: PlaylistLibrary
    private(set) var item: CatalogItem?
    private(set) var info: XtreamSeriesInfo?
    private(set) var seasons: [SeasonItem] = []
    var selectedSeason: Int?
    private(set) var phase: Phase = .loading
    private(set) var episodesPhase: EpisodesPhase = .loading
    @ObservationIgnored private(set) var loadDuration: Duration?

    init(route: ContentRoute, library: PlaylistLibrary) {
        self.route = route
        self.library = library
        item = route.item
    }

    var title: String { item?.title ?? info?.name ?? route.title }
    var posterURL: URL? { item?.artworkURL ?? ArtworkURL.validated(info?.coverURL) ?? route.artworkURL }
    var backdropURL: URL? { item?.backdropURL ?? posterURL }
    var plot: String? { info?.plot ?? item?.plot }
    var genre: String? { info?.genre ?? item?.genre }
    var cast: String? { info?.cast }
    var isFavorite: Bool { library.isFavorite(key: route.key, playlistID: route.playlistID) }

    var currentSeason: SeasonItem? {
        seasons.first { $0.number == selectedSeason } ?? seasons.first
    }

    var progress: [String: ProgressEntry] {
        _ = library.progressRevision
        return library.episodeProgress(playlistID: route.playlistID, seriesKey: route.key)
    }

    var playTarget: SeriesPlayTarget? {
        EpisodeNavigator.playTarget(seasons: seasons, progress: progress, minimumSeconds: library.progressPolicy.minimumSeconds)
    }

    func load() async {
        let clock = ContinuousClock()
        let started = clock.now
        if item == nil { item = await library.catalogItem(playlistID: route.playlistID, key: route.key) }
        guard let item else {
            phase = .unavailable
            return
        }
        phase = .loaded
        do {
            guard let info = try await library.seriesInfo(playlistID: item.playlistID, seriesID: item.providerID) else {
                episodesPhase = .empty
                return
            }
            self.info = info
            seasons = EpisodeNavigator.seasons(from: info)
            episodesPhase = seasons.isEmpty ? .empty : .loaded
            if selectedSeason == nil || !seasons.contains(where: { $0.number == selectedSeason }) {
                selectedSeason = playTarget?.episode.seasonNumber ?? seasons.first?.number
            }
        } catch is CancellationError {
        } catch {
            episodesPhase = .failed("Seasons and episodes couldn't be loaded from the provider.")
        }
        loadDuration = clock.now - started
    }

    func retryEpisodes() async {
        episodesPhase = .loading
        await load()
    }

    func toggleFavorite() {
        guard let item else { return }
        library.toggleFavorite(LibraryEntry(item))
    }

    func vodItem(_ episode: EpisodeItem) -> VODItem? {
        guard let item else { return nil }
        return .episode(episode, series: item)
    }

    func markWatched(_ episode: EpisodeItem, _ watched: Bool) {
        guard let vod = vodItem(episode) else { return }
        library.setWatched(ProgressUpdate(playlistID: vod.playlistID, key: vod.key, kind: .episode, title: vod.title,
                                          subtitle: vod.subtitle, artworkURL: vod.artworkURL, position: vod.durationHint ?? 0,
                                          duration: vod.durationHint, seriesKey: vod.seriesKey, seasonNumber: vod.seasonNumber,
                                          episodeNumber: vod.episodeNumber, containerExtension: vod.containerExtension),
                           watched: watched)
    }
}
