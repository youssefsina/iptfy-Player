import Foundation
import SwiftData
import Testing
@testable import Streamly

/// Regression tests for the "HTTP 884" import failure: provider-specific
/// status codes, response validation, redirects, diagnostics, credential
/// redaction, cleanup of failed imports and the connection test.
/// All servers are `StubURLProtocol` stubs on `.invalid` hosts.
struct ImportFailureTests {
    static let username = "user123"
    static let password = "pa55word"

    let downloader = URLSessionPlaylistDownloader(configuration: StubURLProtocol.configuration())

    /// A provider-style URL: no file extension, credentials in the query.
    static func providerURL(host: String = uniqueHost(), path: String = "/get.php", output: String = "ts") -> URL {
        URL(string: "http://\(host):8080\(path)?username=\(username)&password=\(password)&type=m3u_plus&output=\(output)")!
    }

    static func uniqueHost() -> String { "\(UUID().uuidString.lowercased()).example.invalid" }

    static func assertNoSecrets(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(!text.contains(username), sourceLocation: sourceLocation)
        #expect(!text.contains(password), sourceLocation: sourceLocation)
        #expect(!text.contains("get.php?"), sourceLocation: sourceLocation)
        #expect(!text.contains("/live/"), sourceLocation: sourceLocation)
    }

    /// Runs a download with a diagnostics recorder installed, like the library does.
    func download(_ url: URL) async -> (Result<DownloadedPlaylist, Error>, ImportDiagnostics?) {
        let recorder = ImportDiagnosticsRecorder()
        let result: Result<DownloadedPlaylist, Error> = await ImportDiagnosticsRecorder.$current.withValue(recorder) {
            do { return .success(try await downloader.download(from: url) { _ in }) } catch { return .failure(error) }
        }
        return (result, recorder.diagnostics)
    }

    // MARK: Status codes

    @Test func http884IsAFailureWithAnActionableMessage() async throws {
        let url = Self.providerURL()
        let body = "<html><body><h1>Access denied</h1><p>Line \(Self.username) is not allowed to download playlists. See \(url.absoluteString)</p></body></html>"
        StubURLProtocol.register(.responseWithHeaders(status: 884, headers: [
            "Content-Type": "text/html; charset=utf-8", "Server": "nginx", "Set-Cookie": "session=secret-cookie",
        ], body: Data(body.utf8)), host: url.host()!)

        let (result, diagnostics) = await download(url)
        #expect(throws: PlaylistImportError.httpStatus(884)) { try result.get() }

        let message = PlaylistImportError.httpStatus(884).localizedDescription
        #expect(message.contains("884"))
        #expect(message.contains("isn't a standard HTTP status"))
        #expect(message.contains("provider"))
        #expect(!PlaylistImportError.httpStatus(884).isRetryable, "retrying won't change a refusal")

        let d = try #require(diagnostics)
        #expect(d.httpStatus == 884)
        #expect(d.isNonstandardStatus)
        #expect(d.origin == "http://\(url.host()!):8080")
        #expect(d.endpoint == "get.php")
        #expect(d.queryParameterNames == ["username", "password", "type", "output"])
        #expect(d.bodyKind == .html)
        let excerpt = try #require(d.bodyExcerpt)
        #expect(excerpt.contains("Access denied"))
        #expect(!excerpt.contains("<"), "tags are stripped")
        #expect(d.responseHeaders.contains(.init(name: "Server", value: "nginx")))
        #expect(!d.report.contains("secret-cookie"), "cookies are never recorded")
        #expect(d.report.contains("non-standard"))
        Self.assertNoSecrets(d.report)
    }

    @Test(arguments: [600, 777, 884, 999, 1000])
    func nonstandardStatusesFail(status: Int) async {
        let url = Self.providerURL()
        StubURLProtocol.register(.response(status: status, mime: "text/plain", body: Data()), host: url.host()!)
        let (result, diagnostics) = await download(url)
        #expect(throws: PlaylistImportError.httpStatus(status)) { try result.get() }
        #expect(PlaylistImportError.isNonstandardStatus(status))
        #expect(PlaylistImportError.httpStatus(status).localizedDescription.contains("HTTP \(status)"))
        #expect(diagnostics?.isNonstandardStatus == true)
    }

