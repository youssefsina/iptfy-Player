import Foundation
import os

/// Result of "Test Connection": what was checked, what it found and what to
/// do next. Sanitized: no URL beyond its origin, no credentials.
struct ConnectionReport: Equatable, Sendable {
    enum Level: Sendable { case ok, info, warning, failure }

    struct Item: Equatable, Sendable, Identifiable {
        var title: String
        var detail: String
        var level: Level
        var id: String { title }
    }

    var items: [Item]
    var conclusion: String
    var conclusionLevel: Level
    var diagnostics: ImportDiagnostics?

    /// Copyable plain text, safe to send to a provider.
    var text: String {
        var lines = ["iptfy Player connection test", ""]
        lines += items.map { "\($0.level.symbol) \($0.title): \($0.detail)" }
        lines += ["", "Conclusion: \(conclusion)"]
        if let diagnostics { lines += ["", "Technical details:", diagnostics.report] }
        return lines.joined(separator: "\n")
    }
}

extension ConnectionReport.Level {
    var symbol: String {
        switch self {
        case .ok: "[OK]"
        case .info: "[i]"
        case .warning: "[!]"
        case .failure: "[X]"
        }
    }
}

/// Account details from the provider's Xtream Codes API (`player_api.php`
/// without an action), the documented way clients check a subscription.
struct XtreamAccountStatus: Equatable, Sendable {
    var authenticated: Bool
    var status: String?
    var expiresAt: Date?
    var isTrial: Bool?
    var activeConnections: Int?
    var maxConnections: Int?
    var allowedOutputFormats: [String]

