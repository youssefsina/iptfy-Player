import Foundation
import Testing
@testable import Streamly

/// Xtream-style M3U links (`get.php?username=…&password=…`) entered in the
/// M3U form import through the Xtream API, which keeps working when the
/// provider refuses the M3U export (HTTP 884).
@MainActor
struct XtreamLinkImportTests {
    let harness = LibraryHarness()
    let panel = XtreamPanel()

    /// The same link shape providers hand out, for the synthetic panel.
    private var link: String {
        let c = panel.credentials
        return "https://panel.example.com:8443/base/get.php?username=\(XtreamServer.encode(c.username))&password=\(XtreamServer.encode(c.password))&type=m3u_plus&output=ts"
    }

    private func editor(_ url: String) -> PlaylistEditorViewModel {
        let vm = PlaylistEditorViewModel(library: harness.library, mode: .add)
        vm.urlText = url
        return vm
    }

    @Test func detectsXtreamLinks() {
        let vm = editor(link)
        #expect(vm.xtreamLink == panel.login)
        #expect(vm.importsViaXtream)
        #expect(editor("https://panel.example.com/playlist.m3u").xtreamLink == nil)
        #expect(editor("https://panel.example.com/get.php?type=m3u_plus").xtreamLink == nil, "no credentials")
        #expect(editor("https://panel.example.com/get.php?username=u").xtreamLink == nil)
    }

    @Test func refusedM3UExportStillImportsViaAPI() async throws {
        panel.serve(on: harness.downloader)
        harness.downloader.set(.failure(.httpStatus(884)), for: URL(string: link)!)
        let vm = editor(link)
        vm.name = "Provider"
        vm.submit()
        let id = try #require(vm.activePlaylistID)
        await harness.library.job(for: id)?.wait()

        let playlist = try #require(harness.library.playlist(id))
        #expect(playlist.kind == .xtream)
        #expect(playlist.status == .ready)
        #expect(playlist.channelCount == 6)
        #expect(playlist.sourceHint == "https://panel.example.com:8443/base")
        #expect(!harness.downloader.requestedURLs.contains(URL(string: link)!), "get.php isn't requested")
        #expect(harness.library.remoteURL(for: id) == nil, "the M3U URL isn't stored")
        #expect(harness.library.xtreamLogin(for: id) == panel.login)
    }

    @Test func turningTheAPIOffDownloadsTheM3U() async throws {
        harness.downloader.set(.failure(.httpStatus(884)), for: URL(string: link)!)
        let vm = editor(link)
        vm.useXtreamAPI = false
        vm.submit()
        let id = try #require(vm.activePlaylistID)
        await harness.library.job(for: id)?.wait()
        #expect(harness.library.playlist(id)?.kind == .m3uURL)
        #expect(harness.library.playlist(id)?.status == .failed, "884 is still a failure, never treated as success")
        #expect(vm.canSwitchToXtream)

        // The failure screen's "Use Xtream API" switches the same playlist.
        panel.serve(on: harness.downloader)
        vm.switchToXtream()
        await harness.library.job(for: id)?.wait()
        let playlist = try #require(harness.library.playlist(id))
        #expect(playlist.kind == .xtream)
        #expect(playlist.status == .ready)
        #expect(harness.library.playlists.count == 1, "converted, not duplicated")
        #expect(harness.store.count == 1)
        #expect(!vm.canSwitchToXtream)
    }

    @Test func editingAFailedM3UPlaylistSwitchesIt() async throws {
        harness.downloader.set(.failure(.httpStatus(884)), for: URL(string: link)!)
        let id = try harness.library.addRemotePlaylist(name: "Old", url: URL(string: link)!)
        await harness.library.job(for: id)?.wait()
        #expect(harness.library.playlist(id)?.status == .failed)

        panel.serve(on: harness.downloader)
        let vm = PlaylistEditorViewModel(library: harness.library, mode: .edit(id))
        #expect(vm.importsViaXtream, "on by default for a failing playlist")
        #expect(vm.submit() == false)
        await harness.library.job(for: id)?.wait()
        #expect(harness.library.playlist(id)?.kind == .xtream)
        #expect(harness.library.playlist(id)?.channelCount == 6)
    }

    @Test func editingAWorkingM3UPlaylistLeavesItAlone() async throws {
        let id = try await harness.addRemote(Fixtures.basic, url: link)
        let vm = PlaylistEditorViewModel(library: harness.library, mode: .edit(id))
        #expect(!vm.useXtreamAPI)
        vm.name = "Renamed"
        #expect(vm.submit(), "rename only: closes immediately")
        #expect(harness.library.playlist(id)?.kind == .m3uURL)
    }

    @Test func wrongCredentialsInLinkFailClearly() async throws {
        panel.serve(on: harness.downloader, account: XtreamPanel.account(auth: 0))
        let vm = editor(link)
        vm.submit()
        let id = try #require(vm.activePlaylistID)
        let job = try #require(harness.library.job(for: id))
        await job.wait()
        #expect(job.xtreamError == .authenticationFailed)
        guard case .failed(let message, let retryable) = job.state else { Issue.record("not failed"); return }
        #expect(!retryable)
        #expect(!message.contains("p@ss"))
    }
}
