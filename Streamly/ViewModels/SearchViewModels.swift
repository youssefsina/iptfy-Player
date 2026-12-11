import Foundation
import Observation

/// A category hit in global search.
struct CategoryHit: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case live(GroupKey)
        case content(ContentKind, CategorySelection)
    }
    var id: String {
        switch kind {
        case .live(let key): "live/\(key.playlistID.uuidString)/\(key.name)"
        case .content(let content, let selection): "\(content.rawValue)/\(selection.playlistID.uuidString)/\(selection.categoryID)"
        }
    }
    let kind: Kind
    let name: String
    let count: Int
    let playlistName: String
}

/// Unified search over channels (in-memory catalog), movies and series
/// (store queries) and categories. Debounced, cancellable, local only:
/// typing never sends requests to a provider.
@MainActor
@Observable
final class GlobalSearchViewModel {
    let library: PlaylistLibrary

    var query = "" {
        didSet { if query != oldValue { schedule() } }
    }
    private(set) var channels: [ChannelSummary] = []
    private(set) var movies: [CatalogItem] = []
    private(set) var series: [CatalogItem] = []
    private(set) var categories: [CategoryHit] = []
    private(set) var isSearching = false
    /// Results shown per group before "Show More".
    var limits: [String: Int] = [:]
    @ObservationIgnored var debounce: Duration = .milliseconds(200)
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private(set) var lastDuration: Duration?

    static let pageSize = 12

    init(library: PlaylistLibrary) { self.library = library }

    var hasQuery: Bool { !SearchNormalizer.tokens(for: query).isEmpty }
    var isEmpty: Bool { channels.isEmpty && movies.isEmpty && series.isEmpty && categories.isEmpty }

    func limit(_ group: String) -> Int { limits[group] ?? Self.pageSize }
    func showMore(_ group: String) { limits[group] = limit(group) + 48 }

    func clear() { query = "" }

    func schedule() {
        task?.cancel()
        limits = [:]
        let text = query
        guard hasQuery else {
            channels = []; movies = []; series = []; categories = []
            isSearching = false
            return
        }
        isSearching = true
        let delay = debounce
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.run(text)
        }
    }

    func runNow() async {
        task?.cancel()
        await run(query)
    }

    private func run(_ text: String) async {
        let clock = ContinuousClock()
        let started = clock.now
        let catalog = library.catalog
        let playlists = library.playlists.filter { $0.isEnabled && $0.currentGeneration > 0 }
        let names = Dictionary(uniqueKeysWithValues: playlists.map { ($0.id, $0.name) })

        let channelResults = await Self.searchChannels(catalog: catalog, query: text)
        guard !Task.isCancelled, text == query else { return }

        var movieResults: [(CatalogItem, Int)] = []
        var seriesResults: [(CatalogItem, Int)] = []
        var categoryResults: [CategoryHit] = []
        let folded = SearchNormalizer.fold(text)
        let tokens = SearchNormalizer.tokens(for: text)
        for playlist in playlists {
            if playlist.movieCount > 0, let found = try? await library.database.searchCatalog(
                playlistID: playlist.id, generation: playlist.currentGeneration, kind: .movie, query: text) {
                movieResults += found.map { ($0, SearchRanking.rank(title: SearchNormalizer.fold($0.title), query: folded)) }
            }
            if playlist.seriesCount > 0, let found = try? await library.database.searchCatalog(
                playlistID: playlist.id, generation: playlist.currentGeneration, kind: .series, query: text) {
                seriesResults += found.map { ($0, SearchRanking.rank(title: SearchNormalizer.fold($0.title), query: folded)) }
            }
            for kind in ContentKind.allCases {
                let list = (try? await library.categories(kind, playlistID: playlist.id)) ?? []
                for category in list where SearchNormalizer.matches(SearchNormalizer.fold(category.name), tokens: tokens) {
                    categoryResults.append(CategoryHit(kind: .content(kind, CategorySelection(playlistID: playlist.id, categoryID: category.categoryID)),
                                                       name: category.name, count: category.itemCount, playlistName: playlist.name))
                }
            }
            guard !Task.isCancelled, text == query else { return }
        }
        for (playlistID, groups) in catalog.groups {
            for group in groups where SearchNormalizer.matches(SearchNormalizer.fold(group.displayName), tokens: tokens) {
                categoryResults.append(CategoryHit(kind: .live(group.id), name: group.displayName, count: group.channelCount,
                                                   playlistName: names[playlistID] ?? ""))
            }
        }
        guard !Task.isCancelled, text == query else { return }
        channels = channelResults
        movies = movieResults.sorted { ($0.1, $0.0.title.count) < ($1.1, $1.0.title.count) }.map(\.0)
        series = seriesResults.sorted { ($0.1, $0.0.title.count) < ($1.1, $1.0.title.count) }.map(\.0)
        categories = categoryResults.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        isSearching = false
        lastDuration = clock.now - started
    }

    /// Channel matches ranked like titles (off the main actor).
    @concurrent
    nonisolated static func searchChannels(catalog: ChannelCatalog, query: String, limit: Int = 500) async -> [ChannelSummary] {
        let tokens = SearchNormalizer.tokens(for: query)
        guard !tokens.isEmpty else { return [] }
        let folded = SearchNormalizer.fold(query)
        var hits: [(ChannelSummary, Int)] = []
        for (offset, channel) in catalog.channels.enumerated() {
            if offset % 4096 == 0, Task.isCancelled { return [] }
            if SearchNormalizer.matches(channel.searchText, tokens: tokens) {
                hits.append((channel, SearchRanking.rank(title: SearchNormalizer.fold(channel.name), query: folded)))
            }
        }
        return hits.sorted { ($0.1, $0.0.name.count) < ($1.1, $1.0.name.count) }.prefix(limit).map(\.0)
    }
}

