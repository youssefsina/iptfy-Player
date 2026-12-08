import Foundation
import SwiftData
import Testing
@testable import Streamly

@MainActor
struct PlaylistLibraryTests {
    @Test func createImportsChannelsGroupsAndSummary() async throws {
        let h = LibraryHarness()
        let id = try await h.addRemote(Fixtures.basic, name: "My List")

        let info = try #require(h.library.playlist(id))
        #expect(info.name == "My List")
        #expect(info.status == .ready)
        #expect(info.channelCount == 4)
        #expect(info.groupCount == 4)
        #expect(info.lastRefreshedAt != nil)
        #expect(info.hasEPGSource)
        #expect(info.sourceHint == "https://provider.example.com", "only the host is shown")

        guard case .finished(let summary) = h.library.job(for: id)?.state else {
            Issue.record("import did not finish"); return
        }
        #expect(summary.description == "4 channels · 4 groups")
        #expect(h.library.catalog.channels.count == 4)
        #expect(h.library.catalog.groups[id]?.map(\.displayName) == ["News", "Sports", "عربي", "France"])
    }

    @Test func importSummaryCountsSkippedAndDuplicates() async throws {
        let h = LibraryHarness()
        let text = Fixtures.basic + "\n#EXTINF:-1,No URL\n#EXTINF:-1,Dup\n\(Fixtures.streamURLs[0])\n#EXTINF:-1,Bad\njavascript:void(0)\n"
        let id = try await h.addRemote(text)
        guard case .finished(let summary) = h.library.job(for: id)?.state else {
            Issue.record("import did not finish"); return
        }
        #expect(summary.channelCount == 4)
        #expect(summary.skippedCount == 2)
        #expect(summary.duplicateCount == 1)
        #expect(h.library.playlist(id)?.skippedCount == 2)
    }

    @Test func streamURLsAreEncryptedAndDecryptable() async throws {
        let h = LibraryHarness()
        _ = try await h.addRemote(Fixtures.basic)
        let channel = h.library.catalog.channels[0]
        #expect(!String(decoding: channel.encryptedStreamURL, as: UTF8.self).contains("pass456"))
        #expect(try h.library.streamURL(for: channel).absoluteString == Fixtures.streamURLs[0])
        #expect(h.store.count == 1, "one Keychain item per playlist, not per channel")
    }

    @Test func hlsURLBecomesSingleDirectStreamChannel() async throws {
        let h = LibraryHarness()
        let url = "https://cdn.example.com/live/master.m3u8"
        let id = try await h.addRemote(Fixtures.hlsMaster, url: url, name: "My Stream")
        let info = try #require(h.library.playlist(id))
        #expect(info.kind == .directStream)
        #expect(info.channelCount == 1)
        #expect(h.library.catalog.channels.map(\.name) == ["My Stream"])
        #expect(try h.library.streamURL(for: h.library.catalog.channels[0]).absoluteString == url)
    }

    @Test func mediaURLBecomesSingleDirectStreamChannel() async throws {
        let h = LibraryHarness()
        let url = URL(string: "https://cdn.example.com/live/channel.ts")!
        h.downloader.set(.media, for: url)
        let id = try h.library.addRemotePlaylist(name: "TS", url: url)
        await h.library.job(for: id)?.wait()
        #expect(h.library.playlist(id)?.kind == .directStream)
        #expect(h.library.catalog.channels.count == 1)
    }

    @Test(arguments: [
        (MockDownloader.Response.failure(.httpStatus(401)), "HTTP 401"),
        (.failure(.httpStatus(403)), "HTTP 403"),
        (.failure(.httpStatus(404)), "HTTP 404"),
        (.failure(.httpStatus(500)), "HTTP 500"),
        (.failure(.tlsFailure), "certificate"),
        (.failure(.offline), "offline"),
        (.text(""), "empty"),
        (.text("#EXTM3U\n"), "empty"),
        (.text("<html><body>Login</body></html>"), "doesn't look like an M3U"),
        (.text("#EXTM3U\n#EXTINF:-1,A\njavascript:x\n"), "No playable channels"),
    ])
    func failedImportsReportUsefulErrors(response: MockDownloader.Response, expected: String) async throws {
        let h = LibraryHarness()
        let url = URL(string: "https://provider.example.com/get.php?username=user123&password=pass456")!
        h.downloader.set(response, for: url)
        let id = try h.library.addRemotePlaylist(name: "Broken", url: url)
        await h.library.job(for: id)?.wait()

        let info = try #require(h.library.playlist(id))
        #expect(info.status == .failed)
        let message = try #require(info.lastErrorMessage)
        #expect(message.contains(expected), "\(message)")
        #expect(!message.contains("pass456") && !message.contains("user123"))
        #expect(h.library.catalog.channels.isEmpty)
    }

