import Foundation
@testable import Streamly

/// A synthetic Xtream-compatible panel served by `MockDownloader`.
/// Hosts are example.com / .invalid; credentials are made up.
struct XtreamPanel {
    var server = XtreamServer(baseURL: URL(string: "https://panel.example.com:8443/base")!)
    var credentials = XtreamCredentials(username: "demo user", password: "p@ss+w/rd&1")
    var login: XtreamLogin { XtreamLogin(server: server, credentials: credentials) }

    func url(_ action: String?, _ parameters: [(String, String)] = []) -> URL {
        server.apiURL(credentials, action: action, parameters: parameters)
    }

    static func account(auth: Int = 1, status: String = "Active", expires: Date? = Date(timeIntervalSinceNow: 86_400 * 30),
                        maxConnections: String = "2", formats: String = #"["m3u8","ts","rtmp"]"#) -> String {
        let exp = expires.map { "\"\(Int($0.timeIntervalSince1970))\"" } ?? "null"
        return """
        {"user_info":{"username":"demo user","password":"redacted","message":"Welcome","auth":\(auth),"status":"\(status)",
          "exp_date":\(exp),"is_trial":"0","active_cons":"1","created_at":"1600000000","max_connections":"\(maxConnections)",
          "allowed_output_formats":\(formats)},
         "server_info":{"url":"panel.example.com","port":"8080","https_port":"8443","server_protocol":"https",
          "rtmp_port":"8880","timezone":"Europe/London","timestamp_now":1700000000,"time_now":"2023-11-14 22:13:20"}}
        """
    }

