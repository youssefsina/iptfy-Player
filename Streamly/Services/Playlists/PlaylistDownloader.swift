import Foundation
import os

struct DownloadProgress: Equatable, Sendable {
    var receivedBytes: Int64
    /// `nil` when the server doesn't send Content-Length.
    var expectedBytes: Int64?

    var fraction: Double? {
        guard let expectedBytes, expectedBytes > 0 else { return nil }
        return min(1, Double(receivedBytes) / Double(expectedBytes))
    }
}

struct DownloadedPlaylist: Sendable {
    var data: Data
    /// URL after redirects; base for relative entries.
    var finalURL: URL
    var mimeType: String?
    var textEncodingName: String?
    /// The URL turned out to be a media stream (video/audio content type),
    /// not a text playlist. `data` is empty in that case.
    var isMediaStream: Bool
}

protocol PlaylistDownloading: Sendable {
    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadedPlaylist
}

/// Errors surfaced to the user. Messages never include URLs or credentials.
enum PlaylistImportError: Error, Equatable, Sendable, LocalizedError {
    case invalidURL
    case unsupportedScheme
    case timedOut
    case cannotConnect
    case offline
    case connectionLost
    case dnsFailure
    case tlsFailure
    case insecureHTTPBlocked
    case httpStatus(Int)
    case tooLarge
    case emptyPlaylist
    case notAPlaylist
    case unreadableText
    case fileAccessDenied
    case fileNotFound
    case unsupportedFileType
    case noChannels(skipped: Int)
    case secureStorage
    case persistence
    case network(code: Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "The address isn't a valid URL."
        case .unsupportedScheme: "Only http:// and https:// playlist addresses are supported."
        case .timedOut: "The server took too long to respond. Check the address or try again later."
        case .cannotConnect: "Couldn't connect to the server. It may be down or the address may be wrong."
        case .offline: "You appear to be offline. Check your internet connection."
        case .connectionLost: "The network connection was lost during the download."
        case .dnsFailure: "The server name couldn't be found. Check the address."
        case .tlsFailure: "The server's security certificate isn't trusted, so the connection was refused."
        case .insecureHTTPBlocked: "macOS blocked this unencrypted (http://) connection. Use the provider's https:// address."
        case .httpStatus(let code): Self.httpMessage(code)
        case .tooLarge: "The playlist is larger than the 256 MB limit."
        case .emptyPlaylist: "The playlist is empty."
        case .notAPlaylist: "This doesn't look like an M3U playlist (the server may have returned a web page or an error)."
        case .unreadableText: "The playlist's text encoding couldn't be read."
        case .fileAccessDenied: "Streamly doesn't have permission to read this file. Choose it again."
        case .fileNotFound: "The playlist file can't be found. It may have been moved or deleted."
        case .unsupportedFileType: "Choose an .m3u or .m3u8 file."
        case .noChannels(let skipped): "No playable channels were found (\(skipped) malformed entries skipped)."
        case .secureStorage: "Couldn't access the Keychain to store this playlist's credentials."
        case .persistence: "Couldn't save the playlist to the library."
        case .network(let code): "A network error occurred (code \(code))."
        }
    }

    var isRetryable: Bool {
        switch self {
        case .timedOut, .cannotConnect, .offline, .connectionLost, .dnsFailure, .network, .persistence: true
        case .httpStatus(let code): code >= 500 || code == 408 || code == 429
        default: false
        }
    }

    private static func httpMessage(_ code: Int) -> String {
        switch code {
        case 401: "The server rejected the credentials (HTTP 401). Your subscription details may be wrong or expired."
        case 403: "Access was denied (HTTP 403). The subscription may have expired or this IP may be blocked."
        case 404: "The playlist wasn't found on the server (HTTP 404). Check the address."
        case 408, 504: "The server timed out (HTTP \(code)). Try again later."
        case 429: "Too many requests (HTTP 429). Wait a moment and try again."
        case 500...599: "The provider's server had an error (HTTP \(code)). Try again later."
        default: "The server responded with an unexpected status (HTTP \(code))."
        }
    }

    static func from(_ error: URLError) -> PlaylistImportError {
        switch error.code {
        case .timedOut: .timedOut
        case .cannotConnectToHost, .cannotLoadFromNetwork: .cannotConnect
        case .notConnectedToInternet, .internationalRoamingOff, .dataNotAllowed: .offline
        case .networkConnectionLost: .connectionLost
        case .cannotFindHost, .dnsLookupFailed: .dnsFailure
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired,
             .secureConnectionFailed: .tlsFailure
        case .appTransportSecurityRequiresSecureConnection: .insecureHTTPBlocked
        case .unsupportedURL: .unsupportedScheme
        case .badURL: .invalidURL
        case .userAuthenticationRequired: .httpStatus(401)
        case .dataLengthExceedsMaximum: .tooLarge
        default: .network(code: error.errorCode)
        }
    }
}

/// Downloads a playlist with URLSession, reporting progress and honoring
/// task cancellation. Uses an ephemeral session so nothing (including URLs
/// with credentials) is written to the HTTP disk cache or cookie store.
final class URLSessionPlaylistDownloader: PlaylistDownloading {
    static let maximumSize: Int64 = 256 * 1024 * 1024

