import Foundation
import SwiftData

/// Sort orders of the Movies and Series grids. Options that depend on
/// metadata (date added, rating, year) are only offered when the provider
/// actually supplied it (`CatalogMetadata`).
enum CatalogSort: String, CaseIterable, Identifiable, Sendable {
    /// The provider's own order.
    case provider
    case titleAscending
    case titleDescending
    case recentlyAdded
    case year
    case rating

    var id: String { rawValue }

    var title: String {
        switch self {
        case .provider: "Default Order"
        case .titleAscending: "Title A–Z"
        case .titleDescending: "Title Z–A"
        case .recentlyAdded: "Recently Added"
        case .year: "Release Year"
        case .rating: "Rating"
        }
    }
}

/// Which optional metadata a catalog has (decides the sort options shown).
struct CatalogMetadata: Equatable, Sendable {
    var hasAddedDates = false
    var hasYears = false
    var hasRatings = false

    func supports(_ sort: CatalogSort) -> Bool {
        switch sort {
        case .provider, .titleAscending, .titleDescending: true
        case .recentlyAdded: hasAddedDates
        case .year: hasYears
        case .rating: hasRatings
        }
    }

    mutating func merge(_ other: CatalogMetadata) {
        hasAddedDates = hasAddedDates || other.hasAddedDates
        hasYears = hasYears || other.hasYears
        hasRatings = hasRatings || other.hasRatings
    }
}

/// A movie or series as shown on a poster card. Built from list metadata
/// only; details are fetched on demand.
struct CatalogItem: Identifiable, Hashable, Sendable {
    var id: String { "\(playlistID.uuidString)/\(key)" }
    let playlistID: UUID
    let kind: ContentKind
    /// "m:<id>" / "s:<id>" — stable across syncs.
    let key: String
    /// `stream_id` (movies) or `series_id` (series).
    let providerID: Int
    let title: String
    let year: Int?
    let rating: Double?
    let artworkURL: URL?
    let backdropURL: URL?
    let categoryID: String?
    let containerExtension: String?
    let addedAt: Date?
    let plot: String?
    let genre: String?
    /// Folded title (+ extras); the A–Z sort key.
    let sortName: String
    let sortIndex: Int
    /// Sealed play URL of a movie classified from an M3U playlist.
    let sealedURL: Data?

    var ref: ChannelRef { ChannelRef(playlistID: playlistID, key: key) }
    var libraryKind: LibraryItemKind { kind == .movie ? .movie : .series }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// In-memory equivalent of the store's sort (used to merge playlists).
    static func areInIncreasingOrder(_ a: CatalogItem, _ b: CatalogItem, by sort: CatalogSort) -> Bool {
        func descendingNilsLast<T: Comparable>(_ x: T?, _ y: T?) -> Bool? {
            switch (x, y) {
            case let (x?, y?): return x == y ? nil : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return nil
            }
        }
        switch sort {
        case .provider:
            return (a.sortIndex, a.playlistID.uuidString) < (b.sortIndex, b.playlistID.uuidString)
        case .titleAscending:
            // Same comparison as SwiftData's string sort (natural order:
            // "Movie 2" before "Movie 10"), so merged pages stay in order.
            let order = a.sortName.localizedStandardCompare(b.sortName)
            return order == .orderedSame ? a.sortIndex < b.sortIndex : order == .orderedAscending
        case .titleDescending:
            let order = a.sortName.localizedStandardCompare(b.sortName)
            return order == .orderedSame ? a.sortIndex < b.sortIndex : order == .orderedDescending
        case .recentlyAdded:
            return descendingNilsLast(a.addedAt, b.addedAt) ?? (a.sortIndex < b.sortIndex)
        case .year:
            return descendingNilsLast(a.year, b.year) ?? (a.sortName < b.sortName)
        case .rating:
            return descendingNilsLast(a.rating, b.rating) ?? (a.sortName < b.sortName)
        }
    }
}

/// A catalog filter: one playlist generation, optional category and search.
struct CatalogFilter: Equatable, Sendable {
    var playlistID: UUID
    var generation: Int
    var kind: ContentKind
    var categoryID: String?
    var search: String = ""
    var sort: CatalogSort = .provider
}

extension PlaylistDatabase {
    // MARK: Pages