    @Test(arguments: [400, 405, 406, 410, 451, 512])
    func otherUnsuccessfulStatusesHaveSpecificMessages(status: Int) {
        let message = PlaylistImportError.httpStatus(status).localizedDescription
        #expect(message.contains("HTTP \(status)"))
        #expect(!message.contains("unexpected status"))
        #expect(!PlaylistImportError.isNonstandardStatus(status))
    }

    // MARK: Requests

    @Test func providerURLWithoutExtensionIsRequestedVerbatim() async throws {
        let host = Self.uniqueHost()
        // `+` and an encoded `&` in the password must reach the server unchanged.
        let url = URL(string: "http://\(host):8080/get.php?username=\(Self.username)&password=a%2Bb%26c&type=m3u_plus&output=ts")!
        StubURLProtocol.register(.response(status: 200, mime: "application/octet-stream", body: Data(Fixtures.basic.utf8)), host: host)
        let (result, _) = await download(url)
        _ = try result.get()

        let request = try #require(StubURLProtocol.lastRequest(host: host))
        #expect(request.url?.absoluteString == url.absoluteString)
        #expect(request.httpMethod == "GET")
        let agent = try #require(request.value(forHTTPHeaderField: "User-Agent"))
        #expect(agent.hasPrefix("Streamly/"))
        #expect(!agent.contains("VLC"), "identifies honestly as Streamly")
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func followsRedirectsAndRecordsTheirOrigins() async throws {
        let first = Self.providerURL()
        let targetHost = Self.uniqueHost()
        let target = URL(string: "https://\(targetHost)/playlists/\(Self.username)/list?token=\(Self.password)")!
        StubURLProtocol.register(.redirect(to: target, status: 302), host: first.host()!)
        StubURLProtocol.register(.response(status: 200, mime: "audio/x-mpegurl", body: Data(Fixtures.basic.utf8)), host: targetHost)

        let (result, diagnostics) = await download(first)
        let downloaded = try result.get()
        #expect(downloaded.finalURL.host() == targetHost)
        #expect(String(decoding: downloaded.data, as: UTF8.self) == Fixtures.basic)
        let d = try #require(diagnostics)
        #expect(d.redirects == ["https://\(targetHost)"])
        Self.assertNoSecrets(d.report)
    }

    @Test func detectsARawTransportStreamWithoutAnExtension() async throws {
        let url = Self.providerURL(path: "/live/\(Self.username)/\(Self.password)/42")
        var packet = Data(repeating: 0xFF, count: 188)
        packet[0] = 0x47
        let body = Data((0..<40).flatMap { _ in packet })
        StubURLProtocol.register(.response(status: 200, mime: "application/octet-stream", body: body), host: url.host()!)
        let (result, diagnostics) = await download(url)
        let downloaded = try result.get()
        #expect(downloaded.isMediaStream)
        #expect(diagnostics?.bodyKind == .mpegTS)
        #expect(diagnostics?.endpoint == "(path hidden)", "Xtream stream paths embed credentials")
    }

    @Test func largePlaylistDownloads() async throws {
        let url = Self.providerURL()
        let body = Data(Fixtures.synthetic(count: 60_000).utf8)
        StubURLProtocol.register(.responseWithHeaders(status: 200, headers: ["Content-Type": "audio/x-mpegurl"], body: body), host: url.host()!)
        let (result, diagnostics) = await download(url)
        #expect(try result.get().data == body)
        #expect(diagnostics?.bodyKind == .m3u)
        #expect(diagnostics?.bodyExcerpt == nil, "playlist content is never copied into diagnostics")
    }

    // MARK: Response validation through the real import pipeline

    @MainActor
    private func makeLibrary() -> (PlaylistLibrary, ModelContainer, InMemorySecureStore) {
        let container = PersistenceController.makeContainer(inMemory: true)
        let store = InMemorySecureStore()
        let library = PlaylistLibrary(
            container: container,
            secrets: PlaylistSecretsStore(store: store),
            importer: PlaylistImportService(downloader: downloader, database: PlaylistDatabase(container: container))
        )
        return (library, container, store)
    }

    @Test(arguments: ["text/html", "application/octet-stream", "text/plain; charset=iso-8859-1", "application/json", ""])
    @MainActor
    func m3uPlusIsImportedWhateverTheContentType(mime: String) async throws {
        let url = Self.providerURL()
        StubURLProtocol.register(.responseWithHeaders(status: 200, headers: mime.isEmpty ? [:] : ["Content-Type": mime],
                                                      body: Data(Fixtures.m3uPlus.utf8)), host: url.host()!)
        let (library, _, _) = makeLibrary()
        let id = try library.addRemotePlaylist(name: "Provider", url: url)
        await library.job(for: id)?.wait()

        let info = try #require(library.playlist(id))
        #expect(info.status == .ready)
        #expect(info.channelCount == 5)
        #expect(info.groupCount == 3)
        let names = Set(library.catalog.channels.map(\.name))
        #expect(names.contains("الجزيرة مباشر"))
        #expect(names.contains("France 2 Télé"))
        #expect(names.contains("Sky Sports ⚽ Main Event"))
    }

    @Test(arguments: [
        ("<html><head><title>Login</title></head><body>Please log in</body></html>", "text/html"),
        ("{\"user_info\":{\"auth\":0}}", "application/json"),
        ("Your subscription has expired", "text/plain"),
    ])
    @MainActor
    func nonPlaylistResponsesFailWithDiagnostics(body: String, mime: String) async throws {
        let url = Self.providerURL()
        StubURLProtocol.register(.response(status: 200, mime: mime, body: Data(body.utf8)), host: url.host()!)
        let (library, _, _) = makeLibrary()
        let id = try library.addRemotePlaylist(name: "Provider", url: url)
        let job = try #require(library.job(for: id))
        await job.wait()

        guard case .failed(let message, _) = job.state else {
            Issue.record("expected a failure, got \(job.state)")
            return
        }
        #expect(message == PlaylistImportError.notAPlaylist.localizedDescription)
        let d = try #require(job.diagnostics)
        #expect(d.httpStatus == 200)
        #expect(d.bodyExcerpt != nil, "shows what the server said instead")
        #expect(try await library.database.channelCount(playlistID: id) == 0)
    }

    // MARK: Cleanup

    @Test @MainActor
    func failed884ImportLeavesNoDataAndIsRemovedOnClose() async throws {
        let url = Self.providerURL()
        StubURLProtocol.register(.response(status: 884, mime: "text/html", body: Data("refused".utf8)), host: url.host()!)
        let (library, _, store) = makeLibrary()
        let editor = PlaylistEditorViewModel(library: library, mode: .add, connectionTester: URLSessionConnectionTester())
        editor.urlText = url.absoluteString
        editor.submit()
        let id = try #require(library.playlists.first?.id)
        await library.job(for: id)?.wait()

        let info = try #require(library.playlist(id))
        #expect(info.status == .failed)
        #expect(info.currentGeneration == 0)
        #expect(info.lastErrorMessage?.contains("884") == true)
        Self.assertNoSecrets(info.lastErrorMessage ?? "")
        #expect(try await library.database.channelCount(playlistID: id) == 0)
        #expect(library.job(for: id)?.diagnostics?.httpStatus == 884)
        #expect(editor.canTestConnection)

        await editor.dismiss()
        #expect(library.playlists.isEmpty)
        #expect(store.count == 0, "Keychain item removed too")
    }

    @Test @MainActor
    func failed884RefreshKeepsTheWorkingPlaylist() async throws {
        let url = Self.providerURL()
        StubURLProtocol.register(.response(status: 200, mime: "audio/x-mpegurl", body: Data(Fixtures.m3uPlus.utf8)), host: url.host()!)
        let (library, _, _) = makeLibrary()
        let id = try library.addRemotePlaylist(name: "Provider", url: url)
        await library.job(for: id)?.wait()
        #expect(library.playlist(id)?.channelCount == 5)

        StubURLProtocol.register(.response(status: 884, mime: "text/html", body: Data()), host: url.host()!)
        library.refresh(id)
        await library.job(for: id)?.wait()

        let info = try #require(library.playlist(id))
        #expect(info.status == .failed)
        #expect(info.currentGeneration == 1)
        #expect(library.catalog.channels.count == 5, "still browsable")
        #expect(try await library.database.channelCount(playlistID: id) == 5)
    }

    @Test @MainActor
    func launchRemovesPlaylistsWhoseFirstImportNeverSucceeded() async throws {
        let h = LibraryHarness()
        let good = try await h.addRemote(Fixtures.basic, url: "https://good.example.invalid/list.m3u")
        let failedURL = URL(string: "https://bad.example.invalid/get.php?username=a&password=b")!
        h.downloader.set(.failure(.httpStatus(884)), for: failedURL)
        let failed = try h.library.addRemotePlaylist(name: "Refused", url: failedURL)
        await h.library.job(for: failed)?.wait()
        // A migrated Phase 0 playlist: never imported, but idle, so it's kept.
        let legacy = Playlist(name: "Legacy", kind: .m3uURL, sourceHint: "https://legacy.example.invalid")
        h.container.mainContext.insert(legacy)
        try h.container.mainContext.save()
        #expect(h.store.count == 2)

        let relaunched = LibraryHarness(container: h.container, store: h.store)
        await relaunched.library.bootstrap()
        let ids = Set(relaunched.library.playlists.map(\.id))
        #expect(ids == [good, legacy.id])
        #expect(h.store.count == 1, "the refused playlist's Keychain item is gone")
    }

    // MARK: Redaction

    @Test func sanitizerRemovesCredentialsInEveryForm() {
        let url = Self.providerURL()
        let sanitizer = Sanitizer(url: url)
        let text = """
        user \(Self.username) pass \(Self.password) url \(url.absoluteString) \
        stream http://cdn.example.invalid/live/\(Self.username)/\(Self.password)/1.ts \
        encoded \(Self.password.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
        """
        let scrubbed = sanitizer.scrub(text)
        Self.assertNoSecrets(scrubbed)
        #expect(scrubbed.contains("http://\(url.host()!):8080"))
        #expect(scrubbed.contains("•••"))
    }

    @Test func locationHeaderIsReducedToItsOrigin() throws {
        let url = Self.providerURL()
        let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: [
            "Location": "http://edge.example.invalid:25461/get.php?username=\(Self.username)&password=\(Self.password)",
            "Set-Cookie": "a=b", "X-Account": Self.username,
        ]))
        var d = ImportDiagnostics(requestURL: url, userAgent: "test")
        d.record(response: response, sanitizer: Sanitizer(url: url))
        #expect(d.responseHeaders.map(\.name) == ["Location"])
        #expect(d.responseHeaders.first?.value == "http://edge.example.invalid:25461 (path hidden)")
        Self.assertNoSecrets(d.report)
    }

    @Test func bodyClassification() {
        func kind(_ s: String) -> ImportDiagnostics.BodyKind { ImportDiagnostics.classify(Data(s.utf8)) }
        #expect(kind("\u{FEFF}#EXTM3U\n#EXTINF:-1,A\nhttp://a") == .m3u)
        #expect(kind("#EXTM3U\n#EXT-X-TARGETDURATION:6\n") == .hlsManifest)
        #expect(kind("<!DOCTYPE html><html>") == .html)
        #expect(kind("  {\"a\":1}") == .json)
        #expect(kind("<?xml version=\"1.0\"?><tv/>") == .xml)
        #expect(kind("Access denied") == .text)
        #expect(kind("") == .empty)
        #expect(ImportDiagnostics.classify(Data([0, 1, 2, 0])) == .binary)
    }

    // MARK: Connection test

    private let tester = URLSessionConnectionTester(configuration: StubURLProtocol.configuration(), timeout: 5,
                                                    now: { Date(timeIntervalSince1970: 1_780_000_000) })

    static func account(auth: Int = 1, status: String = "Active", exp: String? = "1900000000", active: String = "0",
                        max: String = "1", formats: [String] = ["m3u8", "ts"]) -> Data {
        let user: [String: Any] = [
            "username": username, "password": password, "auth": auth, "status": status,
            "exp_date": exp as Any, "is_trial": "0", "active_cons": active, "max_connections": max,
            "allowed_output_formats": formats,
        ]
        return try! JSONSerialization.data(withJSONObject: ["user_info": user, "server_info": ["url": "x", "port": "8080"]])
    }

    private func stubProvider(playlist: StubURLProtocol.Stub, account: Data?) -> URL {
        let url = Self.providerURL()
        StubURLProtocol.register(playlist, host: url.host()!, path: "/get.php")
        if let account {
            StubURLProtocol.register(.response(status: 200, mime: "application/json", body: account), host: url.host()!, path: "/player_api.php")
        } else {
            StubURLProtocol.register(.response(status: 404, mime: "text/html", body: Data()), host: url.host()!, path: "/player_api.php")
        }
        return url
    }

    @Test func connectionTestExplainsA884WithAnActiveAccount() async throws {
        let url = stubProvider(playlist: .response(status: 884, mime: "text/html", body: Data("Forbidden".utf8)), account: Self.account())
        let report = await tester.testConnection(to: url)
        #expect(report.conclusionLevel == .failure)
        #expect(report.conclusion.contains("884"))
        #expect(report.conclusion.contains("account is active"))
        #expect(report.conclusion.contains("provider's side"))
        #expect(report.items.contains { $0.title == "Account" && $0.level == .ok })
        #expect(report.items.contains { $0.title == "Expiry" && $0.level == .ok })
        #expect(report.diagnostics?.httpStatus == 884)
        Self.assertNoSecrets(report.text)
    }

    @Test func connectionTestReportsRejectedCredentials() async {
        let url = stubProvider(playlist: .response(status: 884, mime: "text/plain", body: Data()), account: Self.account(auth: 0))
        let report = await tester.testConnection(to: url)
        #expect(report.conclusion.contains("doesn't accept these credentials"))
        Self.assertNoSecrets(report.text)
    }

    @Test func connectionTestReportsExpiryAndStatus() async {
        let expired = stubProvider(playlist: .response(status: 884, mime: "text/plain", body: Data()), account: Self.account(exp: "1700000000"))
        let report = await tester.testConnection(to: expired)
        #expect(report.conclusion.contains("expired"))
        #expect(report.items.contains { $0.title == "Expiry" && $0.level == .failure })

        let banned = stubProvider(playlist: .response(status: 403, mime: "text/plain", body: Data()), account: Self.account(status: "Banned"))
        #expect(await tester.testConnection(to: banned).conclusion.contains("Banned"))
    }

    @Test func connectionTestFlagsADisallowedOutputFormat() async {
        let url = stubProvider(playlist: .response(status: 884, mime: "text/plain", body: Data()), account: Self.account(formats: ["m3u8"]))
        let report = await tester.testConnection(to: url)
        #expect(report.items.contains { $0.title == "Output format" && $0.level == .warning })
        #expect(report.conclusion.contains("output=m3u8"))
    }

    @Test func connectionTestFlagsFullConnections() async {
        let url = stubProvider(playlist: .response(status: 884, mime: "text/plain", body: Data()), account: Self.account(active: "2", max: "2"))
        let report = await tester.testConnection(to: url)
        #expect(report.conclusionLevel == .warning)
        #expect(report.conclusion.contains("2 of 2"))
    }

    @Test func connectionTestPassesForAWorkingPlaylist() async {
        let url = stubProvider(playlist: .response(status: 200, mime: "audio/x-mpegurl", body: Data(Fixtures.m3uPlus.utf8)), account: Self.account())
        let report = await tester.testConnection(to: url)
        #expect(report.conclusionLevel == .ok)
        #expect(report.items.first?.level == .ok)
    }

    @Test func connectionTestWithoutAnXtreamAPI() async {
        let url = stubProvider(playlist: .response(status: 884, mime: "text/plain", body: Data()), account: nil)
        let report = await tester.testConnection(to: url)
        #expect(report.conclusion.contains("Contact your provider"))
        #expect(report.items.contains { $0.title == "Account (Xtream API)" && $0.level == .warning })
    }

    @Test func connectionTestReportsNetworkErrors() async {
        let url = Self.providerURL(host: "unregistered-\(UUID().uuidString.lowercased()).example.invalid")
        let report = await tester.testConnection(to: url)
        #expect(report.conclusionLevel == .failure)
        #expect(report.diagnostics?.networkError?.contains("cannot find host") == true)
    }

    @Test func accountAPIURLKeepsOnlyCredentialsAndSubdirectory() throws {
        let url = URL(string: "https://p.example.invalid:8443/panel/get.php?username=u1&password=p%2B2&type=m3u_plus&output=ts")!
        let api = try #require(URLSessionConnectionTester.accountAPIURL(for: url))
        #expect(api.absoluteString == "https://p.example.invalid:8443/panel/player_api.php?username=u1&password=p%2B2")
        #expect(URLSessionConnectionTester.accountAPIURL(for: URL(string: "https://p.example.invalid/list.m3u")!) == nil)
    }

    @Test func accountJSONIsDecodedLeniently() throws {
        let json = #"{"user_info":{"auth":"1","status":"Active","exp_date":null,"active_cons":1,"max_connections":"3","allowed_output_formats":["m3u8"]}}"#
        let status = try #require(XtreamAccountStatus(json: Data(json.utf8)))
        #expect(status.authenticated)
        #expect(status.isActive)
        #expect(status.expiresAt == nil)
        #expect(status.activeConnections == 1)
        #expect(status.maxConnections == 3)
        #expect(XtreamAccountStatus(json: Data("not json".utf8)) == nil)
    }
}