    @Test func editRenamesAndChangesSource() async throws {
        let h = LibraryHarness()
        let id = try await h.addRemote(Fixtures.basic)
        h.library.rename(id, to: "Renamed")
        #expect(h.library.playlist(id)?.name == "Renamed")

        let newURL = URL(string: "https://other.example.com/list.m3u")!
        h.downloader.set(.text("#EXTM3U\n#EXTINF:-1,Only\nhttp://x.example.com/1\n"), for: newURL)
        try h.library.updateSource(id, remoteURL: newURL)
        await h.library.job(for: id)?.wait()
        #expect(h.library.playlist(id)?.channelCount == 1)
        #expect(h.library.playlist(id)?.sourceHint == "https://other.example.com")
        #expect(h.library.remoteURL(for: id) == newURL)
    }

    @Test func editorValidatesURLs() {
        #expect(PlaylistEditorViewModel.validate("") != .valid(URL(string: "x:")!))
        if case .invalid(let m) = PlaylistEditorViewModel.validate("provider.com/list.m3u") { #expect(m.contains("http")) } else { Issue.record("should be invalid") }
        if case .invalid = PlaylistEditorViewModel.validate("ftp://x.com/a.m3u") {} else { Issue.record("ftp should be invalid") }
        if case .invalid = PlaylistEditorViewModel.validate("https://") {} else { Issue.record("no host should be invalid") }
        if case .invalid = PlaylistEditorViewModel.validate("https://a b.com") {} else { Issue.record("spaces should be invalid") }
        #expect(PlaylistEditorViewModel.validate(" https://x.example.com/get.php?u=1&p=2 ") == .valid(URL(string: "https://x.example.com/get.php?u=1&p=2")!))
    }

    @Test func deleteRemovesOnlyThatPlaylistsData() async throws {
        let h = LibraryHarness()
        let a = try await h.addRemote(Fixtures.basic, url: "https://a.example.com/a.m3u", name: "A")
        let b = try await h.addRemote("#EXTM3U\n#EXTINF:-1 group-title=\"G\",B1\nhttp://b.example.com/1\n", url: "https://b.example.com/b.m3u", name: "B")
        let aChannel = try #require(h.library.catalog.channels.first { $0.playlistID == a })
        let bChannel = try #require(h.library.catalog.channels.first { $0.playlistID == b })
        h.library.toggleFavorite(aChannel)
        h.library.toggleFavorite(bChannel)
        h.library.recordPlayback(aChannel)
        h.library.recordPlayback(bChannel)

        await h.library.delete(a)

        #expect(h.library.playlists.map(\.id) == [b])
        #expect(h.library.catalog.channels.allSatisfy { $0.playlistID == b })
        #expect(h.library.favorites == [bChannel.ref])
        #expect(h.library.recents == [bChannel.ref])
        #expect(try await h.library.database.channelCount(playlistID: a) == 0)
        #expect(try await h.library.database.channelCount(playlistID: b) == 1)
        #expect(try h.store.string(for: PlaylistSecretsStore.key(for: a)) == nil, "secrets removed")
        #expect(try h.store.string(for: PlaylistSecretsStore.key(for: b)) != nil)
        let groups = try h.container.mainContext.fetch(FetchDescriptor<ChannelGroup>())
        #expect(groups.allSatisfy { $0.playlistID == b })
    }

    @Test func refreshPreservesFavoritesAndHistoryAndSwapsGeneration() async throws {
        let h = LibraryHarness()
        let url = "https://provider.example.com/list.m3u"
        let id = try await h.addRemote(Fixtures.basic, url: url)
        let news = try #require(h.library.catalog.channels.first { $0.name == "News One HD" })
        h.library.toggleFavorite(news)
        h.library.recordPlayback(news)

        // Provider reorders channels and rotates the credentials in URLs.
        let refreshed = Fixtures.basic.replacingOccurrences(of: "pass456", with: "newpass")
            .replacingOccurrences(of: "Sport One", with: "Sport One Renamed")
        h.downloader.set(.text(refreshed), for: URL(string: url)!)
        h.library.refresh(id)
        await h.library.job(for: id)?.wait()

        #expect(h.library.playlist(id)?.currentGeneration == 2)
        let newNews = try #require(h.library.catalog.channels.first { $0.name == "News One HD" })
        #expect(newNews.id != news.id, "rows were recreated")
        #expect(h.library.isFavorite(newNews.ref), "favorite re-attached by stable key")
        #expect(h.library.recents.first == newNews.ref)
        #expect(try h.library.streamURL(for: newNews).absoluteString.contains("newpass"))
        #expect(try await h.library.database.channelCount(playlistID: id) == 4, "old generation deleted")
    }

    @Test func failedRefreshKeepsPreviousChannels() async throws {
        let h = LibraryHarness()
        let url = "https://provider.example.com/list.m3u"
        let id = try await h.addRemote(Fixtures.basic, url: url)
        h.downloader.set(.failure(.httpStatus(500)), for: URL(string: url)!)
        h.library.refresh(id)
        await h.library.job(for: id)?.wait()

        let info = try #require(h.library.playlist(id))
        #expect(info.status == .failed)
        #expect(info.currentGeneration == 1)
        #expect(h.library.catalog.channels.count == 4, "still browsable")
        #expect(try await h.library.database.channelCount(playlistID: id) == 4)
    }

    @Test func cancellingImportLeavesNoPartialData() async throws {
        let h = LibraryHarness()
        let url = URL(string: "https://slow.example.com/list.m3u")!
        h.downloader.set(.hang, for: url)
        let id = try h.library.addRemotePlaylist(name: "Slow", url: url)
        try await Task.sleep(for: .milliseconds(100))
        #expect(h.library.job(for: id)?.isRunning == true)
        #expect(h.library.playlist(id)?.status == .importing)

        h.library.cancelImport(id)
        await h.library.job(for: id)?.wait()
        #expect(h.library.job(for: id)?.state == .cancelled)
        #expect(h.library.playlist(id)?.status == .idle)
        #expect(try await h.library.database.channelCount(playlistID: id) == 0)
    }

    @Test func cancellingDuringSaveDiscardsPartialGeneration() async throws {
        let h = LibraryHarness()
        let url = "https://big.example.com/list.m3u"
        let id = try await h.addRemote(Fixtures.basic, url: url)
        h.downloader.set(.text(Fixtures.synthetic(count: 30_000)), for: URL(string: url)!)
        h.library.refresh(id)
        // Cancel once saving has started.
        for _ in 0..<500 {
            if case .running(.saving(let done, _)) = h.library.job(for: id)?.state, done > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        h.library.cancelImport(id)
        await h.library.job(for: id)?.wait()
        #expect(h.library.job(for: id)?.state == .cancelled)
        #expect(h.library.playlist(id)?.status == .ready)
        #expect(h.library.playlist(id)?.currentGeneration == 1)
        #expect(try await h.library.database.channelCount(playlistID: id) == 4, "only the previous generation remains")
    }

    @Test func disablingHidesChannelsWithoutDeleting() async throws {
        let h = LibraryHarness()
        let id = try await h.addRemote(Fixtures.basic)
        await h.library.setEnabled(id, false)
        #expect(h.library.catalog.channels.isEmpty)
        #expect(try await h.library.database.channelCount(playlistID: id) == 4)
        await h.library.setEnabled(id, true)
        #expect(h.library.catalog.channels.count == 4)
    }

    @Test func localFileImportWithRelativeURLs() async throws {
        let h = LibraryHarness()
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "list.m3u8")
        try "\u{FEFF}#EXTM3U\r\n#EXTINF:-1,Remote\r\nhttps://a.example.com/1.m3u8\r\n#EXTINF:-1,Relative\r\nclips/one.mp4\r\n".write(to: file, atomically: true, encoding: .utf8)

        let id = try h.library.addLocalPlaylist(name: "Local", fileURL: file)
        await h.library.job(for: id)?.wait()
        #expect(h.library.playlist(id)?.channelCount == 2)
        let relative = try #require(h.library.catalog.channels.first { $0.name == "Relative" })
        #expect(try h.library.streamURL(for: relative).path == dir.appending(path: "clips/one.mp4").path)
    }

    /// Refresh re-reads the file through its security-scoped bookmark
    /// (com.apple.security.files.bookmarks.app-scope).
    @Test func localFileRefreshUsesBookmark() async throws {
        let h = LibraryHarness()
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "local.m3u")
        try "#EXTM3U\n#EXTINF:-1,One\nhttps://a.example.com/1.m3u8\n".write(to: file, atomically: true, encoding: .utf8)

        let id = try h.library.addLocalPlaylist(name: "Local", fileURL: file)
        await h.library.job(for: id)?.wait()
        #expect(h.library.playlist(id)?.channelCount == 1)
        let stored = try h.container.mainContext.fetch(FetchDescriptor<Playlist>()).first
        #expect(stored?.localFileBookmark != nil, "bookmark saved for refresh")

        try "#EXTM3U\n#EXTINF:-1,One\nhttps://a.example.com/1.m3u8\n#EXTINF:-1,Two\nhttps://a.example.com/2.m3u8\n"
            .write(to: file, atomically: true, encoding: .utf8)
        h.library.refresh(id)
        await h.library.job(for: id)?.wait()
        #expect(h.library.playlist(id)?.status == .ready)
        #expect(h.library.playlist(id)?.channelCount == 2)
        #expect(h.library.catalog.channels.map(\.name) == ["One", "Two"])
    }