    /// One page of a catalog. Filtering, sorting and paging run in the store;
    /// only `limit` rows are materialized.
    @concurrent
    func catalogPage(_ filter: CatalogFilter, offset: Int, limit: Int) async throws -> [CatalogItem] {
        let context = ModelContext(container)
        switch filter.kind {
        case .movie:
            var descriptor = FetchDescriptor<Movie>(predicate: Self.moviePredicate(filter), sortBy: Self.movieSort(filter.sort))
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = limit
            descriptor.includePendingChanges = false
            return try context.fetch(descriptor).map { Self.item($0, playlistID: filter.playlistID) }
        case .series:
            var descriptor = FetchDescriptor<Series>(predicate: Self.seriesPredicate(filter), sortBy: Self.seriesSort(filter.sort))
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = limit
            descriptor.includePendingChanges = false
            return try context.fetch(descriptor).map { Self.item($0, playlistID: filter.playlistID) }
        }
    }

    @concurrent
    func catalogCount(_ filter: CatalogFilter) async throws -> Int {
        let context = ModelContext(container)
        switch filter.kind {
        case .movie: return try context.fetchCount(FetchDescriptor<Movie>(predicate: Self.moviePredicate(filter)))
        case .series: return try context.fetchCount(FetchDescriptor<Series>(predicate: Self.seriesPredicate(filter)))
        }
    }

