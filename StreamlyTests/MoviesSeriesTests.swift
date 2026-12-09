import Foundation
import SwiftData
import Testing
@testable import Streamly

/// Movies & Series browsing: categories, search, filters, sorting, paging,
/// multiple playlists, details on demand, favorites and stable identities.
@MainActor
struct CatalogBrowsingTests {
    let harness = LibraryHarness()

    private func browser(_ kind: ContentKind = .movie) -> CatalogBrowserViewModel {
        let browser = CatalogBrowserViewModel(kind: kind, library: harness.library)
        browser.searchDebounce = .zero
        return browser
    }

    @Test func browsesAllMoviesAndCategories() async throws {
        let id = try await harness.addAccount(movieCount: 8)
        let movies = browser()
        await movies.activate()
        #expect(movies.phase == .loaded)
        #expect(movies.totalCount == 8)
        #expect(movies.items.count == 8)
        #expect(movies.categories[id]?.map(\.name) == ["Action", "Comedy", "Drama", "Docs"])
        #expect(movies.categories[id]?.first?.itemCount == 2)

        movies.category = CategorySelection(playlistID: id, categoryID: "2")
        await movies.waitForPendingLoad()
        #expect(movies.items.map(\.title) == ["Movie 2", "Movie 6"])
        #expect(movies.totalCount == 2)
        #expect(movies.selectedCategoryName == "Comedy")

        movies.category = nil
        await movies.waitForPendingLoad()
        #expect(movies.totalCount == 8)
    }

    @Test func searchFiltersInTheStoreAndCombinesWithCategory() async throws {
        let id = try await harness.addAccount(movieCount: 12)
        let movies = browser()
        await movies.activate()
        movies.searchText = "movie 1"
        await movies.waitForPendingLoad()
        #expect(Set(movies.items.map(\.title)) == ["Movie 1", "Movie 10", "Movie 11", "Movie 12"])
        movies.category = CategorySelection(playlistID: id, categoryID: "1") // Movie 1, 5, 9
        await movies.waitForPendingLoad()
        #expect(movies.items.map(\.title) == ["Movie 1"])
        movies.searchText = "MOVIE   9"
        await movies.waitForPendingLoad()
        #expect(movies.items.map(\.title) == ["Movie 9"], "case and spacing are folded")
        movies.searchText = "nothing like this"
        await movies.waitForPendingLoad()
        #expect(movies.items.isEmpty)
        #expect(movies.phase == .loaded)
    }

    @Test func sortsOnlyByMetadataThatExists() async throws {
        _ = try await harness.addAccount(movieCount: 12)
        let movies = browser()
        await movies.activate()
        // Fixture movies have ratings and dates added, but no years.
        #expect(movies.sortOptions.contains(.rating))
        #expect(movies.sortOptions.contains(.recentlyAdded))
        #expect(!movies.sortOptions.contains(.year))

        movies.sort = .titleAscending
        await movies.waitForPendingLoad()
        // Natural order: numbers compare by value.
        #expect(movies.items.prefix(4).map(\.title) == ["Movie 1", "Movie 2", "Movie 3", "Movie 4"])
        #expect(movies.items.last?.title == "Movie 12")
        movies.sort = .titleDescending
        await movies.waitForPendingLoad()
        #expect(movies.items.prefix(2).map(\.title) == ["Movie 12", "Movie 11"])
        movies.sort = .rating
        await movies.waitForPendingLoad()
        let ratings = movies.items.compactMap(\.rating)
        #expect(ratings == ratings.sorted(by: >))
        #expect(ratings.first == 9.5)
        movies.sort = .provider
        await movies.waitForPendingLoad()
        #expect(movies.items.first?.title == "Movie 1")
    }

    @Test func pagesThroughLargeCatalogsWithoutLoadingEverything() async throws {
        _ = try await harness.addAccount(movieCount: 300)
        let movies = browser()
        movies.pageSize = 120
        await movies.activate()
        #expect(movies.totalCount == 300)
        #expect(movies.items.count == 120)
        #expect(movies.canLoadMore)
        movies.loadMoreIfNeeded(after: movies.items[10])
        #expect(!movies.isLoadingMore, "far from the end: nothing loaded")
        movies.loadMore()
        while movies.isLoadingMore { try await Task.sleep(for: .milliseconds(5)) }
        #expect(movies.items.count == 240)
        movies.loadMore()
        while movies.isLoadingMore { try await Task.sleep(for: .milliseconds(5)) }
        #expect(movies.items.count == 300)
        #expect(!movies.canLoadMore)
        #expect(Set(movies.items.map(\.id)).count == 300, "no duplicates across pages")
    }