    @Test func localFileErrors() async throws {
        #expect(throws: PlaylistImportError.unsupportedFileType) {
            _ = try PlaylistImportService.readLocalFile(URL(fileURLWithPath: "/tmp/list.txt"))
        }
        #expect(throws: PlaylistImportError.fileNotFound) {
            _ = try PlaylistImportService.readLocalFile(URL(fileURLWithPath: "/nonexistent/\(UUID()).m3u"))
        }
    }

    @Test func persistsAcrossRestart() async throws {
        let dir = try TempDirectory.make()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appending(path: "library.store")
        let store = InMemorySecureStore() // stands in for the persistent Keychain

        var favoriteRef: ChannelRef?
        do {
            let h = LibraryHarness(container: try PersistenceController.makeContainerThrowing(url: storeURL), store: store)
            _ = try await h.addRemote(Fixtures.basic)
            let channel = h.library.catalog.channels[2]
            h.library.toggleFavorite(channel)
            h.library.recordPlayback(channel)
            favoriteRef = channel.ref
        }

        // "Relaunch": new container, new library, same files and Keychain.
        let h2 = LibraryHarness(container: try PersistenceController.makeContainerThrowing(url: storeURL), store: store)
        await h2.library.bootstrap()
        #expect(h2.library.playlists.count == 1)
        #expect(h2.library.catalog.channels.count == 4)
        #expect(h2.library.favorites == [favoriteRef!])
        #expect(h2.library.recents == [favoriteRef!])
        #expect(try h2.library.streamURL(for: h2.library.catalog.channels[0]).absoluteString == Fixtures.streamURLs[0])
    }

    @Test func bootstrapRecoversFromInterruptedImport() async throws {
        let h = LibraryHarness()
        let id = try await h.addRemote(Fixtures.basic)
        // Simulate a crash mid-refresh: status stuck + orphan rows of gen 2.
        let context = h.container.mainContext
        let playlist = try #require(try context.fetch(FetchDescriptor<Playlist>()).first)
        playlist.status = .importing
        context.insert(Channel(playlistID: id, generation: 2, stableKey: "k", name: "orphan", searchText: "orphan", number: nil, groupName: "", logoURLString: nil, tvgID: nil, tvgName: nil, sortIndex: 0, encryptedStreamURL: Data()))
        context.insert(Channel(playlistID: UUID(), generation: 1, stableKey: "k", name: "deleted playlist", searchText: "x", number: nil, groupName: "", logoURLString: nil, tvgID: nil, tvgName: nil, sortIndex: 0, encryptedStreamURL: Data()))
        try context.save()

        let h2 = LibraryHarness(container: h.container, store: h.store)
        await h2.library.bootstrap()
        #expect(h2.library.playlist(id)?.status == .ready)
        #expect(h2.library.playlist(id)?.lastErrorMessage?.contains("interrupted") == true)
        #expect(try context.fetchCount(FetchDescriptor<Channel>()) == 4)
    }

    @Test func historyIsOrderedAndTrimmed() async throws {
        let h = LibraryHarness()
        _ = try await h.addRemote(Fixtures.basic)
        let channels = h.library.catalog.channels
        h.library.recordPlayback(channels[0])
        h.library.recordPlayback(channels[1])
        h.library.recordPlayback(channels[0])
        #expect(h.library.recents.map(\.key) == [channels[0].key, channels[1].key])
    }
}