    /// Lenient: panels disagree on whether numbers are strings or ints.
    init?(json data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let user = root["user_info"] as? [String: Any] else { return nil }
        authenticated = Self.int(user["auth"]) == 1
        status = user["status"] as? String
        expiresAt = Self.int(user["exp_date"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
        isTrial = Self.int(user["is_trial"]).map { $0 == 1 }
        activeConnections = Self.int(user["active_cons"])
        maxConnections = Self.int(user["max_connections"])
        allowedOutputFormats = (user["allowed_output_formats"] as? [Any])?.compactMap { $0 as? String } ?? []
    }

    init(authenticated: Bool, status: String?, expiresAt: Date?, isTrial: Bool?, activeConnections: Int?, maxConnections: Int?, allowedOutputFormats: [String]) {
        self.authenticated = authenticated
        self.status = status
        self.expiresAt = expiresAt
        self.isTrial = isTrial
        self.activeConnections = activeConnections
        self.maxConnections = maxConnections
        self.allowedOutputFormats = allowedOutputFormats
    }

    var isActive: Bool { authenticated && (status ?? "Active").caseInsensitiveCompare("Active") == .orderedSame }

    private static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let string as String: Int(string.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }
}

protocol ConnectionTesting: Sendable {
    func testConnection(to url: URL) async -> ConnectionReport
}

/// Probes a playlist URL (first 64 KB only) and, for Xtream-style URLs,
/// the provider's account API. Read-only: it sends the same request a
/// player would, once, and never retries with different identities.
struct URLSessionConnectionTester: ConnectionTesting {
    static let probeLimit = 64 * 1024

    var configuration: URLSessionConfiguration?
    var timeout: TimeInterval = 20
    /// "Now", injectable for tests of expiry handling.
    var now: @Sendable () -> Date = { Date() }

    func testConnection(to url: URL) async -> ConnectionReport {
        var items: [ConnectionReport.Item] = []
        let probe = await probePlaylist(url)
        items.append(probe.item)

        var account: XtreamAccountStatus?
        var accountChecked = false
        if let apiURL = Self.accountAPIURL(for: url) {
            accountChecked = true
            let result = await fetchAccount(apiURL)
            items += result.items
            account = result.status
        }

        if let account, let requested = Self.queryValue("output", in: url), !account.allowedOutputFormats.isEmpty,
           !account.allowedOutputFormats.contains(where: { $0.caseInsensitiveCompare(requested) == .orderedSame }) {
            items.append(.init(
                title: "Output format",
                detail: "The URL asks for output=\(requested), but the account allows \(account.allowedOutputFormats.joined(separator: ", ")).",
                level: .warning
            ))
        }

        let (conclusion, level) = Self.conclude(probe: probe, account: account, accountChecked: accountChecked, url: url, now: now())
        return ConnectionReport(items: items, conclusion: conclusion, conclusionLevel: level, diagnostics: probe.diagnostics)
    }

    // MARK: Playlist probe

    struct Probe: Sendable {
        var item: ConnectionReport.Item
        var error: PlaylistImportError?
        var bodyKind: ImportDiagnostics.BodyKind?
        var diagnostics: ImportDiagnostics
    }

    private func makeSession() -> URLSession {
        let config = URLSessionPlaylistDownloader.makeConfiguration(
            configuration.map { $0.copy() as! URLSessionConfiguration }, requestTimeout: timeout
        )
        config.timeoutIntervalForResource = timeout * 2
        return URLSession(configuration: config)
    }

    private func probePlaylist(_ url: URL) async -> Probe {
        var diagnostics = ImportDiagnostics(requestURL: url, userAgent: URLSessionPlaylistDownloader.userAgent)
        let sanitizer = Sanitizer(url: url)
        let redirects = RedirectRecorder()
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let started = ContinuousClock.now
        do {
            let (bytes, response) = try await session.bytes(for: URLRequest(url: url), delegate: redirects)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            diagnostics.record(response: http, sanitizer: sanitizer)
            let mime = http.mimeType?.lowercased() ?? ""
            var prefix = Data()
            let isMedia = (mime.hasPrefix("video/") || mime.hasPrefix("audio/")) && !mime.contains("mpegurl")
            if !isMedia {
                for try await byte in bytes {
                    prefix.append(byte)
                    if prefix.count >= Self.probeLimit { break }
                }
            }
            diagnostics.record(body: prefix, totalBytes: Int64(prefix.count), sanitizer: sanitizer)
            if isMedia { diagnostics.bodyKind = .mpegTS }
            diagnostics.redirects = redirects.hops
            diagnostics.elapsed = ContinuousClock.now - started

            let kind = diagnostics.bodyKind ?? .empty
            if !(200...299).contains(http.statusCode) {
                let error = PlaylistImportError.httpStatus(http.statusCode)
                // The full message points to Test Connection; here, state the fact.
                let detail = PlaylistImportError.isNonstandardStatus(http.statusCode)
                    ? "Refused with HTTP \(http.statusCode), a non-standard, provider-specific status. The server didn't send a playlist."
                    : error.localizedDescription
                return Probe(item: .init(title: "Playlist download", detail: detail, level: .failure),
                             error: error, bodyKind: kind, diagnostics: diagnostics)
            }
            switch kind {
            case .m3u:
                let detail = prefix.count >= Self.probeLimit
                    ? "The server sends an M3U playlist (first \(Self.probeLimit / 1024) KB checked)."
                    : "The server sends an M3U playlist."
                return Probe(item: .init(title: "Playlist download", detail: detail, level: .ok), bodyKind: kind, diagnostics: diagnostics)
            case .hlsManifest, .mpegTS:
                return Probe(item: .init(title: "Playlist download", detail: "This address is a single stream (\(kind.rawValue)), not a channel list. It will be added as one channel.", level: .ok),
                             bodyKind: kind, diagnostics: diagnostics)
            case .empty:
                return Probe(item: .init(title: "Playlist download", detail: PlaylistImportError.emptyPlaylist.localizedDescription, level: .failure),
                             error: .emptyPlaylist, bodyKind: kind, diagnostics: diagnostics)
            default:
                return Probe(item: .init(title: "Playlist download", detail: "The server answered HTTP \(http.statusCode) but sent \(kind.rawValue.lowercased()), not an M3U playlist.", level: .failure),
                             error: .notAPlaylist, bodyKind: kind, diagnostics: diagnostics)
            }
        } catch {
            diagnostics.redirects = redirects.hops
            diagnostics.elapsed = ContinuousClock.now - started
            let importError: PlaylistImportError
            if let urlError = error as? URLError {
                diagnostics.networkError = ImportDiagnostics.describe(urlError)
                importError = .from(urlError)
            } else {
                importError = .network(code: (error as NSError).code)
            }
            return Probe(item: .init(title: "Playlist download", detail: importError.localizedDescription, level: .failure),
                         error: importError, diagnostics: diagnostics)
        }
    }

    // MARK: Xtream account

    /// `player_api.php` next to the playlist script, with only the
    /// credentials, when the URL carries `username` and `password`.
    static func accountAPIURL(for url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              // Percent-encoded as pasted: decoding and re-encoding would turn
              // "%2B" into "+", which PHP reads as a space.
              let items = components.percentEncodedQueryItems,
              let username = items.first(where: { $0.name.lowercased() == "username" })?.value, !username.isEmpty,
              let password = items.first(where: { $0.name.lowercased() == "password" })?.value, !password.isEmpty
        else { return nil }
        var path = components.path
        if let slash = path.lastIndex(of: "/") { path = String(path[...slash]) } else { path = "/" }
        components.path = path + "player_api.php"
        components.percentEncodedQueryItems = [URLQueryItem(name: "username", value: username), URLQueryItem(name: "password", value: password)]
        components.fragment = nil
        return components.url
    }

    static func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?
            .first(where: { $0.name.lowercased() == name })?.value
    }

    private func fetchAccount(_ apiURL: URL) async -> (items: [ConnectionReport.Item], status: XtreamAccountStatus?) {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        do {
            var request = URLRequest(url: apiURL)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                let detail = code == 0 ? "No HTTP response." : PlaylistImportError.httpStatus(code).localizedDescription
                return ([.init(title: "Account (Xtream API)", detail: detail, level: .warning)], nil)
            }
            guard let status = XtreamAccountStatus(json: data.prefix(1024 * 1024)) else {
                return ([.init(title: "Account (Xtream API)", detail: "The server didn't return Xtream account information, so the account couldn't be checked.", level: .info)], nil)
            }
            return (accountItems(status), status)
        } catch {
            let message = (error as? URLError).map { PlaylistImportError.from($0).localizedDescription } ?? "The account check failed."
            return ([.init(title: "Account (Xtream API)", detail: message, level: .warning)], nil)
        }
    }

