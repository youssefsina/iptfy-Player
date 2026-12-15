import Foundation
import SwiftData
import Testing
@testable import Streamly

/// Xtream accounts through the whole library: sync, storage, refresh,
/// favorites, deletion, playback URLs and the login form.
@MainActor
struct XtreamLibraryTests {
    let harness = LibraryHarness()
    let panel = XtreamPanel()

    @discardableResult
    private func addAccount(name: String = "Provider", liveCount: Int = 6, movieCount: Int = 5, seriesCount: Int = 3,
                            panel: XtreamPanel? = nil) async throws -> UUID {
        let panel = panel ?? self.panel
        panel.serve(on: harness.downloader, liveCount: liveCount, movieCount: movieCount, seriesCount: seriesCount)
        let id = try harness.library.addXtreamPlaylist(name: name, login: panel.login)
        await harness.library.job(for: id)?.wait()
        return id
    }

    private func info(_ id: UUID) throws -> PlaylistInfo { try #require(harness.library.playlist(id)) }

    @Test func syncImportsLiveMoviesAndSeries() async throws {
        let id = try await addAccount()
        let playlist = try info(id)
        #expect(playlist.kind == .xtream)
        #expect(playlist.status == .ready)
        #expect(playlist.channelCount == 6)
        #expect(playlist.groupCount == 3)
        #expect(playlist.movieCount == 5)
        #expect(playlist.seriesCount == 3)
        #expect(playlist.movieCategoryCount == 4)
        #expect(playlist.seriesCategoryCount == 2)
        #expect(playlist.liveOutputFormat == "ts")
        #expect(playlist.sourceHint == "https://panel.example.com:8443/base")

        let account = try #require(playlist.account)
        #expect(account.status == "Active")
        #expect(account.maxConnections == 2)
        #expect(account.activeConnections == 1)
        #expect(account.outputFormats == ["m3u8", "ts", "rtmp"])
        #expect(account.timezone == "Europe/London")
        #expect(account.capabilities == XtreamCapabilities(live: true, movies: true, series: true))
        #expect(!account.isExpired)

        // Groups follow the provider's category order.
        let groups = harness.library.catalog.groups(for: id).map(\.name)
        #expect(groups == ["News", "Sports", "Kids"])

        let summary = try #require(harness.library.job(for: id)).state
        guard case .finished(let result) = summary else { Issue.record("not finished"); return }
        #expect(result.description.contains("6 live channels"))
        #expect(result.description.contains("5 movies"))
    }

    @Test func liveCatalogIsRequestedFirst() async throws {
        let api = FakeXtreamAPI()
        api.liveResult = .success([XtreamLiveChannel(streamID: 1, name: "A")])
        let sync = XtreamSyncService(makeClient: { _ in api }, database: harness.library.database, maxConcurrentRequests: 1)
        _ = try await sync.sync(panel.login, playlistID: UUID(), generation: 1) { _ in }
        #expect(api.calls.first == "account")
        #expect(Set(api.calls.prefix(3)) == ["account", "liveCategories", "live"], "live catalog before movies/series")
        #expect(Set(api.calls) == ["account", "liveCategories", "live", "movieCategories", "movies", "seriesCategories", "series"])
    }

    @Test func playURLIsBuiltFromKeychainCredentials() async throws {
        let id = try await addAccount()
        let channel = try #require(harness.library.catalog.channels(for: id).first)
        #expect(channel.xtreamStreamID == 1)
        #expect(channel.encryptedStreamURL.isEmpty, "no stream URL is stored for Xtream channels")
        let url = try harness.library.streamURL(for: channel)
        #expect(url.absoluteString == "https://panel.example.com:8443/base/live/demo%20user/p%40ss%2Bw%2Frd%261/1.ts")

        harness.library.setLiveOutputFormat(id, "m3u8")
        #expect(try harness.library.streamURL(for: channel).pathExtension == "m3u8")
        harness.library.setLiveOutputFormat(id, "exe")
        #expect(try info(id).liveOutputFormat == "m3u8", "only ts/m3u8 are accepted")
    }

    @Test func credentialsLiveOnlyInTheKeychain() async throws {
        let id = try await addAccount()
        let login = try #require(harness.library.xtreamLogin(for: id))
        #expect(login == panel.login)
        #expect(harness.store.count == 1, "one Keychain item per playlist")

        // Nothing in the SwiftData store contains the password or username.
        let context = ModelContext(harness.container)
        let playlist = try #require(try context.fetch(FetchDescriptor<Playlist>()).first)
        let stored = [playlist.name, playlist.sourceHint, playlist.lastErrorMessage ?? "", playlist.accountOutputFormats ?? "",
                      playlist.legacySourceURL?.absoluteString ?? ""].joined(separator: "|")
        #expect(!stored.contains("p@ss"))
        #expect(!stored.contains("demo"))
        for channel in try context.fetch(FetchDescriptor<Channel>()) {
            #expect(!channel.searchText.contains("p@ss"))
            #expect(channel.encryptedStreamURL.isEmpty)
        }
        let info = try info(id)
        #expect(!String(describing: info).contains("p@ss"))
    }

    @Test func deletingRemovesCredentialsAndAllData() async throws {
        let id = try await addAccount()
        let channel = try #require(harness.library.catalog.channels(for: id).first)
        harness.library.toggleFavorite(channel)
        harness.library.recordPlayback(channel)
        harness.library.saveProgress(playlistID: id, contentKey: "m:10000", title: "Movie 1", position: 120, duration: 3600)

        await harness.library.delete(id)

        #expect(harness.library.playlist(id) == nil)
        #expect(harness.store.count == 0, "Keychain item removed")
        #expect(harness.library.xtreamLogin(for: id) == nil)
        let context = ModelContext(harness.container)
        #expect(try context.fetchCount(FetchDescriptor<Channel>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Movie>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Series>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ContentCategory>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Favorite>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PlaybackHistory>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PlaybackProgress>()) == 0)
    }

    @Test func refreshKeepsFavoritesHistoryAndIDs() async throws {
        let id = try await addAccount()
        let channels = harness.library.catalog.channels(for: id)
        let favorite = try #require(channels.first { $0.name == "Channel 3" })
        harness.library.toggleFavorite(favorite)
        harness.library.recordPlayback(favorite)
        let generation = try info(id).currentGeneration

        // The provider renames and reorders channels; stream ids are stable.
        let renamed = XtreamPanel.live(6).replacingOccurrences(of: "\"Channel 3\"", with: "\"Channel Three HD\"")
        harness.downloader.set(.text(renamed), for: panel.url("get_live_streams"))
        harness.library.refresh(id)
        await harness.library.job(for: id)?.wait()

        #expect(try info(id).currentGeneration == generation + 1)
        #expect(harness.library.favorites.count == 1)
        let refreshed = try #require(harness.library.catalog.channels(for: id).first { $0.key == favorite.key })
        #expect(refreshed.name == "Channel Three HD")
        #expect(harness.library.isFavorite(refreshed.ref))
        #expect(harness.library.recents.map(\.key) == [favorite.key])
        // Old generation rows are gone.
        let context = ModelContext(harness.container)
        let current = try info(id).currentGeneration
        #expect(try context.fetchCount(FetchDescriptor<Movie>(predicate: #Predicate { $0.generation != current })) == 0)
    }

    @Test func failedRefreshKeepsTheCachedLibrary() async throws {
        let id = try await addAccount()
        let before = harness.library.catalog.channels(for: id).count

        harness.downloader.set(.failure(.httpStatus(503)), for: panel.url("get_live_streams"))
        harness.library.refresh(id)
        await harness.library.job(for: id)?.wait()

        let playlist = try info(id)
        #expect(playlist.status == .failed)
        #expect(playlist.lastErrorMessage?.isEmpty == false)
        #expect(harness.library.catalog.channels(for: id).count == before, "cache kept")
        #expect(playlist.movieCount == 5)
        let context = ModelContext(harness.container)
        #expect(try context.fetchCount(FetchDescriptor<Channel>()) == before, "failed generation discarded")
        #expect(try context.fetchCount(FetchDescriptor<Movie>()) == 5)
    }

    @Test func expiredAccountOnRefreshIsRecordedNotConfusedWithNetwork() async throws {
        let id = try await addAccount()
        harness.downloader.set(.text(XtreamPanel.account(status: "Expired", expires: Date(timeIntervalSince1970: 1_600_000_000))), for: panel.url(nil))
        harness.library.refresh(id)
        let job = try #require(harness.library.job(for: id))
        await job.wait()
        #expect(job.xtreamError?.category == .expired)
        let playlist = try info(id)
        #expect(playlist.account?.isExpired == true)
        // Shown with a playback failure (provider data only).
        let notice = try #require(harness.library.accountNotice(for: id))
        #expect(notice.contains("expired on"))
        #expect(!notice.contains("panel.example.com"))
        #expect(playlist.account?.status == "Expired")
        #expect(harness.library.catalog.channels(for: id).count == 6, "cache kept")

        // A network failure leaves the account status alone.
        panel.serve(on: harness.downloader)
        harness.library.refresh(id)
        await harness.library.job(for: id)?.wait()
        harness.downloader.set(.failure(.timedOut), for: panel.url(nil))
        let error = await harness.library.reconnect(id)
        #expect(error?.category == .timeout)
        #expect(try info(id).account?.status == "Active")
    }

    @Test func reconnectUpdatesAccountWithoutDownloadingCatalog() async throws {
        let id = try await addAccount()
        let requests = harness.downloader.requestedURLs.count
        harness.downloader.set(.text(XtreamPanel.account(maxConnections: "5")), for: panel.url(nil))
        let error = await harness.library.reconnect(id)
        #expect(error == nil)
        #expect(try info(id).account?.maxConnections == 5)
        #expect(harness.downloader.requestedURLs.count == requests + 1)
    }

    @Test func cancelledSyncKeepsPreviousLibrary() async throws {
        let id = try await addAccount()
        harness.downloader.set(.hang, for: panel.url("get_vod_streams"))
        harness.library.refresh(id)
        try await Task.sleep(for: .milliseconds(100))
        harness.library.cancelImport(id)
        await harness.library.job(for: id)?.wait()

        let playlist = try info(id)
        #expect(playlist.status == .ready)
        #expect(playlist.currentGeneration == 1)
        let context = ModelContext(harness.container)
        #expect(try context.fetchCount(FetchDescriptor<Channel>()) == 6, "partial generation discarded")
        #expect(try context.fetchCount(FetchDescriptor<Movie>()) == 5)
    }

    @Test func interruptedSyncLeftoversArePurgedAtLaunch() async throws {
        let id = try await addAccount()
        // Simulate a crash mid-sync: rows of generation 2 were written, never activated.
        _ = try await harness.library.database.writeXtreamLive([XtreamLiveChannel(streamID: 99, name: "Orphan")], categories: [],
                                                                 playlistID: id, generation: 2) { _, _ in }
        _ = try await harness.library.database.writeXtreamCatalog(movies: [XtreamMovie(streamID: 1, name: "Orphan")], movieCategories: [],
                                                                    series: [], seriesCategories: [], playlistID: id, generation: 2) { _, _ in }

        let restarted = PlaylistLibrary(container: harness.container, secrets: PlaylistSecretsStore(store: harness.store),
                                        importer: PlaylistImportService(downloader: harness.downloader, database: PlaylistDatabase(container: harness.container)))
        await restarted.bootstrap()
        let context = ModelContext(harness.container)
        #expect(try context.fetchCount(FetchDescriptor<Channel>()) == 6)
        #expect(try context.fetchCount(FetchDescriptor<Movie>()) == 5)
        #expect(restarted.catalog.channels(for: id).count == 6)
        #expect(restarted.playlist(id)?.account?.status == "Active", "account snapshot persisted across restart")
    }

    @Test func duplicatesAreRemoved() async throws {
        let live = "[" + [XtreamPanel.live(3), XtreamPanel.live(2)].map { $0.dropFirst().dropLast() }.joined(separator: ",") + "]"
        panel.serve(on: harness.downloader, liveJSON: live)
        harness.downloader.set(.text("[" + [XtreamPanel.movies(2), XtreamPanel.movies(2)].map { $0.dropFirst().dropLast() }.joined(separator: ",") + "]"),
                               for: panel.url("get_vod_streams"))
        let id = try harness.library.addXtreamPlaylist(name: "Dupes", login: panel.login)
        await harness.library.job(for: id)?.wait()
        #expect(try info(id).channelCount == 3)
        #expect(try info(id).movieCount == 2)
        guard case .finished(let summary) = harness.library.job(for: id)?.state else { Issue.record("not finished"); return }
        #expect(summary.duplicateCount == 4)
    }

    @Test func missingCatalogsAreOptional() async throws {
        panel.serve(on: harness.downloader, moviesSupported: false, seriesSupported: false)
        let id = try harness.library.addXtreamPlaylist(name: "Live only", login: panel.login)
        await harness.library.job(for: id)?.wait()
        let playlist = try info(id)
        #expect(playlist.status == .ready)
        #expect(playlist.channelCount == 6)
        #expect(playlist.movieCount == 0)
        #expect(playlist.account?.capabilities == XtreamCapabilities(live: true, movies: false, series: false))
    }

    @Test func emptyAccountFails() async throws {
        panel.serve(on: harness.downloader, liveCount: 0, movieCount: 0, seriesCount: 0)
        let id = try harness.library.addXtreamPlaylist(name: "Empty", login: panel.login)
        await harness.library.job(for: id)?.wait()
        #expect(try info(id).status == .failed)
        #expect(harness.library.job(for: id)?.xtreamError == .emptyLibrary)
    }

    @Test func malformedEntriesAreSkippedNotFatal() async throws {
        panel.serve(on: harness.downloader, liveJSON: #"[{"stream_id":1,"name":"Good"},{"name":"no id"},"junk",{"stream_id":2,"name":"Also good"}]"#)
        let id = try harness.library.addXtreamPlaylist(name: "Messy", login: panel.login)
        await harness.library.job(for: id)?.wait()
        #expect(try info(id).channelCount == 2)
        guard case .finished(let summary) = harness.library.job(for: id)?.state else { Issue.record("not finished"); return }
        #expect(summary.skippedCount == 2)
    }

    @Test func multipleAccountsAndMixedM3U() async throws {
        let first = try await addAccount(name: "A")
        var second = XtreamPanel()
        second.server = XtreamServer(baseURL: URL(string: "http://other.example.com:8080")!)
        second.credentials = XtreamCredentials(username: "u2", password: "p2")
        let secondID = try await addAccount(name: "B", liveCount: 4, panel: second)
        let m3u = try await harness.addRemote(Fixtures.basic)

        #expect(harness.library.playlists.count == 3)
        #expect(harness.library.catalog.channels(for: first).count == 6)
        #expect(harness.library.catalog.channels(for: secondID).count == 4)
        #expect(harness.library.catalog.channels(for: m3u).count == 4)
        #expect(harness.store.count == 3)

        // Same stream id on two accounts: distinct channels, distinct URLs.
        let a = try #require(harness.library.catalog.channels(for: first).first)
        let b = try #require(harness.library.catalog.channels(for: secondID).first)
        #expect(a.key == b.key)
        #expect(a.ref != b.ref)
        #expect(try harness.library.streamURL(for: b).absoluteString == "http://other.example.com:8080/live/u2/p2/1.ts")
        #expect(try harness.library.streamURL(for: harness.library.catalog.channels(for: m3u)[0]).absoluteString == Fixtures.streamURLs[0])

        await harness.library.delete(first)
        #expect(harness.library.catalog.channels(for: secondID).count == 4)
        #expect(harness.store.count == 2)
    }

    @Test func updatingCredentialsResyncsAndKeepsFavorites() async throws {
        let id = try await addAccount()
        let channel = try #require(harness.library.catalog.channels(for: id).first)
        harness.library.toggleFavorite(channel)

        var updated = panel
        updated.credentials.password = "new-password"
        updated.serve(on: harness.downloader)
        try harness.library.updateXtreamLogin(id, login: updated.login)
        await harness.library.job(for: id)?.wait()

        #expect(harness.library.xtreamLogin(for: id)?.credentials.password == "new-password")
        #expect(try info(id).status == .ready)
        #expect(harness.library.favorites.count == 1)
        #expect(try harness.library.streamURL(for: channel).absoluteString.contains("new-password"))
    }

    @Test func catalogQueriesAndProgress() async throws {
        let id = try await addAccount(movieCount: 30, seriesCount: 6)
        let categories = try await harness.library.movieCategories(id)
        #expect(categories.map(\.name) == ["Action", "Comedy", "Drama", "Docs"])
        #expect(categories.map(\.itemCount) == [8, 8, 7, 7])
        #expect(try await harness.library.seriesCategories(id).map(\.itemCount) == [3, 3])

        let page = try await harness.library.movies(id, offset: 10, limit: 5)
        #expect(page.map(\.name) == ["Movie 11", "Movie 12", "Movie 13", "Movie 14", "Movie 15"])
        #expect(try await harness.library.movies(id, categoryID: "2").count == 8)
        #expect(try await harness.library.movies(id, search: "movie 2").map(\.name).contains("Movie 25"))
        #expect(try await harness.library.series(id, search: "drama").count == 6)

        let movie = try #require(page.first)
        #expect(movie.key == "m:10010")
        #expect(try harness.library.movieURL(movie).absoluteString.hasSuffix("/movie/demo%20user/p%40ss%2Bw%2Frd%261/10010.mkv"))

        #expect(harness.library.resumePosition(playlistID: id, contentKey: movie.key) == nil)
        harness.library.saveProgress(playlistID: id, contentKey: movie.key, title: movie.name, position: 10, duration: 5400)
        #expect(harness.library.resumePosition(playlistID: id, contentKey: movie.key) == nil, "too short to resume")
        harness.library.saveProgress(playlistID: id, contentKey: movie.key, title: movie.name, position: 1800, duration: 5400)
        #expect(harness.library.resumePosition(playlistID: id, contentKey: movie.key) == 1800)
        harness.library.saveProgress(playlistID: id, contentKey: movie.key, title: movie.name, position: 5300, duration: 5400)
        #expect(harness.library.resumePosition(playlistID: id, contentKey: movie.key) == nil, "finished")
        harness.library.saveProgress(playlistID: id, contentKey: movie.key, title: movie.name, position: .nan, duration: nil)
        #expect(try ModelContext(harness.container).fetchCount(FetchDescriptor<PlaybackProgress>()) == 1)

        // Progress survives a refresh (keyed by stream id).
        harness.library.saveProgress(playlistID: id, contentKey: movie.key, title: movie.name, position: 600, duration: 5400)
        harness.library.refresh(id)
        await harness.library.job(for: id)?.wait()
        #expect(harness.library.resumePosition(playlistID: id, contentKey: movie.key) == 600)
    }

    @Test func channelSwitchingAndPlaybackCleanup() async throws {
        let id = try await addAccount()
        let engine = MockPlaybackEngine()
        let vm = LiveTVViewModel(library: harness.library, player: PlayerViewModel(engine: engine))
        vm.searchDebounce = .zero
        vm.selection = .all
        await vm.refreshVisibleChannels()
        let channels = vm.visibleChannels
        #expect(channels.count == 6)

        vm.play(channels[0])
        vm.playNext()
        vm.playNext()
        vm.playPrevious()
        #expect(engine.playedURLs.map(\.lastPathComponent) == ["1.ts", "2.ts", "3.ts", "2.ts"])
        #expect(engine.maxConcurrentStreams == 1, "previous session closed before each switch")
        #expect(engine.openStreams == 1)

        // Deleting the playing account stops playback.
        await harness.library.delete(id)
        #expect(engine.stopCount == 1)
        #expect(engine.openStreams == 0)
        #expect(vm.currentChannel == nil)
    }
}

// MARK: - Login form

@MainActor
struct XtreamLoginViewModelTests {
    let harness = LibraryHarness()
    let panel = XtreamPanel()

    private func makeViewModel() -> XtreamLoginViewModel {
        let vm = XtreamLoginViewModel(library: harness.library)
        vm.serverText = panel.server.baseURL.absoluteString
        vm.username = panel.credentials.username
        vm.password = panel.credentials.password
        return vm
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func validation() {
        let vm = XtreamLoginViewModel(library: harness.library)
        #expect(!vm.canSubmit)
        vm.serverText = "ftp://x.example.com"
        vm.username = "u"
        vm.password = "p"
        #expect(!vm.canSubmit)
        vm.submit()
        #expect(vm.serverMessage == XtreamServer.ParseError.unsupportedScheme.localizedDescription)
        vm.serverText = "http://x.example.com:8080"
        #expect(vm.canSubmit)
        #expect(vm.serverIsInsecure)
        #expect(vm.serverMessage?.contains("isn't encrypted") == true)
        vm.serverText = "https://x.example.com"
        #expect(vm.serverMessage == nil)
        vm.password = ""
        #expect(!vm.canSubmit)
        #expect(vm.credentialsMessage != nil)
    }

    @Test func pastedLinkFillsCredentials() {
        let vm = XtreamLoginViewModel(library: harness.library)
        vm.serverText = "http://line.example.com:8080/get.php?username=alice&password=s3cret&type=m3u_plus"
        vm.serverTextChanged()
        #expect(vm.serverText == "http://line.example.com:8080")
        #expect(vm.username == "alice")
        #expect(vm.password == "s3cret")
    }

    @Test func passwordToggle() {
        let vm = makeViewModel()
        #expect(!vm.showsPassword)
        vm.showsPassword.toggle()
        #expect(vm.showsPassword)
    }

    @Test func successfulAddSyncsAndFinishes() async throws {
        panel.serve(on: harness.downloader)
        let vm = makeViewModel()
        vm.name = "My Provider"
        vm.submit()
        #expect(vm.phase == .connecting)
        #expect(!vm.canSubmit, "no duplicate submissions while busy")
        vm.submit()
        await waitUntil { vm.isFinished || vm.phase.isError }
        #expect(vm.isFinished)
        guard case .success(let text) = vm.phase else { Issue.record("phase \(vm.phase)"); return }
        #expect(text.contains("6 live channels"))
        #expect(harness.library.playlists.count == 1)
        #expect(harness.library.playlists.first?.name == "My Provider")
    }

    @Test func wrongPasswordNeverCreatesAPlaylist() async throws {
        panel.serve(on: harness.downloader, account: XtreamPanel.account(auth: 0))
        let vm = makeViewModel()
        vm.submit()
        await waitUntil { !vm.isBusy }
        guard case .authenticationFailed = vm.phase else { Issue.record("phase \(vm.phase)"); return }
        #expect(harness.library.playlists.isEmpty)
        #expect(harness.store.count == 0)
        #expect(vm.canSubmit, "can try again")
    }

    @Test func expiredAndUnavailableAreDistinct() async throws {
        panel.serve(on: harness.downloader, account: XtreamPanel.account(status: "Expired"))
        let vm = makeViewModel()
        vm.testConnection()
        await waitUntil { !vm.isBusy }
        guard case .accountExpired = vm.phase else { Issue.record("phase \(vm.phase)"); return }

        harness.downloader.set(.failure(.cannotConnect), for: panel.url(nil))
        vm.testConnection()
        await waitUntil { !vm.isBusy }
        guard case .serverUnavailable = vm.phase else { Issue.record("phase \(vm.phase)"); return }

        harness.downloader.set(.failure(.timedOut), for: panel.url(nil))
        vm.testConnection()
        await waitUntil { !vm.isBusy }
        #expect(vm.phase.title == "Connection timed out")
    }

    @Test func testConnectionShowsAccountWithoutAdding() async throws {
        panel.serve(on: harness.downloader)
        let vm = makeViewModel()
        vm.testConnection()
        await waitUntil { !vm.isBusy }
        guard case .success(let text) = vm.phase else { Issue.record("phase \(vm.phase)"); return }
        #expect(text.contains("Status: Active"))
        #expect(text.contains("1 of 2 connections in use"))
        #expect(!text.contains("p@ss"))
        #expect(vm.testedAccount != nil)
        #expect(harness.library.playlists.isEmpty)
    }

    @Test func cancelDuringSyncAndDismissCleansUp() async throws {
        panel.serve(on: harness.downloader)
        harness.downloader.set(.hang, for: panel.url("get_live_streams"))
        let vm = makeViewModel()
        vm.submit()
        await waitUntil { vm.activePlaylistID != nil }
        #expect(harness.library.playlists.count == 1)
        vm.cancel()
        await waitUntil { vm.phase == .cancelled }
        #expect(vm.phase == .cancelled)
        await vm.dismiss()
        #expect(harness.library.playlists.isEmpty, "never-synced account removed")
        #expect(harness.store.count == 0, "and its Keychain item")
    }

    @Test func editPrefillsAndSaves() async throws {
        panel.serve(on: harness.downloader)
        let id = try harness.library.addXtreamPlaylist(name: "Edit me", login: panel.login)
        await harness.library.job(for: id)?.wait()

        let vm = XtreamLoginViewModel(library: harness.library, playlistID: id)
        #expect(vm.name == "Edit me")
        #expect(vm.serverText == "https://panel.example.com:8443/base")
        #expect(vm.username == "demo user")
        #expect(vm.password == "p@ss+w/rd&1")
        vm.name = "Renamed"
        vm.submit()
        await waitUntil { vm.isFinished || vm.phase.isError }
        #expect(vm.isFinished)
        #expect(harness.library.playlist(id)?.name == "Renamed")
        await vm.dismiss()
        #expect(harness.library.playlist(id) != nil, "editing never deletes")
    }
}

// MARK: - Migration

struct XtreamMigrationTests {
    /// A V2 (Phase 1) store opens with V3: playlists, channels, favorites and
    /// history are kept; new attributes get their defaults.
    @Test func v2StoreMigratesToV3() throws {
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "v2.store")
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: StreamlySchemaV2.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let context = ModelContext(container)
            let playlist = StreamlySchemaV2.Playlist(name: "Phase 1", kind: .m3uURL, sourceHint: "https://p1.example.com")
            playlist.id = id
            playlist.currentGeneration = 1
            playlist.channelCount = 1
            context.insert(playlist)
            context.insert(StreamlySchemaV2.Channel(
                playlistID: id, generation: 1, stableKey: "u:abc", name: "Old Channel", searchText: "old channel",
                number: 5, groupName: "News", logoURLString: nil, tvgID: nil, tvgName: nil, sortIndex: 0,
                encryptedStreamURL: Data([1, 2, 3])
            ))
            context.insert(StreamlySchemaV2.Favorite(playlistID: id, channelKey: "u:abc", channelName: "Old Channel"))
            context.insert(StreamlySchemaV2.PlaybackHistory(playlistID: id, channelKey: "u:abc", channelName: "Old Channel"))
            try context.save()
        }

        let v3 = try PersistenceController.makeContainerThrowing(url: url)
        let context = ModelContext(v3)
        let playlist = try #require(try context.fetch(FetchDescriptor<Playlist>()).first)
        #expect(playlist.id == id)
        #expect(playlist.kind == .m3uURL)
        #expect(playlist.currentGeneration == 1)
        #expect(playlist.liveOutputFormat == "ts")
        #expect(playlist.movieCount == 0)
        #expect(playlist.accountStatus == nil)
        #expect(playlist.accountCheckedAt == nil)
        let channel = try #require(try context.fetch(FetchDescriptor<Channel>()).first)
        #expect(channel.name == "Old Channel")
        #expect(channel.encryptedStreamURL == Data([1, 2, 3]))
        #expect(channel.xtreamStreamID == nil)
        #expect(try context.fetchCount(FetchDescriptor<Favorite>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<PlaybackHistory>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Movie>()) == 0)

        // The migrated store accepts the new models.
        context.insert(Movie(playlistID: id, generation: 1, streamID: 1, name: "M", searchText: "m", categoryID: nil,
                             posterURLString: nil, rating: nil, year: nil, addedAt: nil, containerExtension: "mp4", sortIndex: 0))
        try context.save()
    }
}
