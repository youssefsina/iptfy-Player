import Foundation
import SwiftData
import Testing
@testable import Streamly

/// Phase 3 browsing at scale: 10k live + 50k movies + 20k series, plus large
/// favorites/history/progress. Prints `PERF vod …` lines; assertions check
/// correctness only (numbers are whatever this machine measured).
extension MemoryHeavySuites {
@MainActor
@Suite(.serialized)
struct VODPerformanceTests {
    private func log(_ text: String) { print("PERF vod \(text)") }

    @Test func browsingSearchingAndLibraryAtScale() async throws {
        let harness = LibraryHarness()
        let panel = XtreamPanel()
        let clock = ContinuousClock()
        let id = try await harness.addAccount(panel, name: "Large", liveCount: 10_000, movieCount: 50_000, seriesCount: 20_000)
        #expect(harness.library.playlist(id)?.movieCount == 50_000)

        // Movies grid: first page, deep paging, each sort, category, search.
        let movies = CatalogBrowserViewModel(kind: .movie, library: harness.library)
        movies.searchDebounce = .zero
        var start = clock.now
        await movies.activate()
        log("movies grid first page (120 of 50000, incl. categories+metadata): \(clock.now - start)")
        #expect(movies.items.count == 120)
        #expect(movies.totalCount == 50_000)

        start = clock.now
        for _ in 0..<10 {
            movies.loadMore()
            while movies.isLoadingMore { try await Task.sleep(for: .milliseconds(1)) }
        }
        log("movies grid 10 more pages (→ \(movies.items.count) items): \(clock.now - start)")
        #expect(movies.items.count == 1_320)

        for sort in [CatalogSort.titleAscending, .titleDescending, .recentlyAdded, .rating] {
            start = clock.now
            movies.sort = sort
            await movies.waitForPendingLoad()
            log("movies sort \(sort.rawValue) first page: \(clock.now - start)")
            #expect(movies.items.count == 120)
        }

        start = clock.now
        movies.category = CategorySelection(playlistID: id, categoryID: "3")
        await movies.waitForPendingLoad()
        log("movies category filter (\(movies.totalCount) items): \(clock.now - start)")
        #expect(movies.totalCount == 12_500)

        movies.category = nil
        start = clock.now
        movies.searchText = "movie 4999"
        await movies.waitForPendingLoad()
        log("movies in-grid search over 50000 (\(movies.totalCount) hits): \(clock.now - start)")
        #expect(movies.items.contains { $0.title == "Movie 4999" })

        // Series grid.
        let series = CatalogBrowserViewModel(kind: .series, library: harness.library)
        start = clock.now
        await series.activate()
        log("series grid first page (of 20000): \(clock.now - start)")
        #expect(series.totalCount == 20_000)

        // Global search (channels + movies + series + categories).
        let search = GlobalSearchViewModel(library: harness.library)
        for query in ["movie 123", "series 77", "channel 9", "zzz-no-match"] {
            search.query = query
            await search.runNow()
            log("global search \"\(query)\" (ch \(search.channels.count), mv \(search.movies.count), se \(search.series.count), cat \(search.categories.count)): \(search.lastDuration.map { "\($0)" } ?? "?")")
        }

        // Details and season switching (cached after the first load).
        panel.serveDetails(on: harness.downloader, movieID: 10_000, seriesID: 500,
                           series: XtreamPanel.seriesInfo(seasons: [1: 24, 2: 24, 3: 24, 4: 24, 5: 24], specials: 3))
        let movie = try await harness.item(id, key: "m:10000")
        let detail = MovieDetailViewModel(route: ContentRoute(movie), library: harness.library)
        start = clock.now
        await detail.load()
        log("movie details (mock fetch + decode): \(clock.now - start)")
        let seriesItem = try await harness.item(id, key: "s:500")
        let seriesDetail = SeriesDetailViewModel(route: ContentRoute(seriesItem), library: harness.library)
        start = clock.now
        await seriesDetail.load()
        log("series details, 5 seasons × 24 episodes + specials: \(clock.now - start)")
        #expect(seriesDetail.seasons.count == 6)
        start = clock.now
        for season in [2, 3, 4, 5, 0, 1] { seriesDetail.selectedSeason = season; _ = seriesDetail.currentSeason?.episodes.count }
        log("season switching ×6: \(clock.now - start)")

        // Large library: 2000 favorites, 500 history entries, 1000 progress rows.
        start = clock.now
        for index in 0..<2_000 {
            harness.library.toggleFavorite(LibraryEntry(playlistID: id, key: "m:\(10_000 + index)", kind: .movie,
                                                        title: "Movie \(index + 1)", subtitle: nil, artworkURL: nil))
        }
        log("add 2000 favorites (each saved): \(clock.now - start)")
        start = clock.now
        for index in 0..<600 {
            harness.library.recordPlayback(LibraryEntry(playlistID: id, key: "m:\(20_000 + index)", kind: .movie,
                                                        title: "Movie \(index)", subtitle: nil, artworkURL: nil))
        }
        log("record 600 history entries (trimmed to \(PlaylistLibrary.historyLimit)): \(clock.now - start)")
        start = clock.now
        for index in 0..<1_000 {
            harness.library.recordProgress(ProgressUpdate(playlistID: id, key: "m:\(30_000 + index)", kind: .movie,
                                                          title: "Movie \(index)", position: 600, duration: 5400))
        }
        log("record 1000 progress rows: \(clock.now - start)")
        start = clock.now
        harness.library.reloadFavoritesAndHistory()
        log("reload favorites + history + continue watching: \(clock.now - start)")
        #expect(harness.library.favoriteItems.count == 2_000)

        let home = HomeViewModel(library: harness.library)
        start = clock.now
        await home.load(force: true)
        log("home shelves (with 2000 favorites, 1000 in progress): \(clock.now - start)")
        #expect(!home.recentlyAddedMovies.isEmpty)
    }
}
}