extension Fixtures {
    /// An M3U Plus playlist as Xtream panels export it (get.php?type=m3u_plus):
    /// extension-less stream URLs, catch-up attributes, Unicode names.
    static let m3uPlus = """
    #EXTM3U url-tvg="http://epg.example.invalid/xmltv.php?username=u&password=p" x-tvg-url="http://epg.example.invalid/xmltv.php"
    #EXTINF:-1 tvg-id="aljazeera.qa" tvg-name="الجزيرة مباشر" tvg-logo="http://logos.example.invalid/aj.png" group-title="AR | NEWS" catchup="default" catchup-days="3",الجزيرة مباشر
    http://line.example.invalid:8080/u/p/1001
    #EXTINF:-1 tvg-id="france2.fr" tvg-name="France 2 Télé" tvg-logo="" group-title="FR | GÉNÉRALISTES" timeshift="2",France 2 Télé
    http://line.example.invalid:8080/u/p/1002.ts
    #EXTINF:-1 tvg-id="" tvg-name="Sky Sports ⚽ Main Event" tvg-logo="http://logos.example.invalid/sky.png" group-title="UK | SPORTS",Sky Sports ⚽ Main Event
    http://line.example.invalid:8080/live/u/p/1003.m3u8
    #EXTINF:-1 tvg-id="tf1.fr" tvg-name="TF1" group-title="FR | GÉNÉRALISTES",TF1
    https://line.example.invalid:8443/u/p/1004
    #EXTINF:-1 tvg-id="bbc1.uk" tvg-name="BBC One" group-title="UK | SPORTS",BBC One
    http://line.example.invalid:8080/u/p/1005
    """
}