    private let configuration: URLSessionConfiguration
    private let maximumSize: Int64

    init(configuration: URLSessionConfiguration? = nil, requestTimeout: TimeInterval = 30, maximumSize: Int64 = URLSessionPlaylistDownloader.maximumSize) {
        let config = configuration ?? .ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = 15 * 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpAdditionalHeaders = ["User-Agent": "Streamly/1.0 (macOS)", "Accept": "*/*"]
        self.configuration = config
        self.maximumSize = maximumSize
    }

    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadedPlaylist {
        guard let scheme = url.scheme?.lowercased() else { throw PlaylistImportError.invalidURL }
        guard scheme == "http" || scheme == "https" else { throw PlaylistImportError.unsupportedScheme }

        let delegate = DownloadDelegate(maximumSize: maximumSize, progress: progress)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(session: session, url: url, continuation: continuation)
            }
        } onCancel: {
            delegate.cancel()
        }
    }
}

/// URLSession delegate bridging callbacks to a single continuation. All
/// mutable state is behind one lock; URLSession calls us on its own queue.
private final class DownloadDelegate: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var task: URLSessionDataTask?
        var continuation: CheckedContinuation<DownloadedPlaylist, Error>?
        var data = Data()
        var response: HTTPURLResponse?
        var isMediaStream = false
        var cancelled = false
        var failure: Error?
        var lastReport = Date.distantPast
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let maximumSize: Int64
    private let progress: @Sendable (DownloadProgress) -> Void

    init(maximumSize: Int64, progress: @escaping @Sendable (DownloadProgress) -> Void) {
        self.maximumSize = maximumSize
        self.progress = progress
    }

    func start(session: URLSession, url: URL, continuation: CheckedContinuation<DownloadedPlaylist, Error>) {
        let task = session.dataTask(with: URLRequest(url: url))
        let alreadyCancelled = state.withLock { s -> Bool in
            s.task = task
            s.continuation = continuation
            return s.cancelled
        }
        if alreadyCancelled {
            finish(.failure(CancellationError()))
        } else {
            task.resume()
        }
    }

    func cancel() {
        let task = state.withLock { s -> URLSessionDataTask? in
            s.cancelled = true
            return s.task
        }
        task?.cancel()
    }

    private func finish(_ result: Result<DownloadedPlaylist, Error>) {
        let continuation = state.withLock { s -> CheckedContinuation<DownloadedPlaylist, Error>? in
            defer { s.continuation = nil }
            return s.continuation
        }
        continuation?.resume(with: result)
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.allow)
            return
        }
        let mime = http.mimeType?.lowercased() ?? ""
        let looksLikeMedia = (mime.hasPrefix("video/") || mime.hasPrefix("audio/")) && !mime.contains("mpegurl")

        let failure: Error?
        if !(200...299).contains(http.statusCode) {
            failure = PlaylistImportError.httpStatus(http.statusCode)
        } else if http.expectedContentLength > maximumSize {
            failure = PlaylistImportError.tooLarge
        } else {
            failure = nil
        }
        state.withLock { s in
            s.response = http
            s.failure = failure
            s.isMediaStream = failure == nil && looksLikeMedia
        }
        // Don't download a live media stream (it never ends) or an error body.
        completionHandler(failure == nil && !looksLikeMedia ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let report = state.withLock { s -> DownloadProgress? in
            s.data.append(data)
            if Int64(s.data.count) > maximumSize {
                s.failure = PlaylistImportError.tooLarge
                return nil
            }
            let now = Date()
            guard now.timeIntervalSince(s.lastReport) > 0.1 else { return nil }
            s.lastReport = now
            let expected = s.response?.expectedContentLength ?? -1
            return DownloadProgress(receivedBytes: Int64(s.data.count), expectedBytes: expected > 0 ? expected : nil)
        }
        if state.withLock({ $0.failure != nil }) { dataTask.cancel(); return }
        if let report { progress(report) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let snapshot = state.withLock { $0 }
        if let failure = snapshot.failure {
            finish(.failure(failure))
            return
        }
        if snapshot.isMediaStream, let response = snapshot.response {
            finish(.success(DownloadedPlaylist(
                data: Data(), finalURL: response.url ?? task.originalRequest?.url ?? URL(fileURLWithPath: "/"),
                mimeType: response.mimeType, textEncodingName: response.textEncodingName, isMediaStream: true
            )))
            return
        }
        if let error {
            if snapshot.cancelled || (error as? URLError)?.code == .cancelled {
                finish(.failure(CancellationError()))
            } else if let urlError = error as? URLError {
                finish(.failure(PlaylistImportError.from(urlError)))
            } else {
                finish(.failure(PlaylistImportError.network(code: (error as NSError).code)))
            }
            return
        }
        let expected = snapshot.response?.expectedContentLength ?? -1
        progress(DownloadProgress(receivedBytes: Int64(snapshot.data.count), expectedBytes: expected > 0 ? expected : nil))
        finish(.success(DownloadedPlaylist(
            data: snapshot.data,
            finalURL: snapshot.response?.url ?? task.originalRequest?.url ?? URL(fileURLWithPath: "/"),
            mimeType: snapshot.response?.mimeType,
            textEncodingName: snapshot.response?.textEncodingName,
            isMediaStream: false
        )))
    }
}
