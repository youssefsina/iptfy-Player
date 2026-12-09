import Foundation
import Testing
@testable import Streamly

// MARK: - Server URL normalization & validation

struct XtreamServerTests {
    private func parse(_ text: String) throws -> XtreamServer.Parsed {
        try XtreamServer.parse(text).get()
    }

    @Test(arguments: [
        ("http://line.example.com:8080", "http://line.example.com:8080"),
        ("http://line.example.com:8080/", "http://line.example.com:8080"),
        ("  https://Line.Example.com  ", "https://line.example.com"),
        ("HTTPS://panel.example.com:2096/xui/", "https://panel.example.com:2096/xui"),
        ("http://panel.example.com/sub/path///", "http://panel.example.com/sub/path"),
        ("http://panel.example.com:8080/player_api.php", "http://panel.example.com:8080"),
        ("http://panel.example.com:8080/base/get.php?username=a&password=b&type=m3u_plus", "http://panel.example.com:8080/base"),
        ("http://192.0.2.10:25461", "http://192.0.2.10:25461"),
        ("http://[2001:db8::1]:8080", "http://[2001:db8::1]:8080"),
    ])
    func normalizes(input: String, expected: String) throws {
        #expect(try parse(input).server.baseURL.absoluteString == expected)
    }

    @Test func assumesHTTPWithoutScheme() throws {
        let parsed = try parse("line.example.com:8080")
        #expect(parsed.server.baseURL.absoluteString == "http://line.example.com:8080")
        #expect(parsed.assumedHTTP)
        #expect(!parsed.server.isSecure)
    }

    @Test func extractsCredentialsFromPastedLink() throws {
        let parsed = try parse("http://panel.example.com:8080/get.php?username=demo%20user&password=p%2Bss&type=m3u_plus&output=ts")
        #expect(parsed.embeddedUsername == "demo user")
        #expect(parsed.embeddedPassword == "p+ss")
        #expect(parsed.server.baseURL.query() == nil)
    }

    @Test(arguments: [
        ("", XtreamServer.ParseError.empty),
        ("   ", .empty),
        ("ftp://panel.example.com", .unsupportedScheme),
        ("rtmp://panel.example.com", .unsupportedScheme),
        ("http://", .missingHost),
        ("http://panel example.com", .invalid),
        ("http://panel.example.com:70000", .invalid),
    ])
    func rejectsInvalid(input: String, error: XtreamServer.ParseError) {
        #expect(throws: error) { try XtreamServer.parse(input).get() }
    }

    @Test func httpVersusHTTPS() throws {
        #expect(try parse("https://panel.example.com").server.isSecure)
        #expect(try !parse("http://panel.example.com").server.isSecure)
    }

    @Test func buildsAPIAndStreamURLsWithEncodedCredentials() {
        let panel = XtreamPanel()
        let api = panel.server.apiURL(panel.credentials, action: "get_live_streams")
        #expect(api.absoluteString == "https://panel.example.com:8443/base/player_api.php?username=demo%20user&password=p%40ss%2Bw%2Frd%261&action=get_live_streams")
        let components = URLComponents(url: api, resolvingAgainstBaseURL: false)!
        #expect(components.queryItems?.first { $0.name == "password" }?.value == "p@ss+w/rd&1")

        #expect(panel.server.liveStreamURL(panel.credentials, streamID: 42, format: "ts").absoluteString
                == "https://panel.example.com:8443/base/live/demo%20user/p%40ss%2Bw%2Frd%261/42.ts")
        #expect(panel.server.movieStreamURL(panel.credentials, streamID: 7, containerExtension: "mkv").path().hasSuffix("/movie/demo%20user/p%40ss%2Bw%2Frd%261/7.mkv"))
        #expect(panel.server.episodeStreamURL(panel.credentials, episodeID: "991", containerExtension: "mp4").path().hasSuffix("/series/demo%20user/p%40ss%2Bw%2Frd%261/991.mp4"))
        // A hostile extension can't inject a path or query.
        #expect(panel.server.liveStreamURL(panel.credentials, streamID: 1, format: "ts?x=/../y").absoluteString.hasSuffix("/1.tsxy"))
    }

    @Test func displayNameHasNoCredentials() throws {
        let server = try parse("http://user:secret@panel.example.com:8080/base/get.php?username=u&password=secret").server
        #expect(server.displayName == "http://panel.example.com:8080/base")
        #expect(!server.baseURL.absoluteString.contains("secret"))
    }

    @Test func credentialsAreRedactedInDescriptions() {
        let panel = XtreamPanel()
        for text in [String(describing: panel.credentials), String(reflecting: panel.credentials), "\(panel.login)",
                     String(reflecting: panel.login), String(describing: Mirror(reflecting: panel.credentials).children.map(\.value))] {
            #expect(!text.contains("p@ss"), "\(text)")
            #expect(!text.contains("demo user"), "\(text)")
        }
    }
}

