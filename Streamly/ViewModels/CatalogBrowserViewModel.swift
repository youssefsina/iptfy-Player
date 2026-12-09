import Foundation
import Observation

/// A movie/series category of one playlist.
struct CategorySelection: Hashable, Sendable {
    let playlistID: UUID
    let categoryID: String
}

/// Browsing state of the Movies or Series screen (they share it): playlist
/// filter, category, debounced search, sort, and pages loaded on demand from
/// the store. Only the visible pages are in memory, never the whole catalog.
@MainActor
@Observable
final class CatalogBrowserViewModel {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    enum PlaylistScope: Hashable {
        case all
        case playlist(UUID)
    }

    let kind: ContentKind
    let library: PlaylistLibrary

    var scope: PlaylistScope = .all {
        didSet {
            guard scope != oldValue else { return }
            if case .playlist(let id) = scope, let category, category.playlistID != id { self.category = nil }
            reload()
        }
    }
    /// nil = all categories.
    var category: CategorySelection? {
        didSet { if category != oldValue { reload() } }
    }
    var searchText = "" {
        didSet { if searchText != oldValue { reload(debounce: true) } }
    }
    var sort: CatalogSort = .provider {
        didSet { if sort != oldValue { reload() } }
    }

    private(set) var phase: Phase = .idle
    private(set) var items: [CatalogItem] = []
    private(set) var totalCount = 0
    private(set) var categories: [UUID: [ContentCategorySummary]] = [:]
    private(set) var metadata = CatalogMetadata()
    private(set) var isLoadingMore = false
    /// Signature of the playlists the current results came from.
    private(set) var loadedSignature = ""

    @ObservationIgnored var pageSize = 120
    @ObservationIgnored var searchDebounce: Duration = .milliseconds(250)
    @ObservationIgnored private var cursors: [Cursor] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var token = 0
    /// Duration of the last first-page load (performance reporting).
    @ObservationIgnored private(set) var lastLoadDuration: Duration?

    private struct Cursor {
        var filter: CatalogFilter
        var offset = 0
        var buffer: [CatalogItem] = []
        var exhausted = false
    }

    init(kind: ContentKind, library: PlaylistLibrary) {
        self.kind = kind
        self.library = library
    }

    var title: String { kind == .movie ? "Movies" : "Series" }

    /// Playlists that have this kind of content.
    var playlists: [PlaylistInfo] { library.vodPlaylists(kind) }

    var sourcePlaylists: [PlaylistInfo] {
        let all = playlists
        if let category { return all.filter { $0.id == category.playlistID } }
        switch scope {
        case .all: return all
        case .playlist(let id): return all.filter { $0.id == id }
        }
    }

    /// Playlists whose categories are listed.
    var categoryPlaylists: [PlaylistInfo] {
        switch scope {
        case .all: playlists
        case .playlist(let id): playlists.filter { $0.id == id }
        }
    }

    var sortOptions: [CatalogSort] { CatalogSort.allCases.filter { metadata.supports($0) } }

    var canLoadMore: Bool { cursors.contains { !$0.exhausted || !$0.buffer.isEmpty } }

    var signature: String {
        playlists.map { "\($0.id.uuidString):\($0.currentGeneration)" }.joined(separator: ",")
    }

    var selectedCategoryName: String? {
        guard let category else { return nil }
        return categories[category.playlistID]?.first { $0.categoryID == category.categoryID }?.name
    }

    // MARK: Loading

    /// Loads categories and the first page if the playlists changed.
    func activate() async {
        guard signature != loadedSignature || phase == .idle else { return }
        loadTask?.cancel()
        loadTask = nil
        await reloadNow()
    }

    func reload(debounce: Bool = false) {
        loadTask?.cancel()
        let delay = debounce ? searchDebounce : nil
        loadTask = Task { [weak self] in
            if let delay {
                try? await Task.sleep(for: delay)
            }
            if Task.isCancelled { return }
            await self?.reloadNow()
        }
    }

    /// Waits for a reload started by a filter change (tests, self-test).
    func waitForPendingLoad() async {
        await loadTask?.value
    }

    func reloadNow() async {
        token += 1
        let current = token
        let clock = ContinuousClock()
        let started = clock.now
        phase = .loading
        let signature = self.signature
        let valid = Set(playlists.map(\.id))
        if case .playlist(let id) = scope, !valid.contains(id) { scope = .all }
        if let category, !valid.contains(category.playlistID) { self.category = nil }
        do {
            // Categories and metadata (small) for every playlist shown.
            var loadedCategories: [UUID: [ContentCategorySummary]] = [:]
            var meta = CatalogMetadata()
            for playlist in playlists {
                loadedCategories[playlist.id] = try await library.categories(kind, playlistID: playlist.id)
                meta.merge(try await library.database.catalogMetadata(playlistID: playlist.id, generation: playlist.currentGeneration, kind: kind))
            }
            guard current == token else { return }
            categories = loadedCategories
            metadata = meta
            if !meta.supports(sort) { sort = .provider; return }

            cursors = sourcePlaylists.map { playlist in
                Cursor(filter: CatalogFilter(playlistID: playlist.id, generation: playlist.currentGeneration, kind: kind,
                                             categoryID: category?.playlistID == playlist.id ? category?.categoryID : nil,
                                             search: searchText, sort: sort))
            }
            var total = 0
            for cursor in cursors { total += try await library.database.catalogCount(cursor.filter) }
            let page = try await nextPage()
            guard current == token, !Task.isCancelled else { return }
            items = page
            totalCount = total
            loadedSignature = signature
            phase = .loaded
            lastLoadDuration = clock.now - started
        } catch is CancellationError {
            return
        } catch {
            guard current == token else { return }
            items = []
            totalCount = 0
            phase = .failed(kind == .movie ? "Couldn't load movies from the library." : "Couldn't load series from the library.")
        }
    }

    /// Call when an item appears: loads the next page near the end.
    func loadMoreIfNeeded(after item: CatalogItem) {
        guard !isLoadingMore, phase == .loaded, canLoadMore else { return }
        guard let index = items.lastIndex(of: item), index >= items.count - 24 else { return }
        loadMore()
    }

    func loadMore() {
        guard !isLoadingMore, canLoadMore else { return }
        isLoadingMore = true
        let current = token
        Task {
            defer { if current == token { isLoadingMore = false } }
            guard let page = try? await nextPage(), current == token else { return }
            items.append(contentsOf: page)
        }
    }

    /// Next `pageSize` items across the source playlists, merged in sort order.
    private func nextPage() async throws -> [CatalogItem] {
        for index in cursors.indices where cursors[index].buffer.count < pageSize && !cursors[index].exhausted {
            let filter = cursors[index].filter
            let fetched = try await library.database.catalogPage(filter, offset: cursors[index].offset, limit: pageSize)
            cursors[index].offset += fetched.count
            cursors[index].buffer += fetched
            if fetched.count < pageSize { cursors[index].exhausted = true }
        }
        if cursors.count == 1 {
            let page = Array(cursors[0].buffer.prefix(pageSize))
            cursors[0].buffer.removeFirst(page.count)
            return page
        }
        var page: [CatalogItem] = []
        page.reserveCapacity(pageSize)
        let sort = self.sort
        while page.count < pageSize {
            var best: Int?
            for index in cursors.indices {
                guard let head = cursors[index].buffer.first else { continue }
                if let current = best, let currentHead = cursors[current].buffer.first,
                   !CatalogItem.areInIncreasingOrder(head, currentHead, by: sort) { continue }
                best = index
            }
            guard let best else { break }
            page.append(cursors[best].buffer.removeFirst())
        }
        return page
    }
}