    @Test func mergesPlaylistsInSortOrderAndFiltersByPlaylist() async throws {
        let first = try await harness.addAccount(XtreamPanel(), name: "A", movieCount: 5)
        var otherPanel = XtreamPanel()
        otherPanel.server = XtreamServer(baseURL: URL(string: "https://other.example.com")!)
        let second = try await harness.addAccount(otherPanel, name: "B", movieCount: 3)
        let movies = browser()
        movies.pageSize = 3
        movies.sort = .titleAscending
        await movies.activate()
        #expect(movies.totalCount == 8)
        while movies.canLoadMore {
            movies.loadMore()
            while movies.isLoadingMore { try await Task.sleep(for: .milliseconds(5)) }
        }
        #expect(movies.items.count == 8)
        let names = movies.items.map(\.sortName)
        #expect(names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, "merged across playlists in order")
        // Same stream ids in both playlists stay distinct items.
        #expect(Set(movies.items.map(\.id)).count == 8)

        movies.scope = .playlist(second)
        await movies.waitForPendingLoad()
        #expect(movies.totalCount == 3)
        #expect(movies.items.allSatisfy { $0.playlistID == second })
        #expect(movies.categoryPlaylists.map(\.id) == [second])
        _ = first
    }

    @Test func seriesShareTheBrowser() async throws {
        let id = try await harness.addAccount(seriesCount: 4)
        let series = browser(.series)
        await series.activate()
        #expect(series.totalCount == 4)
        #expect(series.items.first?.kind == .series)
        #expect(series.items.first?.genre == "Drama")
        #expect(series.sortOptions.contains(.year))
        series.searchText = "series 3"
        await series.waitForPendingLoad()
        #expect(series.items.map(\.title) == ["Series 3"])
        series.category = CategorySelection(playlistID: id, categoryID: "2")
        await series.waitForPendingLoad()
        #expect(series.items.isEmpty, "Series 3 is in category 1")
    }

    @Test func emptyStateWithoutVODPlaylists() async throws {
        _ = try await harness.addRemote(Fixtures.basic)
        let movies = browser()
        await movies.activate()
        #expect(movies.playlists.isEmpty)
        #expect(movies.items.isEmpty)
        #expect(movies.phase == .loaded)
    }
}

@MainActor
struct ContentDetailTests {
    let harness = LibraryHarness()
    let panel = XtreamPanel()

    @Test func movieDetailsAreFetchedOnDemandAndCached() async throws {
        let id = try await harness.addAccount(panel)
        panel.serveDetails(on: harness.downloader)
        let item = try await harness.item(id, key: "m:10000")
        let before = harness.downloader.requestedURLs.count
        let first = MovieDetailViewModel(route: ContentRoute(item), library: harness.library)
        await first.load()
        #expect(first.phase == .loaded)
        #expect(first.title == "Movie 1")
        #expect(first.info?.originalName == "Original Movie 1")
        #expect(first.info?.country == "France")
        #expect(first.duration == 5400)
        #expect(first.backdropURL?.absoluteString == "https://img.example.com/b.jpg")
        #expect(first.detailsError == nil)
        let second = MovieDetailViewModel(route: ContentRoute(item), library: harness.library)
        await second.load()
        #expect(harness.downloader.requestedURLs.count == before + 1, "second visit uses the cache")
        #expect(first.vodItem()?.containerExtension == "mkv")

        // A refresh replaces the catalog, so cached details are dropped.
        func infoRequests() -> Int { harness.downloader.requestedURLs.filter { $0.absoluteString.contains("get_vod_info") }.count }
        #expect(infoRequests() == 1)
        harness.library.refresh(id)
        await harness.library.job(for: id)?.wait()
        let afterRefresh = MovieDetailViewModel(route: ContentRoute(try await harness.item(id, key: "m:10000")), library: harness.library)
        await afterRefresh.load()
        #expect(infoRequests() == 2)
    }