// MARK: - Lenient parsing

struct XtreamParsingTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    @Test func parsesAccount() throws {
        let account = try decode(XtreamAccount.self, XtreamPanel.account(expires: Date(timeIntervalSince1970: 1_900_000_000)))
        #expect(account.isAuthenticated)
        #expect(account.status == "Active")
        #expect(account.expiresAt == Date(timeIntervalSince1970: 1_900_000_000))
        #expect(account.createdAt == Date(timeIntervalSince1970: 1_600_000_000))
        #expect(account.isTrial == false)
        #expect(account.activeConnections == 1)
        #expect(account.maxConnections == 2)
        #expect(account.allowedOutputFormats == ["m3u8", "ts", "rtmp"])
        #expect(account.preferredLiveFormat == "ts")
        #expect(account.timezone == "Europe/London")
        #expect(account.serverHTTPSPort == 8443)
    }

    @Test func accountMissingFieldsStayNil() throws {
        let account = try decode(XtreamAccount.self, #"{"user_info":{"auth":"1"}}"#)
        #expect(account.isAuthenticated)
        #expect(account.status == nil)
        #expect(account.expiresAt == nil)
        #expect(account.maxConnections == nil)
        #expect(account.activeConnections == nil)
        #expect(account.allowedOutputFormats.isEmpty)
        #expect(account.isStatusActive, "missing status isn't treated as disabled")
        #expect(!account.isExpired(now: .now), "missing exp_date isn't treated as expired")
    }

    @Test func accountWithOddTypes() throws {
        let json = #"{"user_info":{"auth":true,"status":"Active","exp_date":"","max_connections":3,"active_cons":null,"is_trial":"1","allowed_output_formats":"m3u8"},"server_info":[]}"#
        let account = try decode(XtreamAccount.self, json)
        #expect(account.isAuthenticated)
        #expect(account.expiresAt == nil)
        #expect(account.maxConnections == 3)
        #expect(account.isTrial == true)
        #expect(account.allowedOutputFormats == ["m3u8"])
        #expect(account.preferredLiveFormat == "m3u8")
    }

    @Test func rejectedLoginHasNoUserInfoOrAuthZero() throws {
        #expect(throws: (any Error).self) { try decode(XtreamAccount.self, "[]") }
        #expect(throws: (any Error).self) { try decode(XtreamAccount.self, #"{"error":"x"}"#) }
        #expect(try !decode(XtreamAccount.self, #"{"user_info":{"auth":0}}"#).isAuthenticated)
    }

    @Test func parsesCategories() throws {
        let list = try decode(LossyList<XtreamCategory>.self, #"[{"category_id":"1","category_name":"News","parent_id":0},{"category_id":2,"category_name":null},{"category_name":"no id"}]"#)
        #expect(list.elements == [XtreamCategory(id: "1", name: "News", parentID: 0), XtreamCategory(id: "2", name: "Category 2")])
        #expect(list.skipped == 1)
    }

    @Test func parsesLiveChannelsWithInconsistentTypes() throws {
        let list = try decode(LossyList<XtreamLiveChannel>.self, XtreamPanel.live(6))
        #expect(list.elements.map(\.streamID) == [1, 2, 3, 4, 5, 6])
        #expect(list.elements.map(\.number) == [1, 2, 3, 4, 5, 6])
        #expect(list.elements[0].iconURL == "https://img.example.com/1.png")
        #expect(list.elements[0].epgChannelID == "ch1.example")
        #expect(list.elements[1].categoryID == "2")
        #expect(list.skipped == 0)
    }

    @Test func liveChannelEdgeCases() throws {
        let json = #"""
        [{"stream_id":"9","name":"  Spaced\u0007 Name  ","num":0,"stream_icon":"javascript:alert(1)","category_id":null,"category_ids":[7]},
         {"stream_id":null,"name":"no id"},
         {"stream_id":"abc","name":"bad id"},
         "garbage", 42, null,
         {"stream_id":10.0,"name":""}]
        """#
        let list = try decode(LossyList<XtreamLiveChannel>.self, json)
        #expect(list.elements.count == 2)
        #expect(list.skipped == 5)
        let first = list.elements[0]
        #expect(first.name == "Spaced Name")
        #expect(first.number == nil)
        #expect(first.iconURL == nil, "only http(s) logos are kept")
        #expect(first.categoryID == "7")
        #expect(list.elements[1].streamID == 10)
        #expect(list.elements[1].name == "Channel 10")
    }

    @Test(arguments: ["null", "false", "\"\"", "{}", "[]"])
    func emptyShapesAreEmptyLists(json: String) throws {
        let list = try decode(LossyList<XtreamLiveChannel>.self, json)
        #expect(list.elements.isEmpty)
    }

    @Test func keyedObjectIsAList() throws {
        let list = try decode(LossyList<XtreamCategory>.self, #"{"10":{"category_id":"10","category_name":"B"},"2":{"category_id":"2","category_name":"A"}}"#)
        #expect(list.elements.map(\.id) == ["2", "10"])
    }

    @Test func errorObjectIsNotAList() throws {
        let list = try decode(LossyList<XtreamLiveChannel>.self, #"{"user_info":{"auth":0}}"#)
        #expect(list.elements.isEmpty)
        #expect(!list.wasList)
    }

    @Test func parsesMovies() throws {
        let list = try decode(LossyList<XtreamMovie>.self, XtreamPanel.movies(3))
        #expect(list.elements.map(\.streamID) == [10_000, 10_001, 10_002])
        #expect(list.elements[0].containerExtension == "mkv")
        #expect(list.elements[0].rating == 0.5)
        #expect(list.elements[1].rating == 1.5)
        let fallback = try decode(XtreamMovie.self, #"{"stream_id":1,"name":"A","rating":"","rating_5based":"3.5"}"#)
        #expect(fallback.rating == 7, "missing rating falls back to rating_5based × 2")
        let unrated = try decode(XtreamMovie.self, #"{"stream_id":1,"name":"A","rating":0}"#)
        #expect(unrated.rating == nil, "0 means unrated, not invented")
        #expect(list.elements[0].posterURL == "https://img.example.com/m0.jpg")
    }

    @Test func parsesSeries() throws {
        let list = try decode(LossyList<XtreamSeries>.self, XtreamPanel.series(2))
        let first = try #require(list.elements.first)
        #expect(first.seriesID == 500)
        #expect(first.year == 2019)
        #expect(first.rating == 7)
        #expect(first.cast == nil, "empty strings are nil")
        #expect(first.director == nil)
        #expect(first.backdropURL == "https://img.example.com/b0.jpg")
        #expect(first.lastModified == Date(timeIntervalSince1970: 1_690_000_000))
    }

    @Test func parsesSeriesInfoWithKeyedEpisodes() throws {
        let json = #"""
        {"seasons":[{"season_number":1,"name":"Season 1","air_date":"2019-01-01"},{"season_number":"2","name":"Season 2"},{"season_number":3,"name":"Empty"}],
         "info":{"name":"Show","plot":"About","cover":"https://img.example.com/c.jpg"},
         "episodes":{"2":[{"id":"201","episode_num":"1","title":"S2E1","container_extension":"mkv","season":2,"info":{"duration_secs":"2700","duration":"00:45:00"}}],
                     "1":[{"id":"102","episode_num":2,"title":"S1E2","container_extension":"mp4"},{"id":"101","episode_num":1,"title":"S1E1"},{"title":"no id"}]}}
        """#
        let info = try decode(XtreamSeriesInfo.self, json)
        #expect(info.name == "Show")
        #expect(info.seasons.map(\.number) == [1, 2, 3])
        #expect(info.seasons[0].episodes.map(\.id) == ["101", "102"], "sorted by episode number; malformed skipped")
        #expect(info.seasons[0].name == "Season 1")
        #expect(info.seasons[1].episodes.first?.durationSeconds == 2700)
        #expect(info.seasons[1].episodes.first?.containerExtension == "mkv")
        #expect(info.seasons[2].episodes.isEmpty)
    }

    @Test func parsesSeriesInfoWithArrayEpisodes() throws {
        let json = #"{"info":{"name":"Show"},"episodes":[[{"id":1,"episode_num":1,"season":1,"title":"A"}],[{"id":2,"episode_num":1,"season":2,"title":"B"}]]}"#
        let info = try decode(XtreamSeriesInfo.self, json)
        #expect(info.seasons.map(\.number) == [1, 2])
        #expect(info.seasons[1].episodes.first?.id == "2")
    }

    @Test func seriesInfoWithoutDataThrows() {
        #expect(throws: (any Error).self) { try decode(XtreamSeriesInfo.self, "[]") }
    }

    @Test func parsesMovieInfo() throws {
        let json = #"{"info":{"name":"Film","plot":"P","releasedate":"2021-05-03","duration":"01:52:30","rating":"8.1","movie_image":"https://img.example.com/p.jpg","backdrop_path":[]},"movie_data":{"stream_id":"77","container_extension":"mkv"}}"#
        let info = try decode(XtreamMovieInfo.self, json)
        #expect(info.streamID == 77)
        #expect(info.year == 2021)
        #expect(info.durationSeconds == 6750)
        #expect(info.rating == 8.1)
        #expect(info.containerExtension == "mkv")
        #expect(info.backdropURL == nil)
    }

    @Test func parsesShortEPG() throws {
        let title = Data("Evening News".utf8).base64EncodedString()
        let json = #"{"epg_listings":[{"title":"\#(title)","description":"","start_timestamp":"1700000000","stop_timestamp":1700003600},{"title":null}]}"#
        let epg = try decode(XtreamShortEPG.self, json)
        #expect(epg.listings.count == 1)
        #expect(epg.listings[0].title == "Evening News")
        #expect(epg.listings[0].end == Date(timeIntervalSince1970: 1_700_003_600))
    }

    @Test func capabilitiesRoundTrip() {
        let caps = XtreamCapabilities(live: true, movies: false, series: true)
        #expect(caps.raw == "live,series")
        #expect(XtreamCapabilities(raw: caps.raw) == caps)
        #expect(XtreamCapabilities(raw: nil) == XtreamCapabilities())
    }
}

// MARK: - Client & authentication

struct XtreamClientTests {
    let panel = XtreamPanel()

    private func client(_ transport: PlaylistDownloading, retry: RetryPolicy = .none) -> XtreamAPIClient {
        XtreamAPIClient(login: panel.login, transport: transport, retry: retry)
    }

    private func auth(_ transport: PlaylistDownloading, now: Date = .now) -> XtreamAuthenticationService {
        XtreamAuthenticationService(transport: transport, retry: .none, now: { now })
    }

    @Test func authenticationSucceeds() async throws {
        let downloader = MockDownloader()
        panel.serve(on: downloader)
        let account = try await auth(downloader).authenticate(panel.login)
        #expect(account.status == "Active")
        #expect(downloader.requestedURLs.count == 1)
    }

    @Test func wrongCredentials() async throws {
        let downloader = MockDownloader()
        panel.serve(on: downloader, account: XtreamPanel.account(auth: 0))
        await #expect(throws: XtreamError.authenticationFailed) { try await auth(downloader).authenticate(panel.login) }
        // Some panels answer wrong credentials with an empty user_info list.
        downloader.set(.text(#"{"user_info":[]}"#), for: panel.url(nil))
        await #expect(throws: XtreamError.authenticationFailed) { try await auth(downloader).authenticate(panel.login) }
    }

    @Test func http401IsAuthenticationAndNotRetried() async throws {
        let transport = ScriptedDownloader([.failure(.httpStatus(401))])
        await #expect(throws: XtreamError.transport(.httpStatus(401))) {
            _ = try await client(transport, retry: RetryPolicy(maxAttempts: 4, sleep: { _ in })).account()
        }
        #expect(transport.requestCount == 1)
        #expect(XtreamError.transport(.httpStatus(401)).category == .authentication)
        #expect(!XtreamError.transport(.httpStatus(401)).isRetryable)
    }

    @Test func http403IsNotRetried() async throws {
        let transport = ScriptedDownloader([.failure(.httpStatus(403))])
        await #expect(throws: XtreamError.transport(.httpStatus(403))) {
            _ = try await client(transport, retry: RetryPolicy(maxAttempts: 4, sleep: { _ in })).liveStreams()
        }
        #expect(transport.requestCount == 1)
        #expect(XtreamError.transport(.httpStatus(403)).errorDescription?.contains("denied access") == true)
    }

    @Test func expiredAccount() async throws {
        let downloader = MockDownloader()
        let past = Date(timeIntervalSince1970: 1_600_000_000)
        panel.serve(on: downloader, account: XtreamPanel.account(status: "Active", expires: past))
        await #expect(throws: XtreamError.accountExpired(past)) { try await auth(downloader).authenticate(panel.login) }

        panel.serve(on: downloader, account: XtreamPanel.account(status: "Expired", expires: nil))
        await #expect(throws: XtreamError.accountExpired(nil)) { try await auth(downloader).authenticate(panel.login) }
        #expect(XtreamError.accountExpired(nil).category == .expired)
        #expect(!XtreamError.accountExpired(nil).isRetryable)
    }

    @Test(arguments: ["Banned", "Disabled"])
    func disabledAccount(status: String) async throws {
        let downloader = MockDownloader()
        panel.serve(on: downloader, account: XtreamPanel.account(status: status))
        await #expect(throws: XtreamError.accountDisabled(status)) { try await auth(downloader).authenticate(panel.login) }
    }

    @Test func missingCredentialsNeverHitTheNetwork() async throws {
        let downloader = MockDownloader()
        var login = panel.login
        login.credentials.password = ""
        await #expect(throws: XtreamError.missingCredentials) { try await auth(downloader).authenticate(login) }
        #expect(downloader.requestedURLs.isEmpty)
    }

    @Test(arguments: ["<html><body>Login</body></html>", "", "not json", #"{"foo":1}"#])
    func nonXtreamServer(body: String) async throws {
        let transport = ScriptedDownloader([.success(body)])
        await #expect(throws: XtreamError.notXtreamServer) { _ = try await client(transport).account() }
    }

    @Test func invalidCatalogJSON() async throws {
        let transport = ScriptedDownloader([.success("<html>oops</html>")])
        await #expect(throws: XtreamError.invalidResponse("the channel list")) { _ = try await client(transport).liveStreams() }
        let truncated = ScriptedDownloader([.success(#"[{"stream_id":1,"name":"A"},{"stream_"#)])
        await #expect(throws: XtreamError.invalidResponse("the channel list")) { _ = try await client(truncated).liveStreams() }
    }

    @Test func emptyCatalogBodyIsEmptyList() async throws {
        let list = try await client(ScriptedDownloader([.success("")])).liveStreams()
        #expect(list.elements.isEmpty)
    }

    @Test func retriesTransientErrorsWithBackoff() async throws {
        let transport = ScriptedDownloader([.failure(.httpStatus(503)), .failure(.timedOut), .success(XtreamPanel.live(2))])
        let delays = DelayRecorder()
        let policy = RetryPolicy(maxAttempts: 3, baseDelay: .milliseconds(100), maxDelay: .seconds(1), sleep: { await delays.add($0) })
        let list = try await client(transport, retry: policy).liveStreams()
        #expect(list.elements.count == 2)
        #expect(transport.requestCount == 3)
        #expect(await delays.values == [.milliseconds(100), .milliseconds(200)])
    }

    @Test func retriesAreBounded() async throws {
        let transport = ScriptedDownloader([.failure(.httpStatus(500))])
        await #expect(throws: XtreamError.transport(.httpStatus(500))) {
            _ = try await client(transport, retry: RetryPolicy(maxAttempts: 3, sleep: { _ in })).movies()
        }
        #expect(transport.requestCount == 3)
    }

    @Test func rateLimitedIsRetriedThenReported() async throws {
        let transport = ScriptedDownloader([.failure(.httpStatus(429))])
        await #expect(throws: XtreamError.rateLimited) {
            _ = try await client(transport, retry: RetryPolicy(maxAttempts: 2, sleep: { _ in })).series()
        }
        #expect(transport.requestCount == 2)
        #expect(XtreamError.rateLimited.category == .unavailable)
        let recovering = ScriptedDownloader([.failure(.httpStatus(429)), .success("[]")])
        _ = try await client(recovering, retry: RetryPolicy(maxAttempts: 2, sleep: { _ in })).series()
        #expect(recovering.requestCount == 2)
    }

    @Test func backoffIsCapped() {
        let policy = RetryPolicy(maxAttempts: 10, baseDelay: .seconds(1), maxDelay: .seconds(5))
        #expect((1...8).map(policy.delay(afterAttempt:)) == [.seconds(1), .seconds(2), .seconds(4), .seconds(5), .seconds(5), .seconds(5), .seconds(5), .seconds(5)])
    }

    @Test func cancellationStopsRequestsAndRetries() async throws {
        let downloader = MockDownloader()
        downloader.set(.hang, for: panel.url("get_live_streams"))
        let api = client(downloader, retry: RetryPolicy(maxAttempts: 5, sleep: { _ in }))
        let task = Task { try await api.liveStreams() }
        try await Task.sleep(for: .milliseconds(60))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(downloader.requestedURLs.count == 1)
    }

    @Test(arguments: [
        (PlaylistImportError.timedOut, XtreamError.Category.timeout),
        (.cannotConnect, .unavailable),
        (.dnsFailure, .unavailable),
        (.offline, .unavailable),
        (.httpStatus(502), .unavailable),
        (.httpStatus(884), .other),
        (.tlsFailure, .other),
    ])
    func networkErrorCategories(error: PlaylistImportError, category: XtreamError.Category) {
        #expect(XtreamError.transport(error).category == category)
    }

    @Test func networkErrorsMapAndAreRedacted() async throws {
        let transport = ScriptedDownloader([.failure(.timedOut)])
        do {
            _ = try await client(transport).account()
            Issue.record("expected an error")
        } catch let error as XtreamError {
            #expect(error == .transport(.timedOut))
            let message = error.localizedDescription
            #expect(!message.contains("panel.example.com"))
            #expect(!message.contains("p@ss"))
            #expect(!message.contains("demo"))
        }
    }

    @Test func detailsAreFetchedOnDemand() async throws {
        let downloader = MockDownloader()
        downloader.set(.text(#"{"info":{"name":"Film","duration_secs":5400},"movie_data":{"stream_id":5,"container_extension":"mp4"}}"#),
                       for: panel.url("get_vod_info", [("vod_id", "5")]))
        downloader.set(.text(#"{"info":{"name":"Show"},"episodes":{"1":[{"id":"9","episode_num":1,"title":"Pilot"}]}}"#),
                       for: panel.url("get_series_info", [("series_id", "500")]))
        let api = client(downloader)
        #expect(try await api.movieInfo(streamID: 5).durationSeconds == 5400)
        #expect(try await api.seriesInfo(seriesID: 500).seasons.first?.episodes.first?.title == "Pilot")
        #expect(downloader.requestedURLs.count == 2)
    }

    @Test func mediaResponseIsNotAnAPI() async throws {
        let downloader = MockDownloader()
        downloader.set(.media, for: panel.url(nil))
        await #expect(throws: XtreamError.notXtreamServer) { _ = try await client(downloader).account() }
    }
}

actor DelayRecorder {
    private(set) var values: [Duration] = []
    func add(_ value: Duration) { values.append(value) }
}
