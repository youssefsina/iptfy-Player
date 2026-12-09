import Foundation
import os
import Testing
@testable import Streamly

/// Serves canned responses per host, so parallel tests don't interfere.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    enum Stub: Sendable {
        case response(status: Int, mime: String, body: Data)
        case responseWithHeaders(status: Int, headers: [String: String], body: Data)
        case redirect(to: URL, status: Int)
        case error(URLError.Code)
        /// Sends headers, then never finishes (until stopLoading).
        case stall
    }

    private static let stubs = OSAllocatedUnfairLock(initialState: [String: Stub]())
    private static let stopped = OSAllocatedUnfairLock(initialState: Set<String>())
    private static let requests = OSAllocatedUnfairLock(initialState: [String: URLRequest]())

    static func register(_ stub: Stub, host: String) { stubs.withLock { $0[host] = stub } }
    /// A stub for one path on a host; takes precedence over the host stub.
    static func register(_ stub: Stub, host: String, path: String) { stubs.withLock { $0[host + path] = stub } }
    /// The last request that reached `host` (after URLSession added its headers).
    static func lastRequest(host: String) -> URLRequest? { requests.withLock { $0[host] } }
    static func wasStopped(host: String) -> Bool { stopped.withLock { $0.contains(host) } }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return config
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let host = url.host() ?? ""
        Self.requests.withLock { $0[host] = request }
        let stub = Self.stubs.withLock { $0[host + url.path()] ?? $0[host] } ?? .error(.cannotFindHost)
        switch stub {
        case .redirect(let target, let status):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [
                "Location": target.absoluteString,
            ])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        case .response(let status, let mime, let body):
            deliver(url: url, status: status, headers: ["Content-Type": mime, "Content-Length": "\(body.count)"], body: body)
        case .responseWithHeaders(let status, let headers, let body):
            deliver(url: url, status: status, headers: headers, body: body)
        case .error(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .stall:
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/plain"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
    }

    private func deliver(url: URL, status: Int, headers: [String: String], body: Data) {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Deliver in chunks to exercise progress reporting.
        var offset = 0
        while offset < body.count {
            let end = min(offset + 64 * 1024, body.count)
            client?.urlProtocol(self, didLoad: body.subdata(in: offset..<end))
            offset = end
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        let host = request.url?.host() ?? ""
        Self.stopped.withLock { _ = $0.insert(host) }
    }
}

struct PlaylistDownloaderTests {
    let downloader = URLSessionPlaylistDownloader(configuration: StubURLProtocol.configuration())

    private func uniqueURL(_ path: String = "/get.php?username=u&password=p") -> URL {
        URL(string: "https://\(UUID().uuidString.lowercased()).test\(path)")!
    }

    @Test func downloadsPlaylistAndReportsProgress() async throws {
        let url = uniqueURL()
        let body = Data(Fixtures.synthetic(count: 2_000).utf8)
        StubURLProtocol.register(.response(status: 200, mime: "audio/x-mpegurl", body: body), host: url.host()!)
        let updates = OSAllocatedUnfairLock(initialState: [DownloadProgress]())
        let result = try await downloader.download(from: url) { p in updates.withLock { $0.append(p) } }
        #expect(result.data == body)
        #expect(!result.isMediaStream)
        let last = try #require(updates.withLock { $0.last })
        #expect(last.receivedBytes == Int64(body.count))
        #expect(last.fraction == 1)
    }

    @Test(arguments: [401, 403, 404, 500, 503])
    func mapsHTTPErrors(status: Int) async {
        let url = uniqueURL()
        StubURLProtocol.register(.response(status: status, mime: "text/html", body: Data("<html>nope</html>".utf8)), host: url.host()!)
        await #expect(throws: PlaylistImportError.httpStatus(status)) {
            _ = try await downloader.download(from: url) { _ in }
        }
        let message = PlaylistImportError.httpStatus(status).localizedDescription
        #expect(message.contains("\(status)"))
        #expect(!message.contains(url.host()!), "errors never echo the URL")
    }

    @Test func mapsNetworkErrors() async {
        let cases: [(URLError.Code, PlaylistImportError)] = [
            (.timedOut, .timedOut),
            (.cannotConnectToHost, .cannotConnect),
            (.notConnectedToInternet, .offline),
            (.networkConnectionLost, .connectionLost),
            (.cannotFindHost, .dnsFailure),
            (.serverCertificateUntrusted, .tlsFailure),
            (.serverCertificateHasBadDate, .tlsFailure),
            (.appTransportSecurityRequiresSecureConnection, .insecureHTTPBlocked),
        ]
        for (code, expected) in cases {
            let url = uniqueURL()
            StubURLProtocol.register(.error(code), host: url.host()!)
            await #expect(throws: expected) {
                _ = try await downloader.download(from: url) { _ in }
            }
        }
        #expect(PlaylistImportError.timedOut.isRetryable)
        #expect(!PlaylistImportError.tlsFailure.isRetryable)
        #expect(PlaylistImportError.httpStatus(503).isRetryable)
        #expect(!PlaylistImportError.httpStatus(401).isRetryable)
    }

    @Test func detectsMediaStreamWithoutDownloadingIt() async throws {
        let url = uniqueURL("/live/1.ts")
        StubURLProtocol.register(.response(status: 200, mime: "video/mp2t", body: Data(count: 1_000_000)), host: url.host()!)
        let result = try await downloader.download(from: url) { _ in }
        #expect(result.isMediaStream)
        #expect(result.data.isEmpty)
    }

    @Test func mpegURLContentTypeIsAPlaylistNotMedia() async throws {
        let url = uniqueURL("/list.m3u8")
        StubURLProtocol.register(.response(status: 200, mime: "application/vnd.apple.mpegurl", body: Data(Fixtures.basic.utf8)), host: url.host()!)
        let result = try await downloader.download(from: url) { _ in }
        #expect(!result.isMediaStream)
    }

    @Test func enforcesSizeLimit() async {
        let small = URLSessionPlaylistDownloader(configuration: StubURLProtocol.configuration(), maximumSize: 1_000)
        let url = uniqueURL()
        StubURLProtocol.register(.response(status: 200, mime: "text/plain", body: Data(count: 5_000)), host: url.host()!)
        await #expect(throws: PlaylistImportError.tooLarge) {
            _ = try await small.download(from: url) { _ in }
        }
    }

    @Test func rejectsNonHTTPSchemes() async {
        await #expect(throws: PlaylistImportError.unsupportedScheme) {
            _ = try await downloader.download(from: URL(string: "ftp://example.com/list.m3u")!) { _ in }
        }
    }

    @Test func cancellationStopsTheRequest() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.stall, host: url.host()!)
        let task = Task { try await downloader.download(from: url) { _ in } }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        try await Task.sleep(for: .milliseconds(100))
        #expect(StubURLProtocol.wasStopped(host: url.host()!))
    }
}
