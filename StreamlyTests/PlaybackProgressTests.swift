import Foundation
import SwiftData
import Testing
@testable import Streamly

/// Season/episode structure from untrusted provider data.
struct EpisodeNavigatorTests {
    private func info(_ json: String) throws -> XtreamSeriesInfo {
        try JSONDecoder().decode(XtreamSeriesInfo.self, from: Data(json.utf8))
    }

    private func seasons(_ json: String = XtreamPanel.seriesInfo()) throws -> [SeasonItem] {
        EpisodeNavigator.seasons(from: try info(json))
    }

    @Test func ordersSeasonsWithSpecialsLastAndEpisodesByNumber() throws {
        let seasons = try seasons()
        #expect(seasons.map(\.number) == [1, 2, 0])
        #expect(seasons[0].episodes.map(\.episode.title) == ["S1E1", "S1E2", "S1E3"])
        #expect(seasons[2].title == "Specials")
        #expect(seasons[2].episodes.first?.code == "Special 1")
        #expect(seasons[0].episodes[1].code == "S1 · E2")
    }

    @Test func toleratesMissingDuplicateAndBadNumbers() throws {
        let json = #"""
        {"info":{"name":"Messy"},"episodes":{"3":[
          {"id":"a","episode_num":"0","title":"Zero"},
          {"id":"b","title":"No number"},
          {"id":"c","episode_num":2,"title":"Two"},
          {"id":"c","episode_num":2,"title":"Duplicate"},
          {"id":"d","episode_num":"x","title":"Garbage"},
          {"title":"No id"}],
          "5":[]}}
        """#
        let seasons = try seasons(json)
        #expect(seasons.map(\.number) == [3], "empty season 5 dropped, missing seasons 1–2 tolerated")
        let titles = seasons[0].episodes.map(\.episode.title)
        #expect(titles.first == "Two", "numbered episodes first")
        #expect(Set(titles) == ["Two", "Zero", "No number", "Garbage"])
        #expect(titles.count == 4, "duplicate id and id-less entry dropped")
        #expect(seasons[0].episodes.map(\.displayNumber) == [2, 2, 3, 4], "unnumbered use their position")
    }

    @Test func nextAndPreviousCrossSeasonsButNotIntoSpecials() throws {
        let seasons = try seasons()
        let s1 = seasons[0].episodes, s2 = seasons[1].episodes, specials = seasons[2].episodes
        #expect(EpisodeNavigator.next(after: s1[0].episode.id, in: seasons) == s1[1])
        #expect(EpisodeNavigator.next(after: s1[2].episode.id, in: seasons) == s2[0], "season transition")
        #expect(EpisodeNavigator.next(after: s2[1].episode.id, in: seasons) == nil, "finale: no special auto-plays")
        #expect(EpisodeNavigator.previous(before: s2[0].episode.id, in: seasons) == s1[2])
        #expect(EpisodeNavigator.previous(before: s1[0].episode.id, in: seasons) == nil)
        #expect(EpisodeNavigator.next(after: specials[0].episode.id, in: seasons) == nil)
        #expect(EpisodeNavigator.next(after: "unknown", in: seasons) == nil)
    }

    @Test func seasonGapsAreSkipped() throws {
        let seasons = try seasons(XtreamPanel.seriesInfo(seasons: [1: 1, 3: 1], specials: 0))
        #expect(seasons.map(\.number) == [1, 3])
        #expect(EpisodeNavigator.next(after: seasons[0].episodes[0].episode.id, in: seasons) == seasons[1].episodes[0])
    }

    private func progress(_ key: String, position: Double, finished: Bool, ago: TimeInterval) -> ProgressEntry {
        let container = PersistenceController.makeContainer(inMemory: true)
        let row = PlaybackProgress(playlistID: UUID(), contentKey: key, title: key, positionSeconds: position, durationSeconds: 2700,
                                   updatedAt: Date(timeIntervalSinceNow: -ago))
        row.isFinished = finished
        row.kindRaw = "episode"
        _ = container
        return ProgressEntry(row)
    }

    @Test func playTargetResumesContinuesOrStarts() throws {
        let seasons = try seasons()
        let s1 = seasons[0].episodes, s2 = seasons[1].episodes
        #expect(EpisodeNavigator.playTarget(seasons: seasons, progress: [:])?.action == .start)
        #expect(EpisodeNavigator.playTarget(seasons: seasons, progress: [:])?.episode == s1[0])

        let resume = [s1[1].key: progress(s1[1].key, position: 600, finished: false, ago: 10)]
        let target = try #require(EpisodeNavigator.playTarget(seasons: seasons, progress: resume))
        #expect(target.action == .resume)
        #expect(target.episode == s1[1])
        #expect(target.position == 600)
        #expect(target.title == "Continue S1 · E2")

        let finishedLast = [s1[0].key: progress(s1[0].key, position: 2700, finished: true, ago: 100),
                            s1[2].key: progress(s1[2].key, position: 2700, finished: true, ago: 5)]
        let next = try #require(EpisodeNavigator.playTarget(seasons: seasons, progress: finishedLast))
        #expect(next.action == .next)
        #expect(next.episode == s2[0], "most recent finished → next season")

        let all = [s2[1].key: progress(s2[1].key, position: 2700, finished: true, ago: 1)]
        #expect(EpisodeNavigator.playTarget(seasons: seasons, progress: all)?.action == .rewatch)

        let stale = [s1[2].key: progress(s1[2].key, position: 2700, finished: true, ago: 1),
                     "e:not-in-series": progress("e:not-in-series", position: 99, finished: false, ago: 0)]
        #expect(EpisodeNavigator.playTarget(seasons: seasons, progress: stale)?.episode == s2[0], "unknown keys ignored")
    }
}

/// Resume positions: thresholds, completion, Continue Watching, persistence.
@MainActor
struct ProgressPersistenceTests {
    let harness = LibraryHarness()

    private func update(_ position: Double, duration: Double? = 5400, watched: Double? = nil,
                        end: Bool = false, playlistID: UUID) -> ProgressUpdate {
        update("m:10000", position, duration: duration, watched: watched, end: end, playlistID: playlistID)
    }

    private func update(_ key: String, _ position: Double, duration: Double? = 5400, watched: Double? = nil,
                        end: Bool = false, playlistID: UUID) -> ProgressUpdate {
        ProgressUpdate(playlistID: playlistID, key: key, kind: key.hasPrefix("e:") ? .episode : .movie, title: "Title \(key)",
                       position: position, duration: duration, watchedSeconds: watched, reachedEnd: end,
                       seriesKey: key.hasPrefix("e:") ? "s:500" : nil)
    }

    @Test func thresholdsAndCompletion() async throws {
        let id = try await harness.addAccount()
        let library = harness.library
        #expect(!library.recordProgress(update(12, playlistID: id)), "accidental short play isn't saved")
        #expect(library.continueWatching.isEmpty)
        #expect(library.recordProgress(update(1200, playlistID: id)))
        #expect(library.continueWatching.map(\.key) == ["m:10000"])
        #expect(library.continueWatching.first?.fraction == 1200.0 / 5400.0)
        #expect(!library.recordProgress(update(10, watched: 8, playlistID: id)), "an accidental reopen keeps the old position")
        #expect(library.resumePosition(playlistID: id, contentKey: "m:10000") == 1200)

        #expect(library.recordProgress(update(5200, playlistID: id)), "≥ 95 % counts as watched")
        #expect(library.progress(playlistID: id, key: "m:10000")?.isFinished == true)
        #expect(library.continueWatching.isEmpty, "finished items leave Continue Watching")
        #expect(library.resumePosition(playlistID: id, contentKey: "m:10000") == nil)

        library.recordProgress(update("m:10001", 300, duration: nil, end: true, playlistID: id))
        #expect(library.progress(playlistID: id, key: "m:10001")?.isFinished == true, "end-of-media event without a duration")
    }

    @Test func thresholdsAreConfigurable() async throws {
        let id = try await harness.addAccount()
        harness.library.progressPolicy.minimumSeconds = 5
        harness.library.progressPolicy.completionFraction = 0.5
        #expect(harness.library.recordProgress(update(10, playlistID: id)))
        harness.library.recordProgress(update(3000, playlistID: id))
        #expect(harness.library.progress(playlistID: id, key: "m:10000")?.isFinished == true)
    }

    @Test func continueWatchingIsMostRecentFirstAndRemovable() async throws {
        let id = try await harness.addAccount()
        let library = harness.library
        library.recordProgress(update("m:10000", 100, playlistID: id))
        library.recordProgress(update("e:7001", 200, duration: 2700, playlistID: id))
        library.recordProgress(update("m:10001", 300, playlistID: id))
        #expect(library.continueWatching.map(\.key) == ["m:10001", "e:7001", "m:10000"])
        let episode = try #require(library.continueWatching.first { $0.key == "e:7001" })
        #expect(episode.kind == .episode)
        #expect(episode.seriesKey == "s:500")
        library.removeProgress(ChannelRef(playlistID: id, key: "m:10001"))
        #expect(library.continueWatching.map(\.key) == ["e:7001", "m:10000"])
        #expect(library.episodeProgress(playlistID: id, seriesKey: "s:500").keys.sorted() == ["e:7001"])

        library.setWatched(update("e:7001", 0, duration: 2700, playlistID: id), watched: true)
        #expect(library.progress(playlistID: id, key: "e:7001")?.isFinished == true)
        library.setWatched(update("e:7001", 0, playlistID: id), watched: false)
        #expect(library.progress(playlistID: id, key: "e:7001") == nil)

        // Disabled playlists are hidden, deleted ones removed.
        await library.setEnabled(id, false)
        library.reloadContinueWatching()
        #expect(library.continueWatching.isEmpty)
        await library.setEnabled(id, true)
        library.reloadContinueWatching()
        #expect(library.continueWatching.count == 1)
        await library.delete(id)
        #expect(library.continueWatching.isEmpty)
    }

    @Test func progressSurvivesRefreshCredentialChangeAndRestart() async throws {
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "library.store")
        let store = InMemorySecureStore()
        let panel = XtreamPanel()
        let id: UUID
        do {
            let h = LibraryHarness(container: try PersistenceController.makeContainerThrowing(url: url), store: store)
            id = try await h.addAccount(panel)
            h.library.recordProgress(update("m:10002", 900, playlistID: id))
            h.library.recordPlayback(LibraryEntry(playlistID: id, key: "m:10002", kind: .movie, title: "Movie 3", subtitle: nil, artworkURL: nil))
            h.library.toggleFavorite(LibraryEntry(try await h.item(id, key: "s:501")))
            h.library.refresh(id)
            await h.library.job(for: id)?.wait()
            var changed = panel.login
            changed.credentials.password = "a-new-synthetic-password"
            var newPanel = panel
            newPanel.credentials = changed.credentials
            newPanel.serve(on: h.downloader)
            try h.library.updateXtreamLogin(id, login: changed)
            await h.library.job(for: id)?.wait()
            #expect(h.library.playlist(id)?.status == .ready)
            #expect(h.library.resumePosition(playlistID: id, contentKey: "m:10002") == 900)
        }
        // "Restart": a new container and library on the same store.
        let h2 = LibraryHarness(container: try PersistenceController.makeContainerThrowing(url: url), store: store)
        await h2.library.bootstrap()
        #expect(h2.library.resumePosition(playlistID: id, contentKey: "m:10002") == 900)
        #expect(h2.library.continueWatching.map(\.key) == ["m:10002"])
        #expect(h2.library.historyItems.first?.kind == .movie)
        #expect(h2.library.favoriteItems.first?.kind == .series)
    }

    @Test func historyMixesKindsAndEntriesCanBeRemoved() async throws {
        let id = try await harness.addAccount()
        let library = harness.library
        let channel = try #require(library.catalog.channels.first)
        library.recordPlayback(channel)
        library.recordPlayback(LibraryEntry(playlistID: id, key: "m:10000", kind: .movie, title: "Movie 1", subtitle: nil, artworkURL: nil))
        library.recordPlayback(LibraryEntry(playlistID: id, key: "e:7001", kind: .episode, title: "S1E1", subtitle: "Series 1 · S1 · E1",
                                            artworkURL: nil, seriesKey: "s:500"))
        #expect(library.historyItems.map(\.kind) == [.episode, .movie, .channel])
        #expect(library.recents == [channel.ref], "Live TV recents stay channels only")
        #expect(ContentRoute(library.historyItems[0])?.key == "s:500", "episodes open their series")
        library.removeHistoryEntry(ChannelRef(playlistID: id, key: "m:10000"))
        #expect(library.historyItems.map(\.kind) == [.episode, .channel])
        library.clearHistory()
        #expect(library.historyItems.isEmpty)
    }
}

@MainActor
struct SchemaV4MigrationTests {
    /// A V3 (Phase 2) store opens with V4: existing favorites/history become
    /// channel entries, progress keeps its position, movies get no sealed URL.
    @Test func v3StoreMigratesToV4() throws {
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "v3.store")
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: StreamlySchemaV3.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let context = ModelContext(container)
            let playlist = StreamlySchemaV3.Playlist(name: "Phase 2", kind: .xtream, sourceHint: "https://panel.example.com")
            playlist.id = id
            playlist.currentGeneration = 1
            playlist.movieCount = 1
            context.insert(playlist)
            context.insert(StreamlySchemaV3.Favorite(playlistID: id, channelKey: "x:1", channelName: "Channel"))
            context.insert(StreamlySchemaV3.PlaybackHistory(playlistID: id, channelKey: "x:1", channelName: "Channel"))
            context.insert(StreamlySchemaV3.PlaybackProgress(playlistID: id, contentKey: "m:5", title: "Movie", positionSeconds: 1234, durationSeconds: 5400))
            context.insert(StreamlySchemaV3.Movie(playlistID: id, generation: 1, streamID: 5, name: "Movie", searchText: "movie", categoryID: nil,
                                                  posterURLString: nil, rating: nil, year: nil, addedAt: nil, containerExtension: "mp4", sortIndex: 0))
            try context.save()
        }
        let v4 = try PersistenceController.makeContainerThrowing(url: url)
        let context = ModelContext(v4)
        let favorite = try #require(try context.fetch(FetchDescriptor<Favorite>()).first)
        #expect(favorite.kindRaw == "channel")
        #expect(favorite.artworkURLString == nil)
        let history = try #require(try context.fetch(FetchDescriptor<PlaybackHistory>()).first)
        #expect(history.kindRaw == "channel")
        #expect(history.seriesKey == nil)
        let progress = try #require(try context.fetch(FetchDescriptor<PlaybackProgress>()).first)
        #expect(progress.positionSeconds == 1234)
        #expect(progress.kindRaw == "movie")
        #expect(progress.completedAt == nil)
        let movie = try #require(try context.fetch(FetchDescriptor<Movie>()).first)
        #expect(movie.encryptedStreamURL == nil)
        #expect(movie.stableKey == "m:5")
        // Library entries read the migrated rows.
        #expect(LibraryEntry(favorite).kind == .channel)
        #expect(ProgressEntry(progress).kind == .movie)
    }
}
