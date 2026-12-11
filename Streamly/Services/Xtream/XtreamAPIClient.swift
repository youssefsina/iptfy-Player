import Foundation

/// Errors from Xtream-compatible providers. Messages never contain URLs or
/// credentials and distinguish account problems from network problems.
enum XtreamError: Error, Equatable, Sendable, LocalizedError {
    case invalidServerURL(XtreamServer.ParseError)
    case missingCredentials
    /// `auth` = 0, or HTTP 401.
    case authenticationFailed
    case accountExpired(Date?)
    /// Status "Banned", "Disabled"… as reported.
    case accountDisabled(String)
    /// The server answered, but not like an Xtream panel (HTML, wrong JSON).
    case notXtreamServer
    /// A catalog endpoint returned something unreadable.
    case invalidResponse(String)
    /// HTTP 429.
    case rateLimited
    /// The account has no live channels, movies or series.
    case emptyLibrary
    /// Transport problem (timeout, DNS, TLS, HTTP status…).
    case transport(PlaylistImportError)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL(let reason): reason.localizedDescription
        case .missingCredentials: "Enter your username and password."
        case .authenticationFailed: "The provider rejected the username or password. Check them and try again."
        case .accountExpired(let date):
            if let date { "This account expired on \(date.formatted(date: .long, time: .omitted)). Renew it with your provider." }
            else { "This account has expired. Renew it with your provider." }
        case .accountDisabled(let status): "The provider reports this account as “\(status)”. Contact your provider to reactivate it."
        case .notXtreamServer: "This server didn't answer like an Xtream Codes–compatible provider. Check the server address (including the port)."
        case .invalidResponse(let what): "The provider sent \(what) that iptfy Player couldn't read."
        case .rateLimited: "The provider is limiting requests (HTTP 429). Wait a minute and try again."
        case .emptyLibrary: "The account doesn't offer any live channels, movies or series."
        case .transport(let error):
            switch error {
            case .httpStatus(401): XtreamError.authenticationFailed.errorDescription
            case .httpStatus(403): "The provider denied access (HTTP 403). The account may be blocked for this IP or device, or have reached its connection limit."
            default: error.localizedDescription
            }
        }
    }

    /// Worth retrying automatically or via the Retry button. Account and
    /// access errors never are: retrying won't change the answer.
    var isRetryable: Bool {
        switch self {
        case .rateLimited: true
        case .transport(let error):
            switch error {
            case .httpStatus(401), .httpStatus(403), .httpStatus(404): false
            default: error.isRetryable
            }
        default: false
        }
    }

    /// Broad classes for the login form's states.
    enum Category: Sendable { case authentication, expired, disabled, timeout, unavailable, other }

    var category: Category {
        switch self {
        case .authenticationFailed, .missingCredentials: .authentication
        case .transport(.httpStatus(401)): .authentication
        case .accountExpired: .expired
        case .accountDisabled: .disabled
        case .transport(.timedOut): .timeout
        case .transport(.cannotConnect), .transport(.dnsFailure), .transport(.offline), .transport(.connectionLost),
             .transport(.httpStatus(500...599)), .notXtreamServer, .rateLimited: .unavailable
        default: .other
        }
    }

    static func wrap(_ error: Error) -> Error {
        if error is CancellationError || error is XtreamError { return error }
        if let importError = error as? PlaylistImportError {
            if case .httpStatus(429) = importError { return XtreamError.rateLimited }
            return XtreamError.transport(importError)
        }
        if let urlError = error as? URLError {
            return urlError.code == .cancelled ? CancellationError() : XtreamError.transport(.from(urlError))
        }
        return error
    }
}

/// Everything Streamly asks an Xtream-compatible provider. All calls are
/// cancellable (task cancellation) and run off the main actor.
protocol XtreamAPI: Sendable {
    func account() async throws -> XtreamAccount
    func liveCategories() async throws -> LossyList<XtreamCategory>
    func liveStreams() async throws -> LossyList<XtreamLiveChannel>
    func movieCategories() async throws -> LossyList<XtreamCategory>
    func movies() async throws -> LossyList<XtreamMovie>
    func seriesCategories() async throws -> LossyList<XtreamCategory>
    func series() async throws -> LossyList<XtreamSeries>
    func movieInfo(streamID: Int) async throws -> XtreamMovieInfo
    func seriesInfo(seriesID: Int) async throws -> XtreamSeriesInfo
    func shortEPG(streamID: Int, limit: Int) async throws -> [XtreamEPGEntry]
}

struct RetryPolicy: Sendable {
    var maxAttempts = 3
    var baseDelay: Duration = .milliseconds(800)
    var maxDelay: Duration = .seconds(8)
    /// Injectable so tests don't wait.
    var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    static let none = RetryPolicy(maxAttempts: 1)

    func delay(afterAttempt attempt: Int) -> Duration {
        min(maxDelay, baseDelay * (1 << min(attempt - 1, 6)))
    }
}

/// `player_api.php` client. Requests go through `PlaylistDownloading`
/// (ephemeral URLSession, size cap, cancellation, redirects, gzip and
/// sanitized diagnostics). URLs carrying credentials are built per request
/// and never logged.
struct XtreamAPIClient: XtreamAPI {
    let login: XtreamLogin
    let transport: PlaylistDownloading
    var retry = RetryPolicy()