    @Test func missingMetadataNeverBreaksDetails() async throws {
        let id = try await harness.addAccount(panel)
        harness.downloader.set(.text(#"{"info":[],"movie_data":{"stream_id":10000}}"#),
                               for: panel.url("get_vod_info", [("vod_id", "10000")]))
        let route = ContentRoute(try await harness.item(id, key: "m:10000"))
        let detail = MovieDetailViewModel(route: route, library: harness.library)
        await detail.load()
        #expect(detail.phase == .loaded)
        #expect(detail.title == "Movie 1", "falls back to list metadata")
        #expect(detail.duration == nil)
        #expect(detail.info?.plot == nil)

        // Details request fails: list metadata is still shown with a note.
        let other = ContentRoute(try await harness.item(id, key: "m:10001"))
        let failing = MovieDetailViewModel(route: other, library: harness.library)
        await failing.load()
        #expect(failing.phase == .loaded)
        #expect(failing.detailsError != nil)
        #expect(failing.vodItem() != nil, "still playable")
    }

    @Test func removedTitlesAreReportedUnavailable() async throws {
        let id = try await harness.addAccount(panel)
        let entry = LibraryEntry(playlistID: id, key: "m:99999", kind: .movie, title: "Gone", subtitle: nil, artworkURL: nil)
        let detail = MovieDetailViewModel(route: try #require(ContentRoute(entry)), library: harness.library)
        await detail.load()
        #expect(detail.phase == .unavailable)
    }

    @Test func seriesDetailsLoadSeasonsAndEpisodesOnDemand() async throws {
        let id = try await harness.addAccount(panel)
        panel.serveDetails(on: harness.downloader)
        let series = try await harness.item(id, key: "s:500")
        let detail = SeriesDetailViewModel(route: ContentRoute(series), library: harness.library)
        #expect(detail.seasons.isEmpty)
        await detail.load()
        #expect(detail.episodesPhase == .loaded)
        #expect(detail.seasons.map(\.number) == [1, 2, 0])
        #expect(detail.seasons.map(\.title) == ["Season 1", "Season 2", "Specials"])
        #expect(detail.seasons[0].episodes.map(\.displayNumber) == [1, 2, 3], "sorted despite provider order")
        #expect(detail.selectedSeason == 1)
        #expect(detail.playTarget?.action == .start)
        #expect(detail.playTarget?.episode.episode.title == "S1E1")
        detail.selectedSeason = 2
        #expect(detail.currentSeason?.episodes.count == 2)
    }

    @Test func seriesWithoutEpisodesOrFailingDetails() async throws {
        let id = try await harness.addAccount(panel)
        harness.downloader.set(.text(#"{"info":{"name":"Empty"},"seasons":[],"episodes":[]}"#),
                               for: panel.url("get_series_info", [("series_id", "500")]))
        let empty = SeriesDetailViewModel(route: ContentRoute(try await harness.item(id, key: "s:500")), library: harness.library)
        await empty.load()
        #expect(empty.episodesPhase == .empty)
        #expect(empty.playTarget == nil)

        let failing = SeriesDetailViewModel(route: ContentRoute(try await harness.item(id, key: "s:501")), library: harness.library)
        await failing.load()
        if case .failed = failing.episodesPhase {} else { Issue.record("expected a failure state") }
        #expect(failing.phase == .loaded)
    }

    @Test func favoritesOfEveryKindSurviveRefresh() async throws {
        let id = try await harness.addAccount(panel)
        let movie = try await harness.item(id, key: "m:10001")
        let series = try await harness.item(id, key: "s:501")
        harness.library.toggleFavorite(LibraryEntry(movie))
        harness.library.toggleFavorite(LibraryEntry(series))
        let channel = try #require(harness.library.catalog.channels.first)
        harness.library.toggleFavorite(channel)
        #expect(harness.library.favoriteItems.map(\.kind) == [.channel, .series, .movie])
        #expect(harness.library.favorites == [channel.ref], "Live TV favorites stay channels only")
        #expect(harness.library.isFavorite(movie.ref))

        harness.library.refresh(id)
        await harness.library.job(for: id)?.wait()
        #expect(harness.library.playlist(id)?.currentGeneration == 2)
        #expect(harness.library.favoriteItems.count == 3)
        #expect(await harness.library.catalogItem(playlistID: id, key: movie.key) != nil, "still resolvable after refresh")

        harness.library.toggleFavorite(LibraryEntry(movie))
        #expect(!harness.library.isFavorite(movie.ref))
        #expect(harness.library.favoriteItems.count == 2)
    }

    @Test func identicalProviderIDsInTwoPlaylistsDontCollide() async throws {
        let a = try await harness.addAccount(panel, name: "A")
        var otherPanel = XtreamPanel()
        otherPanel.server = XtreamServer(baseURL: URL(string: "https://other.example.com")!)
        let b = try await harness.addAccount(otherPanel, name: "B")
        let movieA = try await harness.item(a, key: "m:10000")
        let movieB = try await harness.item(b, key: "m:10000")
        #expect(movieA.id != movieB.id)
        harness.library.toggleFavorite(LibraryEntry(movieA))
        #expect(harness.library.isFavorite(movieA.ref))
        #expect(!harness.library.isFavorite(movieB.ref))
        harness.library.saveProgress(playlistID: a, contentKey: "m:10000", title: "A", position: 600, duration: 5400)
        #expect(harness.library.resumePosition(playlistID: a, contentKey: "m:10000") == 600)
        #expect(harness.library.resumePosition(playlistID: b, contentKey: "m:10000") == nil)
        // Play URLs go to each playlist's own server.
        #expect(try harness.library.playURL(for: movieA).host() == "panel.example.com")
        #expect(try harness.library.playURL(for: movieB).host() == "other.example.com")
    }

    @Test func untrustedContainerExtensionsAreSanitized() {
        #expect(PlaylistLibrary.safeExtension("MKV") == "mkv")
        #expect(PlaylistLibrary.safeExtension(nil) == "mp4")
        #expect(PlaylistLibrary.safeExtension("mp4?token=x") == "mp4")
        #expect(PlaylistLibrary.safeExtension("../../etc") == "mp4")
        #expect(PlaylistLibrary.safeExtension("") == "mp4")
    }
}

/// M3U playlists: movies are only recognized from an unambiguous VOD address.
@MainActor
struct M3UClassificationTests {
    @Test func onlyXtreamStyleVODAddressesAreMovies() {
        func kind(_ text: String) -> M3UContentClassifier.Kind { M3UContentClassifier.classify(URL(string: text)!) }
        #expect(kind("http://line.example.com/movie/u/p/1234.mkv") == .movie(id: 1234, containerExtension: "mkv"))
        #expect(kind("https://line.example.com:8080/base/movie/u/p/77.MP4") == .movie(id: 77, containerExtension: "mp4"))
        #expect(kind("http://line.example.com/live/u/p/1234.ts") == .channel)
        #expect(kind("http://line.example.com/movie/u/p/1234.ts") == .channel, "live-style container")
        #expect(kind("http://line.example.com/movie/u/p/1234.m3u8") == .channel)
        #expect(kind("http://line.example.com/movies/action/film.mp4") == .channel, "no numeric id")
        #expect(kind("http://line.example.com/series/u/p/55.mkv") == .channel, "episodes stay channels")
        #expect(kind("http://line.example.com/u/p/1234") == .channel)
        #expect(kind("rtmp://line.example.com/movie/u/p/1.mp4") == .channel)
    }

    static let playlist = """
    #EXTM3U
    #EXTINF:-1 tvg-id="news" group-title="News",News One
    http://line.example.com/live/u/p/1001.ts
    #EXTINF:-1 group-title="Movies 24/7",Movies 24
    http://line.example.com/u/p/1002
    #EXTINF:-1 tvg-logo="https://img.example.com/m1.jpg" group-title="VOD | Action",Action Movie
    http://line.example.com/movie/u/p/5001.mkv
    #EXTINF:-1 group-title="VOD | Action",Another Action Movie
    http://line.example.com/movie/u/p/5002.mp4
    #EXTINF:-1 group-title="VOD | Drama",Drama Movie
    http://line.example.com/movie/u/p/5003.mp4
    #EXTINF:-1 group-title="Shows",Show S01 E01
    http://line.example.com/series/u/p/9001.mkv
    """

    @Test func importSplitsMoviesFromChannels() async throws {
        let harness = LibraryHarness()
        let id = try await harness.addRemote(Self.playlist)
        let info = try #require(harness.library.playlist(id))
        #expect(info.channelCount == 3, "news, Movies 24 and the episode stay channels")
        #expect(info.movieCount == 3)
        #expect(info.movieCategoryCount == 2)
        #expect(harness.library.catalog.channels.map(\.name).contains("Movies 24"))

        let movies = CatalogBrowserViewModel(kind: .movie, library: harness.library)
        await movies.activate()
        #expect(movies.items.map(\.title) == ["Action Movie", "Another Action Movie", "Drama Movie"])
        #expect(movies.categories[id]?.map(\.name) == ["VOD | Action", "VOD | Drama"])
        let movie = try #require(movies.items.first)
        #expect(movie.sealedURL != nil, "URL sealed, not stored in clear")
        #expect(movie.artworkURL?.absoluteString == "https://img.example.com/m1.jpg")
        #expect(try harness.library.playURL(for: movie).absoluteString == "http://line.example.com/movie/u/p/5001.mkv")

        // No details API for M3U movies; details still open.
        let detail = MovieDetailViewModel(route: ContentRoute(movie), library: harness.library)
        await detail.load()
        #expect(detail.phase == .loaded)
        #expect(detail.info == nil)
        #expect(detail.detailsError == nil)
    }

    @Test func plainM3UPlaylistsAreUnchanged() async throws {
        let harness = LibraryHarness()
        let id = try await harness.addRemote(Fixtures.basic)
        #expect(harness.library.playlist(id)?.channelCount == 4)
        #expect(harness.library.playlist(id)?.movieCount == 0)
    }
}
