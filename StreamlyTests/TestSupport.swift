import Foundation
import os
import SwiftData
@testable import Streamly

/// Deterministic M3U fixtures (no real providers, no real credentials).
enum Fixtures {
    static let basic = """
    #EXTM3U x-tvg-url="https://epg.example.com/guide.xml.gz,https://epg2.example.com/guide.xml" url-tvg="https://epg.example.com/guide.xml.gz"
    #EXTINF:-1 tvg-id="news.one" tvg-name="News One" tvg-logo="https://logos.example.com/news1.png" group-title="News" tvg-chno="101",News One HD
    http://stream.example.com/live/user123/pass456/1001.ts
    #EXTINF:-1 tvg-id="sport.one" tvg-logo="https://logos.example.com/sport1.png" group-title="Sports" tvg-chno="201",Sport One
    http://stream.example.com/live/user123/pass456/2001.ts
    #EXTINF:-1 tvg-id="aljazeera.ar" tvg-name="الجزيرة" group-title="عربي",الجزيرة الإخبارية
    http://stream.example.com/live/user123/pass456/3001.ts
    #EXTINF:-1 tvg-id="tf1.fr" group-title="France",TF1 Séries Films
    http://stream.example.com/live/user123/pass456/4001.ts
    """

    static let streamURLs = [
        "http://stream.example.com/live/user123/pass456/1001.ts",
        "http://stream.example.com/live/user123/pass456/2001.ts",
        "http://stream.example.com/live/user123/pass456/3001.ts",
        "http://stream.example.com/live/user123/pass456/4001.ts",
    ]

    static let hlsMaster = """
    #EXTM3U
    #EXT-X-VERSION:6
    #EXT-X-STREAM-INF:BANDWIDTH=2177116,RESOLUTION=960x540,CODECS="avc1.640020,mp4a.40.2"
    v5/prog_index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=8001000,RESOLUTION=1920x1080
    v9/prog_index.m3u8
    """

    static let hlsMedia = """
    #EXTM3U
    #EXT-X-TARGETDURATION:6
    #EXT-X-VERSION:3
    #EXT-X-MEDIA-SEQUENCE:0
    #EXTINF:6.0,
    segment0.ts
    #EXTINF:6.0,
    segment1.ts
    #EXT-X-ENDLIST
    """

    /// `count` channels spread over `groups` groups, with Arabic/French names.
    static func synthetic(count: Int, groups: Int = 50) -> String {
        var text = "#EXTM3U x-tvg-url=\"https://epg.example.com/guide.xml\"\n"
        text.reserveCapacity(count * 190)
        for i in 0..<count {
            let group = i % groups
            let name: String
            switch i % 3 {
            case 0: name = "Channel \(i) HD"
            case 1: name = "قناة \(i)"
            default: name = "Chaîne \(i) Télé"
            }
            text += "#EXTINF:-1 tvg-id=\"ch\(i)\" tvg-chno=\"\(i)\" tvg-logo=\"https://logos.example.com/\(i).png\" group-title=\"Group \(group)\",\(name)\n"
            text += "http://stream.example.com/live/user/pass/\(i).ts\n"
        }
        return text
    }
}

/// Downloader returning canned responses, optionally slowly.
final class MockDownloader: PlaylistDownloading {
    enum Response: Sendable {
        case text(String)
        /// Raw bytes (e.g. a gzip file served without Content-Encoding).
        case data(Data)
        case media
        case failure(PlaylistImportError)
        /// Suspends until cancelled.
        case hang
    }

    private let responses = OSAllocatedUnfairLock(initialState: [String: Response]())
    private let requests = OSAllocatedUnfairLock(initialState: [URL]())

    func set(_ response: Response, for url: URL) { responses.withLock { $0[url.absoluteString] = response } }
    var requestedURLs: [URL] { requests.withLock { $0 } }

    func download(from url: URL, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws -> DownloadedPlaylist {
        requests.withLock { $0.append(url) }
        let response = responses.withLock { $0[url.absoluteString] } ?? .failure(.httpStatus(404))
        switch response {
        case .text(let text):
            let data = Data(text.utf8)
            progress(DownloadProgress(receivedBytes: Int64(data.count), expectedBytes: Int64(data.count)))
            return DownloadedPlaylist(data: data, finalURL: url, mimeType: "audio/x-mpegurl", textEncodingName: "utf-8", isMediaStream: false)
        case .data(let data):
            return DownloadedPlaylist(data: data, finalURL: url, mimeType: "application/octet-stream", textEncodingName: nil, isMediaStream: false)
        case .media:
            return DownloadedPlaylist(data: Data(), finalURL: url, mimeType: "video/mp2t", textEncodingName: nil, isMediaStream: true)
        case .failure(let error):
            throw error
        case .hang:
            while true {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }
}

@MainActor
struct LibraryHarness {
    let container: ModelContainer
    let store: InMemorySecureStore
    let downloader: MockDownloader
    let library: PlaylistLibrary

    init(container: ModelContainer = PersistenceController.makeContainer(inMemory: true),
         store: InMemorySecureStore = InMemorySecureStore(),
         downloader: MockDownloader = MockDownloader()) {
        self.container = container
        self.store = store
        self.downloader = downloader
        let database = PlaylistDatabase(container: container)
        // No retry delays in tests: a retryable failure fails fast.
        let sync = XtreamSyncService(
            makeClient: { XtreamAPIClient(login: $0, transport: downloader, retry: .none) }, database: database
        )
        library = PlaylistLibrary(
            container: container,
            secrets: PlaylistSecretsStore(store: store),
            importer: PlaylistImportService(downloader: downloader, database: database, xtream: sync),
            xtreamAuthenticator: XtreamAuthenticationService(transport: downloader, retry: .none)
        )
        library.makeXtreamClient = { XtreamAPIClient(login: $0, transport: downloader, retry: .none) }
    }

    /// Adds a remote playlist served by the mock and waits for the import.
    @discardableResult
    func addRemote(_ text: String, url: String = "https://provider.example.com/get.php?username=user123&password=pass456&type=m3u_plus", name: String = "Test") async throws -> UUID {
        let url = URL(string: url)!
        downloader.set(.text(text), for: url)
        let id = try library.addRemotePlaylist(name: name, url: url)
        await library.job(for: id)?.wait()
        return id
    }
}

enum TempDirectory {
    static func make() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "StreamlyTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