    static func categories(_ names: [String], offset: Int = 1) -> String {
        "[" + names.enumerated().map { #"{"category_id":"\#($0.offset + offset)","category_name":"\#($0.element)","parent_id":0}"# }
            .joined(separator: ",") + "]"
    }

    /// Live streams; numbers are sometimes strings, like real panels send.
    static func live(_ count: Int, categories: Int = 3, startID: Int = 1) -> String {
        var parts: [String] = []
        parts.reserveCapacity(count)
        for i in 0..<count {
            let id = startID + i
            let num = i % 2 == 0 ? "\(i + 1)" : "\"\(i + 1)\""
            let sid = i % 3 == 0 ? "\"\(id)\"" : "\(id)"
            parts.append(#"{"num":\#(num),"name":"Channel \#(id)","stream_type":"live","stream_id":\#(sid),"stream_icon":"https://img.example.com/\#(id).png","epg_channel_id":"ch\#(id).example","added":"1600000000","category_id":"\#(i % categories + 1)","custom_sid":"","tv_archive":0,"direct_source":"","tv_archive_duration":0}"#)
        }
        return "[" + parts.joined(separator: ",") + "]"
    }

    static func movies(_ count: Int, categories: Int = 4) -> String {
        var parts: [String] = []
        parts.reserveCapacity(count)
        for i in 0..<count {
            parts.append(#"{"num":\#(i + 1),"name":"Movie \#(i + 1)","stream_type":"movie","stream_id":\#(10_000 + i),"stream_icon":"https://img.example.com/m\#(i).jpg","rating":"\#(i % 10).5","rating_5based":3.2,"added":"1650000000","category_id":"\#(i % categories + 1)","container_extension":"\#(i % 2 == 0 ? "mkv" : "mp4")","custom_sid":null,"direct_source":""}"#)
        }
        return "[" + parts.joined(separator: ",") + "]"
    }

    static func series(_ count: Int, categories: Int = 2) -> String {
        var parts: [String] = []
        parts.reserveCapacity(count)
        for i in 0..<count {
            parts.append(#"{"num":\#(i + 1),"name":"Series \#(i + 1)","series_id":\#(500 + i),"cover":"https://img.example.com/s\#(i).jpg","plot":"Plot \#(i)","cast":"","director":null,"genre":"Drama","releaseDate":"2019-04-0\#(i % 9 + 1)","last_modified":"1690000000","rating":"7","rating_5based":"3.5","backdrop_path":["https://img.example.com/b\#(i).jpg"],"youtube_trailer":"","episode_run_time":"45","category_id":"\#(i % categories + 1)"}"#)
        }
        return "[" + parts.joined(separator: ",") + "]"
    }

    /// Registers a complete panel on `downloader`.
    func serve(on downloader: MockDownloader, account: String = XtreamPanel.account(),
               liveCount: Int = 6, movieCount: Int = 5, seriesCount: Int = 3,
               liveJSON: String? = nil, moviesSupported: Bool = true, seriesSupported: Bool = true) {
        downloader.set(.text(account), for: url(nil))
        downloader.set(.text(Self.categories(["News", "Sports", "Kids"])), for: url("get_live_categories"))
        downloader.set(.text(liveJSON ?? Self.live(liveCount)), for: url("get_live_streams"))
        if moviesSupported {
            downloader.set(.text(Self.categories(["Action", "Comedy", "Drama", "Docs"])), for: url("get_vod_categories"))
            downloader.set(.text(Self.movies(movieCount)), for: url("get_vod_streams"))
        }
        if seriesSupported {
            downloader.set(.text(Self.categories(["Shows", "Anime"])), for: url("get_series_categories"))
            downloader.set(.text(Self.series(seriesCount)), for: url("get_series"))
        }
    }
}

/// An in-memory `XtreamAPI` with per-call results, for sync-service tests.
final class FakeXtreamAPI: XtreamAPI, @unchecked Sendable {
    var accountResult: Result<XtreamAccount, Error> = .success(XtreamAccount(isAuthenticated: true, expiresAt: .distantFuture, allowedOutputFormats: ["m3u8"]))
    var liveResult: Result<[XtreamLiveChannel], Error> = .success([])
    var moviesResult: Result<[XtreamMovie], Error> = .success([])
    var seriesResult: Result<[XtreamSeries], Error> = .success([])
    var categories: [XtreamCategory] = [XtreamCategory(id: "1", name: "News")]
    /// Order in which catalog calls started.
    private let lock = NSLock()
    private var _calls: [String] = []
    var calls: [String] { lock.withLock { _calls } }
    private func record(_ name: String) { lock.withLock { _calls.append(name) } }

    func account() async throws -> XtreamAccount { record("account"); return try accountResult.get() }
    func liveCategories() async throws -> LossyList<XtreamCategory> { record("liveCategories"); return LossyList(elements: categories) }
    func liveStreams() async throws -> LossyList<XtreamLiveChannel> { record("live"); return LossyList(elements: try liveResult.get()) }
    func movieCategories() async throws -> LossyList<XtreamCategory> { record("movieCategories"); return LossyList(elements: categories) }
    func movies() async throws -> LossyList<XtreamMovie> { record("movies"); return LossyList(elements: try moviesResult.get()) }
    func seriesCategories() async throws -> LossyList<XtreamCategory> { record("seriesCategories"); return LossyList(elements: categories) }
    func series() async throws -> LossyList<XtreamSeries> { record("series"); return LossyList(elements: try seriesResult.get()) }
    func movieInfo(streamID: Int) async throws -> XtreamMovieInfo { throw XtreamError.invalidResponse("movie details") }
    func seriesInfo(seriesID: Int) async throws -> XtreamSeriesInfo { throw XtreamError.invalidResponse("series details") }
    func shortEPG(streamID: Int, limit: Int) async throws -> [XtreamEPGEntry] { [] }
}

/// Counts requests and returns scripted failures, then a body.
final class ScriptedDownloader: PlaylistDownloading, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Result<String, PlaylistImportError>]
    private(set) var requestCount = 0

    init(_ script: [Result<String, PlaylistImportError>]) { self.script = script }

    func download(from url: URL, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws -> DownloadedPlaylist {
        let next: Result<String, PlaylistImportError> = lock.withLock {
            requestCount += 1
            return script.count > 1 ? script.removeFirst() : script[0]
        }
        let text = try next.get()
        return DownloadedPlaylist(data: Data(text.utf8), finalURL: url, mimeType: "application/json", textEncodingName: "utf-8", isMediaStream: false)
    }
}

extension ChannelCatalog {
    func channels(for playlistID: UUID) -> [ChannelSummary] { channels.filter { $0.playlistID == playlistID } }
    func groups(for playlistID: UUID) -> [GroupSummary] { groups[playlistID] ?? [] }
}
