import Foundation

/// Which catalogs the provider exposes (detected during sync).
struct XtreamCapabilities: Equatable, Sendable {
    var live = false
    var movies = false
    var series = false

    init(live: Bool = false, movies: Bool = false, series: Bool = false) {
        self.live = live
        self.movies = movies
        self.series = series
    }

    /// Stored on `Playlist.xtreamCapabilities` ("live,movies,series").
    init(raw: String?) {
        let parts = Set((raw ?? "").split(separator: ",").map(String.init))
        live = parts.contains("live")
        movies = parts.contains("movies")
        series = parts.contains("series")
    }

    var raw: String {
        [live ? "live" : nil, movies ? "movies" : nil, series ? "series" : nil].compactMap { $0 }.joined(separator: ",")
    }
}

/// Outcome of an Xtream sync, attached to `ImportSummary`.
struct XtreamSyncResult: Equatable, Sendable {
    var account: XtreamAccount
    var capabilities: XtreamCapabilities
    var liveFormat: String
    var movieCount = 0
    var seriesCount = 0
    var movieCategoryCount = 0
    var seriesCategoryCount = 0
    var authenticationDuration: Duration = .zero
    var fetchDuration: Duration = .zero
    var saveDuration: Duration = .zero
}

protocol XtreamSyncing: Sendable {
    func sync(
        _ login: XtreamLogin, playlistID: UUID, generation: Int,
        progress: @escaping @Sendable (ImportPhase) -> Void
    ) async throws -> ImportSummary
}

/// Signs in, downloads the live, movie and series catalogs (list metadata
/// only: details, episodes and artwork are fetched on demand later) and
/// writes them as one generation, so a sync is all-or-nothing like an M3U
/// import: if anything fails, the previous library stays untouched.
///
/// Requests are bounded (`maxConcurrentRequests`, default 2: providers
/// count API connections too) and queued live-first, so Live TV data
/// arrives first. A catalog the provider doesn't implement (HTTP 404, not
/// JSON…) is recorded as unsupported instead of failing the sync; transient
/// errors (after retries) and access errors do fail it.
struct XtreamSyncService: XtreamSyncing {
    let makeClient: @Sendable (XtreamLogin) -> any XtreamAPI
    let database: PlaylistDatabase
    var maxConcurrentRequests = 2
    var now: @Sendable () -> Date = { Date() }

    func sync(
        _ login: XtreamLogin, playlistID: UUID, generation: Int,
        progress: @escaping @Sendable (ImportPhase) -> Void
    ) async throws -> ImportSummary {
        let clock = ContinuousClock()
        let started = clock.now
        let client = makeClient(login)

        progress(.authenticating)
        let account: XtreamAccount
        do {
            account = try await client.account()
            try XtreamAuthenticationService.check(account, now: now())
        } catch {
            throw XtreamError.wrap(error)
        }
        let authDuration = clock.now - started

        progress(.fetching("Live TV"))
        let fetchStart = clock.now
        let limiter = AsyncSemaphore(permits: max(1, maxConcurrentRequests))
        @Sendable func limited<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
            try await limiter.acquire()
            defer { limiter.release() }
            return try await body()
        }

        // Live TV first: its two requests finish before the movie and
        // series requests start.
        async let liveCategories = Self.optional { try await limited { try await client.liveCategories() } }
        async let liveStreams = Self.optional { try await limited { try await client.liveStreams() } }
        let liveList = try await liveStreams
        let liveCategoryList = try await liveCategories
        try Task.checkCancellation()

        // Movies & series download while the live channels are saved.
        async let movieCategories = Self.optional { try await limited { try await client.movieCategories() } }
        async let movies = Self.optional { try await limited { try await client.movies() } }
        async let seriesCategories = Self.optional { try await limited { try await client.seriesCategories() } }
        async let series = Self.optional { try await limited { try await client.series() } }

        // Save live channels while the movie and series lists download.
        let saveStart = clock.now
        let live = liveList ?? LossyList()
        progress(.saving(done: 0, total: live.elements.count))
        let liveWrite = try await database.writeXtreamLive(
            live.elements, categories: liveCategoryList?.elements ?? [],
            playlistID: playlistID, generation: generation
        ) { done, total in progress(.saving(done: done, total: total)) }
        var saveDuration = clock.now - saveStart

        progress(.fetching("Movies & Series"))
        let movieList = try await movies
        let movieCategoryList = try await movieCategories
        let seriesList = try await series
        let seriesCategoryList = try await seriesCategories
        let fetchDuration = clock.now - fetchStart - saveDuration
        try Task.checkCancellation()

        let capabilities = XtreamCapabilities(live: liveList != nil, movies: movieList != nil, series: seriesList != nil)
        let movieCount = movieList?.elements.count ?? 0, seriesCount = seriesList?.elements.count ?? 0
        guard liveWrite.channelCount + movieCount + seriesCount > 0 else {
            if !capabilities.live && !capabilities.movies && !capabilities.series { throw XtreamError.notXtreamServer }
            throw XtreamError.emptyLibrary
        }

        progress(.saving(done: 0, total: movieCount + seriesCount))
        let catalogStart = clock.now
        let catalog = try await database.writeXtreamCatalog(
            movies: movieList?.elements ?? [], movieCategories: movieCategoryList?.elements ?? [],
            series: seriesList?.elements ?? [], seriesCategories: seriesCategoryList?.elements ?? [],
            playlistID: playlistID, generation: generation
        ) { done, total in progress(.saving(done: done, total: total)) }
        saveDuration += clock.now - catalogStart
        progress(.finishing)

        let skipped = (liveList?.skipped ?? 0) + (movieList?.skipped ?? 0) + (seriesList?.skipped ?? 0)
        var result = XtreamSyncResult(account: account, capabilities: capabilities, liveFormat: account.preferredLiveFormat)
        result.movieCount = catalog.movieCount
        result.seriesCount = catalog.seriesCount
        result.movieCategoryCount = catalog.movieCategoryCount
        result.seriesCategoryCount = catalog.seriesCategoryCount
        result.authenticationDuration = authDuration
        result.fetchDuration = fetchDuration
        result.saveDuration = saveDuration

        return ImportSummary(
            channelCount: liveWrite.channelCount, groupCount: liveWrite.groupCount,
            skippedCount: skipped, duplicateCount: liveWrite.duplicateCount + catalog.duplicateCount,
            isDirectStream: false, epgURLs: [],
            parseDuration: .zero, totalDuration: clock.now - started, xtream: result
        )
    }

    /// Runs a catalog request; `nil` when the provider doesn't implement it.
    /// Cancellation, access, rate-limit and transient errors propagate.
    static func optional<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T? {
        do {
            return try await body()
        } catch let error as XtreamError {
            switch error {
            case .invalidResponse, .notXtreamServer: return nil
            case .transport(.httpStatus(let code)) where code == 404 || code == 400 || code == 405 || code == 501
                || PlaylistImportError.isNonstandardStatus(code): return nil
            default: throw error
            }
        }
    }
}