    private func accountItems(_ account: XtreamAccountStatus) -> [ConnectionReport.Item] {
        guard account.authenticated else {
            return [.init(title: "Account", detail: "The provider rejected the username or password.", level: .failure)]
        }
        var items: [ConnectionReport.Item] = []
        let status = account.status ?? "Unknown"
        items.append(.init(title: "Account", detail: "Signed in. Status: \(status)\(account.isTrial == true ? " (trial)" : "").",
                           level: account.isActive ? .ok : .failure))
        if let expiresAt = account.expiresAt {
            let date = expiresAt.formatted(date: .long, time: .omitted)
            items.append(expiresAt < now()
                ? .init(title: "Expiry", detail: "Expired on \(date).", level: .failure)
                : .init(title: "Expiry", detail: "Valid until \(date).", level: .ok))
        }
        if let active = account.activeConnections, let max = account.maxConnections, max > 0 {
            items.append(.init(title: "Connections", detail: "\(active) of \(max) in use.", level: active >= max ? .warning : .ok))
        }
        if !account.allowedOutputFormats.isEmpty {
            items.append(.init(title: "Allowed formats", detail: account.allowedOutputFormats.joined(separator: ", "), level: .info))
        }
        return items
    }

    // MARK: Conclusion

    static func conclude(probe: Probe, account: XtreamAccountStatus?, accountChecked: Bool, url: URL, now: Date) -> (String, ConnectionReport.Level) {
        if probe.error == nil {
            return ("The playlist is reachable and looks valid. Importing it should work.", .ok)
        }
        if let account, !account.authenticated {
            return ("The provider doesn't accept these credentials. Check the username and password in the URL, or ask your provider whether the line is still valid.", .failure)
        }
        if let account, !account.isActive {
            return ("The provider reports the account as \(account.status ?? "inactive"). The provider has to reactivate it.", .failure)
        }
        if let account, let expiresAt = account.expiresAt, expiresAt < now {
            return ("The subscription has expired. Renew it with your provider.", .failure)
        }
        let requested = queryValue("output", in: url)
        if let account, let requested, !account.allowedOutputFormats.isEmpty,
           !account.allowedOutputFormats.contains(where: { $0.caseInsensitiveCompare(requested) == .orderedSame }) {
            let allowed = account.allowedOutputFormats.joined(separator: " or ")
            return ("The account doesn't allow the '\(requested)' output this URL asks for. Edit the source and use output=\(allowed), or ask your provider to enable '\(requested)'.", .failure)
        }
        if let account, let active = account.activeConnections, let max = account.maxConnections, max > 0, active >= max {
            return ("All of the account's connections are in use (\(active) of \(max)). Stop playback on other devices and retry.", .warning)
        }
        if case .httpStatus(let code) = probe.error, PlaylistImportError.isNonstandardStatus(code) {
            if account?.isActive == true {
                return ("Your account is active and the provider's API answers, but their server refuses to send the M3U playlist (HTTP \(code)). This restriction is on the provider's side; iptfy Player won't try to get around it. Ask the provider to enable M3U (get.php) playlist downloads for your line.", .failure)
            }
            return ("The provider's server refuses to send this playlist (HTTP \(code), a provider-specific code)\(accountChecked ? " and the account couldn't be confirmed" : ""). Contact your provider with the technical details below (they contain no credentials).", .failure)
        }
        return (probe.error?.localizedDescription ?? "The playlist couldn't be checked.", .failure)
    }
}

/// Records redirect hops (origins only) for one request.
private final class RedirectRecorder: NSObject, URLSessionTaskDelegate, Sendable {
    private let state = OSAllocatedUnfairLock(initialState: [String]())

    var hops: [String] { state.withLock { $0 } }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        state.withLock { $0.append(Redactor.describe(url)) }
        return request
    }
}
