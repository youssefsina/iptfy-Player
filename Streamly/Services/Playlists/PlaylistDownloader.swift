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
    case tooManyRedirects
    case badServerResponse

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
        case .fileAccessDenied: "iptfy Player doesn't have permission to read this file. Choose it again."
        case .fileNotFound: "The playlist file can't be found. It may have been moved or deleted."
        case .unsupportedFileType: "Choose an .m3u or .m3u8 file."
        case .noChannels(let skipped): "No playable channels were found (\(skipped) malformed entries skipped)."
        case .secureStorage: "Couldn't access the Keychain to store this playlist's credentials."
        case .persistence: "Couldn't save the playlist to the library."
        case .network(let code): "A network error occurred (code \(code))."
        case .tooManyRedirects: "The server redirected too many times. The address may be outdated; ask your provider for the current one."
        case .badServerResponse: "The server sent a response iptfy Player couldn't read (it may be compressed incorrectly or cut off). Try again, or contact your provider."
        }
    }

    var isRetryable: Bool {
        switch self {
        case .timedOut, .cannotConnect, .offline, .connectionLost, .dnsFailure, .network, .persistence, .badServerResponse: true
        case .httpStatus(let code): (500...599).contains(code) || code == 408 || code == 429
        default: false
        }
    }

    /// Status codes outside the HTTP standard (100–599). IPTV panels use
    /// them for provider-specific refusals; their meaning isn't documented.
    static func isNonstandardStatus(_ code: Int) -> Bool { !(100...599).contains(code) }

    private static func httpMessage(_ code: Int) -> String {
        switch code {
        case 884:
            "The provider refused to send this playlist (HTTP 884). 884 isn't a standard HTTP status: IPTV panels return it when M3U downloads (get.php) are disabled for an account, region or output format, often while the subscription itself is active. Use Test Connection to check your account, and ask your provider to enable M3U playlist access."
        case _ where isNonstandardStatus(code):
            "The provider refused the request with a non-standard status (HTTP \(code)), which is specific to their server. Use Test Connection for details, or ask your provider what it means for your account."
        case 400: "The server rejected the request (HTTP 400). Check that the whole address was pasted, including every parameter."
        case 405: "The server doesn't allow playlist downloads at this address (HTTP 405). Check the address with your provider."
        case 406: "The server can't provide the playlist in the requested format (HTTP 406). Try another 'type' or 'output' value from your provider."
        case 410: "This playlist address is no longer available (HTTP 410). Ask your provider for the current one."
        case 451: "The provider blocked this playlist for legal reasons (HTTP 451)."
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
        case .httpTooManyRedirects, .redirectToNonExistentLocation: .tooManyRedirects
        case .badServerResponse, .cannotDecodeContentData, .cannotDecodeRawData, .cannotParseResponse: .badServerResponse
        default: .network(code: error.errorCode)
        }
    }
}

/// Downloads a playlist with URLSession, reporting progress and honoring
/// task cancellation. Uses an ephemeral session so nothing (including URLs
/// with credentials) is written to the HTTP disk cache or cookie store.
///
/// Redirects are followed by URLSession (http and https, up to its limit);
/// compressed responses (gzip, deflate, br) are decoded transparently because
/// `Accept-Encoding` is left to URLSession. The content is validated by the
/// import service, not by its Content-Type or the URL's extension.
final class URLSessionPlaylistDownloader: PlaylistDownloading {
    static let maximumSize: Int64 = 256 * 1024 * 1024
    /// Bytes of an error response kept for diagnostics.
    static let errorBodyLimit = 16 * 1024