    private func fetch<T: Decodable>(_ type: T.Type, action: String?, parameters: [(String, String)] = [], what: String) async throws -> T {
        let url = login.server.apiURL(login.credentials, action: action, parameters: parameters)
        var attempt = 0
        while true {
            attempt += 1
            do {
                let downloaded = try await transport.download(from: url) { _ in }
                if downloaded.isMediaStream { throw XtreamError.notXtreamServer }
                return try decode(type, from: downloaded.data, what: what, isAccount: action == nil)
            } catch {
                let wrapped = XtreamError.wrap(error)
                try Task.checkCancellation()
                guard let xtream = wrapped as? XtreamError, xtream.isRetryable, attempt < retry.maxAttempts else { throw wrapped }
                try await retry.sleep(retry.delay(afterAttempt: attempt))
            }
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data, what: String, isAccount: Bool) throws -> T {
        let trimmed = data.prefix(64).drop { $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 || $0 == 0xEF || $0 == 0xBB || $0 == 0xBF }
        guard let first = trimmed.first, first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else {
            // Empty body or HTML (a login page, a proxy error): not an Xtream answer.
            if data.isEmpty, !isAccount, T.self is any LossyListProtocol.Type {
                return try JSONDecoder().decode(T.self, from: Data("[]".utf8))
            }
            throw isAccount ? XtreamError.notXtreamServer : XtreamError.invalidResponse(what)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw isAccount ? XtreamError.notXtreamServer : XtreamError.invalidResponse(what)
        }
    }

    func account() async throws -> XtreamAccount {
        try await fetch(XtreamAccount.self, action: nil, what: "account information")
    }

    func liveCategories() async throws -> LossyList<XtreamCategory> {
        try await fetch(LossyList<XtreamCategory>.self, action: "get_live_categories", what: "live categories")
    }

    func liveStreams() async throws -> LossyList<XtreamLiveChannel> {
        try await fetch(LossyList<XtreamLiveChannel>.self, action: "get_live_streams", what: "the channel list")
    }

    func movieCategories() async throws -> LossyList<XtreamCategory> {
        try await fetch(LossyList<XtreamCategory>.self, action: "get_vod_categories", what: "movie categories")
    }

    func movies() async throws -> LossyList<XtreamMovie> {
        try await fetch(LossyList<XtreamMovie>.self, action: "get_vod_streams", what: "the movie list")
    }

    func seriesCategories() async throws -> LossyList<XtreamCategory> {
        try await fetch(LossyList<XtreamCategory>.self, action: "get_series_categories", what: "series categories")
    }

    func series() async throws -> LossyList<XtreamSeries> {
        try await fetch(LossyList<XtreamSeries>.self, action: "get_series", what: "the series list")
    }

    func movieInfo(streamID: Int) async throws -> XtreamMovieInfo {
        try await fetch(XtreamMovieInfo.self, action: "get_vod_info", parameters: [("vod_id", String(streamID))], what: "movie details")
    }

    func seriesInfo(seriesID: Int) async throws -> XtreamSeriesInfo {
        try await fetch(XtreamSeriesInfo.self, action: "get_series_info", parameters: [("series_id", String(seriesID))], what: "series details")
    }

    func shortEPG(streamID: Int, limit: Int) async throws -> [XtreamEPGEntry] {
        try await fetch(XtreamShortEPG.self, action: "get_short_epg",
                        parameters: [("stream_id", String(streamID)), ("limit", String(limit))], what: "programme information").listings
    }
}

/// Marker so an empty body can be read as an empty list.
protocol LossyListProtocol {}
extension LossyList: LossyListProtocol {}

// MARK: - Authentication

protocol XtreamAuthenticating: Sendable {
    /// Signs in and checks the account is usable. Throws `XtreamError`.
    func authenticate(_ login: XtreamLogin) async throws -> XtreamAccount
}

/// Sign-in = `player_api.php` without an action, then an account check:
/// auth 0 → wrong credentials; Expired / past exp_date → expired; any other
/// non-Active status → disabled. Never retried on these answers.
struct XtreamAuthenticationService: XtreamAuthenticating {
    let makeClient: @Sendable (XtreamLogin) -> any XtreamAPI
    var now: @Sendable () -> Date = { Date() }

    init(transport: PlaylistDownloading, retry: RetryPolicy = RetryPolicy(), now: @escaping @Sendable () -> Date = { Date() }) {
        makeClient = { XtreamAPIClient(login: $0, transport: transport, retry: retry) }
        self.now = now
    }

    init(makeClient: @escaping @Sendable (XtreamLogin) -> any XtreamAPI, now: @escaping @Sendable () -> Date = { Date() }) {
        self.makeClient = makeClient
        self.now = now
    }

    func authenticate(_ login: XtreamLogin) async throws -> XtreamAccount {
        guard !login.credentials.username.isEmpty, !login.credentials.password.isEmpty else {
            throw XtreamError.missingCredentials
        }
        let account = try await makeClient(login).account()
        try Self.check(account, now: now())
        return account
    }

    static func check(_ account: XtreamAccount, now: Date) throws {
        guard account.isAuthenticated else { throw XtreamError.authenticationFailed }
        if account.isExpired(now: now) { throw XtreamError.accountExpired(account.expiresAt) }
        if !account.isStatusActive { throw XtreamError.accountDisabled(account.status ?? "Inactive") }
    }
}
