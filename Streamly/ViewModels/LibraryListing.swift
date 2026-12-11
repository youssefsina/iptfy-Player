import Foundation

/// Kind filter shared by the library screens (Continue Watching, Favorites,
/// Recently Watched).
enum FavoritesFilter: String, CaseIterable, Identifiable, Sendable {
    case all, live, movies, series
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .live: "Live TV"
        case .movies: "Movies"
        case .series: "Series"
        }
    }
    func includes(_ kind: LibraryItemKind) -> Bool {
        switch self {
        case .all: true
        case .live: kind == .channel
        case .movies: kind == .movie
        case .series: kind == .series || kind == .episode
        }
    }
}

/// Orderings offered by the library screens.
enum LibrarySort: String, CaseIterable, Identifiable, Sendable {
    case recent, title
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "Most Recent"
        case .title: "Title"
        }
    }
}

/// Pure filtering/sorting of library entries (no I/O): the screens call it
/// on the already-loaded collections, so changes stay incremental.
enum LibraryListing {
    static func entries(_ entries: [LibraryEntry], filter: FavoritesFilter, sort: LibrarySort) -> [LibraryEntry] {
        let filtered = entries.filter { filter.includes($0.kind) }
        switch sort {
        case .recent: return filtered.sorted { $0.date > $1.date }
        case .title: return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    static func progress(_ entries: [ProgressEntry], filter: FavoritesFilter, sort: LibrarySort) -> [ProgressEntry] {
        let filtered = entries.filter { filter.includes($0.kind) }
        switch sort {
        case .recent: return filtered.sorted { $0.updatedAt > $1.updatedAt }
        case .title: return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    /// Filters that make sense for a collection: those with at least one entry
    /// (always including All), so empty choices aren't offered.
    static func availableFilters(for kinds: [LibraryItemKind], allowsLive: Bool = true) -> [FavoritesFilter] {
        FavoritesFilter.allCases.filter { filter in
            filter == .all || ((allowsLive || filter != .live) && kinds.contains(where: filter.includes))
        }
    }
}