/// Home: personal shelves from the library plus "recently added" when the
/// provider supplies dates. Nothing is fabricated; empty shelves are hidden.
@MainActor
@Observable
final class HomeViewModel {
    let library: PlaylistLibrary
    private(set) var recentlyAddedMovies: [CatalogItem] = []
    private(set) var recentlyAddedSeries: [CatalogItem] = []
    private(set) var loadedSignature = ""
    @ObservationIgnored private(set) var lastLoadDuration: Duration?
    /// The hero item: only from the user's own library, only when the
    /// provider supplies a backdrop. nil = no hero.
    private(set) var featured: FeaturedItem?
    @ObservationIgnored private var featuredKey = ""

    static let shelfLimit = 24

    struct FeaturedItem: Equatable {
        enum Reason: Equatable { case continueWatching, recentlyAdded }
        let item: CatalogItem
        let backdropURL: URL
        let reason: Reason
        /// Set when resuming (movie or episode in progress).
        let progress: ProgressEntry?
        let plot: String?
    }

    init(library: PlaylistLibrary) { self.library = library }

    var continueWatching: [ProgressEntry] { library.continueWatching }
    var recentlyWatched: [LibraryEntry] { Array(library.historyItems.prefix(Self.shelfLimit)) }
    var favoriteMovies: [LibraryEntry] { library.favoriteItems.filter { $0.kind == .movie } }
    var favoriteSeries: [LibraryEntry] { library.favoriteItems.filter { $0.kind == .series } }
    var favoriteChannels: [ChannelSummary] { library.favorites.compactMap(library.catalog.channel(for:)) }
    var recentChannels: [ChannelSummary] { library.recents.compactMap(library.catalog.channel(for:)) }

    var signature: String {
        library.playlists.filter(\.isEnabled).map { "\($0.id.uuidString):\($0.currentGeneration)" }.joined(separator: ",")
    }

    func load(force: Bool = false) async {
        let signature = self.signature
        guard force || signature != loadedSignature else { return }
        let clock = ContinuousClock()
        let started = clock.now
        recentlyAddedMovies = await recentlyAdded(.movie)
        recentlyAddedSeries = await recentlyAdded(.series)
        loadedSignature = signature
        lastLoadDuration = clock.now - started
    }

    /// Inputs of the hero: the library, the first Continue Watching entry.
    var featuredSignature: String { signature + "|" + (continueWatching.first?.id ?? "") }

    /// Picks the hero: the most recent unfinished movie/episode, else the
    /// newest series or movie. Uses at most one on-demand details request
    /// (cached) to find a movie backdrop.
    func loadFeatured() async {
        let key = featuredSignature
        guard key != featuredKey else { return }
        featuredKey = key
        var candidates: [(CatalogItem, FeaturedItem.Reason, ProgressEntry?)] = []
        if let entry = continueWatching.first {
            let lookup = entry.kind == .episode ? entry.seriesKey : entry.key
            if let lookup, let item = await library.catalogItem(playlistID: entry.playlistID, key: lookup) {
                candidates.append((item, .continueWatching, entry))
            }
        }
        candidates += recentlyAddedSeries.prefix(3).map { ($0, .recentlyAdded, nil) }
        candidates += recentlyAddedMovies.prefix(2).map { ($0, .recentlyAdded, nil) }
        var detailRequests = 0
        for (item, reason, progress) in candidates {
            var backdrop = item.backdropURL
            var plot = item.plot
            if backdrop == nil, item.kind == .movie, detailRequests < 1 {
                detailRequests += 1
                if let info = try? await library.movieInfo(item) {
                    backdrop = ArtworkURL.validated(info.backdropURL)
                    plot = plot ?? info.plot
                }
            }
            if let backdrop {
                featured = FeaturedItem(item: item, backdropURL: backdrop, reason: reason, progress: progress, plot: plot)
                return
            }
        }
        featured = nil
    }

    private func recentlyAdded(_ kind: ContentKind) async -> [CatalogItem] {
        var result: [CatalogItem] = []
        for playlist in library.vodPlaylists(kind) {
            guard let meta = try? await library.database.catalogMetadata(playlistID: playlist.id, generation: playlist.currentGeneration, kind: kind),
                  meta.hasAddedDates else { continue }
            let filter = CatalogFilter(playlistID: playlist.id, generation: playlist.currentGeneration, kind: kind, sort: .recentlyAdded)
            result += (try? await library.database.catalogPage(filter, offset: 0, limit: Self.shelfLimit)) ?? []
        }
        return Array(result.sorted { CatalogItem.areInIncreasingOrder($0, $1, by: .recentlyAdded) }.prefix(Self.shelfLimit))
    }
}