    /// Whether the catalog has dates added, years and ratings.
    @concurrent
    func catalogMetadata(playlistID: UUID, generation: Int, kind: ContentKind) async throws -> CatalogMetadata {
        let context = ModelContext(container)
        var result = CatalogMetadata()
        switch kind {
        case .movie:
            func any(_ predicate: Predicate<Movie>) throws -> Bool {
                var d = FetchDescriptor<Movie>(predicate: predicate)
                d.fetchLimit = 1
                return try context.fetchCount(d) > 0
            }
            result.hasAddedDates = try any(#Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.addedAt != nil })
            result.hasYears = try any(#Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.year != nil })
            result.hasRatings = try any(#Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.rating != nil })
        case .series:
            func any(_ predicate: Predicate<Series>) throws -> Bool {
                var d = FetchDescriptor<Series>(predicate: predicate)
                d.fetchLimit = 1
                return try context.fetchCount(d) > 0
            }
            result.hasAddedDates = try any(#Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.lastModified != nil })
            result.hasYears = try any(#Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.year != nil })
            result.hasRatings = try any(#Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.rating != nil })
        }
        return result
    }

    /// The current row for a stable key ("m:<id>" / "s:<id>"), if the
    /// provider still lists it.
    @concurrent
    func catalogItem(playlistID: UUID, generation: Int, key: String) async throws -> CatalogItem? {
        let context = ModelContext(container)
        if key.hasPrefix("m:") {
            var d = FetchDescriptor<Movie>(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.stableKey == key })
            d.fetchLimit = 1
            return try context.fetch(d).first.map { Self.item($0, playlistID: playlistID) }
        }
        if key.hasPrefix("s:") {
            var d = FetchDescriptor<Series>(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.stableKey == key })
            d.fetchLimit = 1
            return try context.fetch(d).first.map { Self.item($0, playlistID: playlistID) }
        }
        return nil
    }

    /// Search across a catalog, best matches first: exact title, then
    /// title prefix, then word prefix, then anywhere. Considers at most
    /// `candidateLimit` store matches (the store does the filtering).
    @concurrent
    func searchCatalog(playlistID: UUID, generation: Int, kind: ContentKind, query: String,
                       candidateLimit: Int = 600) async throws -> [CatalogItem] {
        let tokens = SearchNormalizer.tokens(for: query)
        guard let first = tokens.max(by: { $0.count < $1.count }) else { return [] }
        var filter = CatalogFilter(playlistID: playlistID, generation: generation, kind: kind)
        filter.search = first
        let candidates = try await catalogPage(filter, offset: 0, limit: candidateLimit)
        let matches = candidates.filter { SearchNormalizer.matches($0.sortName, tokens: tokens) }
        let folded = SearchNormalizer.fold(query)
        return matches
            .map { (item: $0, rank: SearchRanking.rank(title: SearchNormalizer.fold($0.title), query: folded)) }
            .sorted { ($0.rank, $0.item.title.count, $0.item.sortIndex) < ($1.rank, $1.item.title.count, $1.item.sortIndex) }
            .map(\.item)
    }

    // MARK: Predicates

    private static func moviePredicate(_ f: CatalogFilter) -> Predicate<Movie> {
        let playlistID = f.playlistID, generation = f.generation
        let search = SearchNormalizer.fold(f.search)
        switch (f.categoryID, search.isEmpty) {
        case (let category?, true):
            return #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.categoryID == category }
        case (let category?, false):
            return #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.categoryID == category && $0.searchText.contains(search) }
        case (nil, true):
            return #Predicate { $0.playlistID == playlistID && $0.generation == generation }
        case (nil, false):
            return #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.searchText.contains(search) }
        }
    }

    private static func seriesPredicate(_ f: CatalogFilter) -> Predicate<Series> {
        let playlistID = f.playlistID, generation = f.generation
        let search = SearchNormalizer.fold(f.search)
        switch (f.categoryID, search.isEmpty) {
        case (let category?, true):
            return #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.categoryID == category }
        case (let category?, false):
            return #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.categoryID == category && $0.searchText.contains(search) }
        case (nil, true):
            return #Predicate { $0.playlistID == playlistID && $0.generation == generation }
        case (nil, false):
            return #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.searchText.contains(search) }
        }
    }

    private static func movieSort(_ sort: CatalogSort) -> [SortDescriptor<Movie>] {
        switch sort {
        case .provider: [SortDescriptor(\.sortIndex)]
        case .titleAscending: [SortDescriptor(\.searchText), SortDescriptor(\.sortIndex)]
        case .titleDescending: [SortDescriptor(\.searchText, order: .reverse), SortDescriptor(\.sortIndex)]
        case .recentlyAdded: [SortDescriptor(\.addedAt, order: .reverse), SortDescriptor(\.sortIndex)]
        case .year: [SortDescriptor(\.year, order: .reverse), SortDescriptor(\.searchText)]
        case .rating: [SortDescriptor(\.rating, order: .reverse), SortDescriptor(\.searchText)]
        }
    }

    private static func seriesSort(_ sort: CatalogSort) -> [SortDescriptor<Series>] {
        switch sort {
        case .provider: [SortDescriptor(\.sortIndex)]
        case .titleAscending: [SortDescriptor(\.searchText), SortDescriptor(\.sortIndex)]
        case .titleDescending: [SortDescriptor(\.searchText, order: .reverse), SortDescriptor(\.sortIndex)]
        case .recentlyAdded: [SortDescriptor(\.lastModified, order: .reverse), SortDescriptor(\.sortIndex)]
        case .year: [SortDescriptor(\.year, order: .reverse), SortDescriptor(\.searchText)]
        case .rating: [SortDescriptor(\.rating, order: .reverse), SortDescriptor(\.searchText)]
        }
    }

    private static func item(_ m: Movie, playlistID: UUID) -> CatalogItem {
        CatalogItem(playlistID: playlistID, kind: .movie, key: m.stableKey, providerID: m.streamID, title: m.name,
                    year: m.year, rating: m.rating, artworkURL: ArtworkURL.validated(m.posterURLString), backdropURL: nil,
                    categoryID: m.categoryID, containerExtension: m.containerExtension, addedAt: m.addedAt,
                    plot: nil, genre: nil, sortName: m.searchText, sortIndex: m.sortIndex, sealedURL: m.encryptedStreamURL)
    }

    private static func item(_ s: Series, playlistID: UUID) -> CatalogItem {
        CatalogItem(playlistID: playlistID, kind: .series, key: s.stableKey, providerID: s.seriesID, title: s.name,
                    year: s.year, rating: s.rating, artworkURL: ArtworkURL.validated(s.coverURLString),
                    backdropURL: ArtworkURL.validated(s.backdropURLString), categoryID: s.categoryID, containerExtension: nil,
                    addedAt: s.lastModified, plot: s.plot, genre: s.genre, sortName: s.searchText, sortIndex: s.sortIndex,
                    sealedURL: nil)
    }
}

/// Relevance used by search: lower is better.
enum SearchRanking {
    nonisolated static func rank(title: String, query: String) -> Int {
        if title == query { return 0 }
        if title.hasPrefix(query) { return 1 }
        if title.contains(" " + query) { return 2 }
        return 3
    }
}