    /// Honest identification: app name and version, no impersonation of
    /// other players.
    static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Streamly/\(version) (Macintosh; macOS)"
    }()

    private let configuration: URLSessionConfiguration
    private let maximumSize: Int64

    init(configuration: URLSessionConfiguration? = nil, requestTimeout: TimeInterval = 30, maximumSize: Int64 = URLSessionPlaylistDownloader.maximumSize) {
        self.configuration = Self.makeConfiguration(configuration, requestTimeout: requestTimeout)
        self.maximumSize = maximumSize
    }

    static func makeConfiguration(_ base: URLSessionConfiguration?, requestTimeout: TimeInterval) -> URLSessionConfiguration {
        let config = base ?? .ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = 15 * 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept": "*/*"]
        return config
    }

    func download(
        from url: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> DownloadedPlaylist {
        guard let scheme = url.scheme?.lowercased() else { throw PlaylistImportError.invalidURL }
        guard scheme == "http" || scheme == "https" else { throw PlaylistImportError.unsupportedScheme }

        let recorder = ImportDiagnosticsRecorder.current
        recorder?.update { $0 = ImportDiagnostics(requestURL: url, userAgent: Self.userAgent) }
        let delegate = DownloadDelegate(maximumSize: maximumSize, sanitizer: Sanitizer(url: url), recorder: recorder, progress: progress)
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
        /// Reading the start of an error body for diagnostics.
        var isErrorBody = false
        var sniffed = false
        var cancelled = false
        var failure: Error?
        var lastReport = Date.distantPast
        var redirects: [String] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let maximumSize: Int64
    private let sanitizer: Sanitizer
    private let recorder: ImportDiagnosticsRecorder?
    private let progress: @Sendable (DownloadProgress) -> Void
    private let started = ContinuousClock.now

    init(maximumSize: Int64, sanitizer: Sanitizer, recorder: ImportDiagnosticsRecorder?, progress: @escaping @Sendable (DownloadProgress) -> Void) {
        self.maximumSize = maximumSize
        self.sanitizer = sanitizer
        self.recorder = recorder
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

    // MARK: URLSessionTaskDelegate

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Only follow redirects to web URLs; record where they lead (origin only).
        guard let url = request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            completionHandler(nil)
            return
        }
        state.withLock { $0.redirects.append(Redactor.describe(url)) }
        completionHandler(request)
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
            // An unsuccessful status is never an import, whatever the body says.
            failure = PlaylistImportError.httpStatus(http.statusCode)
        } else if http.expectedContentLength > maximumSize {
            failure = PlaylistImportError.tooLarge
        } else {
            failure = nil
        }
        let isErrorBody = failure != nil && !(failure as? PlaylistImportError == .tooLarge)
        state.withLock { s in
            s.response = http
            s.failure = failure
            s.isErrorBody = isErrorBody
            s.isMediaStream = failure == nil && looksLikeMedia
        }
        let sanitizer = sanitizer
        recorder?.update { $0?.record(response: http, sanitizer: sanitizer) }
        // Don't download a live media stream (it never ends). Read the start
        // of an error body: providers often explain the refusal there.
        completionHandler(looksLikeMedia && failure == nil || (failure != nil && !isErrorBody) ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        enum Action { case none, report(DownloadProgress), stop }
        let action = state.withLock { s -> Action in
            s.data.append(data)
            if s.isErrorBody {
                return s.data.count >= URLSessionPlaylistDownloader.errorBodyLimit ? .stop : .none
            }
            if Int64(s.data.count) > maximumSize {
                s.failure = PlaylistImportError.tooLarge
                return .stop
            }
            // A URL without an extension may be a raw MPEG-TS stream served
            // as octet-stream: detect it instead of downloading forever.
            if !s.sniffed, s.data.count >= 188 * 3 {
                s.sniffed = true
                if MPEGTS.looksLikeTransportStream(s.data) {
                    s.isMediaStream = true
                    return .stop
                }
            }
            let now = Date()
            guard now.timeIntervalSince(s.lastReport) > 0.1 else { return .none }
            s.lastReport = now
            let expected = s.response?.expectedContentLength ?? -1
            return .report(DownloadProgress(receivedBytes: Int64(s.data.count), expectedBytes: expected > 0 ? expected : nil))
        }
        switch action {
        case .none: break
        case .report(let report): progress(report)
        case .stop: dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let snapshot = state.withLock { $0 }
        recordDiagnostics(snapshot, error: error)
        if let failure = snapshot.failure {
            finish(.failure(failure))
            return
        }
        let finalURL = snapshot.response?.url ?? task.originalRequest?.url ?? URL(fileURLWithPath: "/")
        if snapshot.isMediaStream, let response = snapshot.response {
            finish(.success(DownloadedPlaylist(
                data: Data(), finalURL: finalURL,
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
            finalURL: finalURL,
            mimeType: snapshot.response?.mimeType,
            textEncodingName: snapshot.response?.textEncodingName,
            isMediaStream: false
        )))
    }

    private func recordDiagnostics(_ snapshot: State, error: Error?) {
        guard let recorder else { return }
        let sanitizer = sanitizer
        let elapsed = ContinuousClock.now - started
        let networkError: String? = {
            guard let urlError = error as? URLError, urlError.code != .cancelled, !snapshot.cancelled else { return nil }
            return ImportDiagnostics.describe(urlError)
        }()
        let prefix = snapshot.data.prefix(URLSessionPlaylistDownloader.errorBodyLimit)
        let total = Int64(snapshot.data.count)
        let hasResponse = snapshot.response != nil
        let isMedia = snapshot.isMediaStream
        let redirects = snapshot.redirects
        recorder.update { d in
            d?.redirects = redirects
            d?.elapsed = elapsed
            if let networkError { d?.networkError = networkError }
            guard hasResponse else { return }
            if isMedia {
                d?.bytesReceived = total
                d?.bodyKind = .mpegTS
            } else {
                d?.record(body: Data(prefix), totalBytes: total, sanitizer: sanitizer)
            }
        }
    }
}
