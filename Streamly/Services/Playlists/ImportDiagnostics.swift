import Foundation
import os

/// Sanitized technical details about one playlist request, shown under
/// "Technical Details" when an import fails and copied by "Copy Details".
///
/// Everything is sanitized when it is recorded, so this value never holds a
/// full URL, a query value, a path that might embed credentials, cookies or
/// the playlist body (only a short scrubbed excerpt of error pages).
struct ImportDiagnostics: Equatable, Sendable {
    struct Header: Equatable, Sendable {
        var name: String
        var value: String
    }

    enum BodyKind: String, Sendable {
        case m3u = "M3U playlist"
        case hlsManifest = "HLS manifest"
        case html = "HTML page"
        case json = "JSON"
        case xml = "XML"
        case mpegTS = "MPEG-TS video"
        case empty = "Empty"
        case text = "Plain text"
        case binary = "Binary data"
    }

    /// "http://host:8080" — scheme, host and port only.
    var origin: String
    /// The script/file name ("get.php"), or nil when the path is hidden.
    var endpoint: String?
    /// Query parameter names only ("username, password, type, output").
    var queryParameterNames: [String]
    var userAgent: String
    /// Origins of each redirect hop.
    var redirects: [String] = []
    var httpStatus: Int?
    var responseHeaders: [Header] = []
    var bytesReceived: Int64 = 0
    var bodyKind: BodyKind?
    /// First characters of a non-playlist body (error page), scrubbed.
    var bodyExcerpt: String?
    /// URLError code name, e.g. "timedOut (-1001)".
    var networkError: String?
    var elapsed: Duration = .zero

    var isNonstandardStatus: Bool { httpStatus.map { !(100...599).contains($0) } ?? false }

    /// Plain-text report for the clipboard. Safe to share with a provider.
    var report: String {
        var lines: [String] = []
        lines.append("Server: \(origin)")
        if let endpoint { lines.append("Endpoint: \(endpoint)") }
        if !queryParameterNames.isEmpty {
            lines.append("Query parameters: \(queryParameterNames.joined(separator: ", ")) (values hidden)")
        }
        lines.append("User-Agent: \(userAgent)")
        if !redirects.isEmpty { lines.append("Redirects: \(redirects.joined(separator: " → "))") }
        if let httpStatus {
            lines.append("HTTP status: \(httpStatus)\(isNonstandardStatus ? " (non-standard, provider-specific)" : "")")
        }
        for header in responseHeaders { lines.append("\(header.name): \(header.value)") }
        lines.append("Bytes received: \(bytesReceived.formatted())")
        if let bodyKind { lines.append("Response body: \(bodyKind.rawValue)") }
        if let bodyExcerpt { lines.append("Body excerpt: \(bodyExcerpt)") }
        if let networkError { lines.append("Network error: \(networkError)") }
        lines.append("Elapsed: \(elapsed.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)))")
        return lines.joined(separator: "\n")
    }
}

extension ImportDiagnostics {
    /// Headers worth showing; everything else (cookies, auth, custom
    /// headers that might echo the request) is dropped.
    static let headerAllowlist = [
        "Content-Type", "Content-Length", "Content-Encoding", "Transfer-Encoding",
        "Server", "Location", "Retry-After", "Date",
    ]

    static let excerptLength = 240

    static func describe(_ error: URLError) -> String {
        let names: [URLError.Code: String] = [
            .timedOut: "timed out", .cannotConnectToHost: "cannot connect to host",
            .cannotFindHost: "cannot find host", .dnsLookupFailed: "DNS lookup failed",
            .networkConnectionLost: "connection lost", .notConnectedToInternet: "offline",
            .secureConnectionFailed: "TLS handshake failed", .serverCertificateUntrusted: "untrusted certificate",
            .serverCertificateHasBadDate: "expired certificate", .serverCertificateHasUnknownRoot: "unknown certificate root",
            .appTransportSecurityRequiresSecureConnection: "blocked by App Transport Security",
            .httpTooManyRedirects: "too many redirects", .redirectToNonExistentLocation: "redirect to missing location",
            .badServerResponse: "bad server response", .cannotDecodeContentData: "cannot decode compressed content",
            .cannotParseResponse: "cannot parse response", .zeroByteResource: "empty response",
        ]
        return "\(names[error.code] ?? "URL error") (\(error.errorCode))"
    }

    init(requestURL url: URL, userAgent: String) {
        let sanitizer = Sanitizer(url: url)
        self.init(
            origin: Redactor.describe(url),
            endpoint: Self.endpoint(of: url),
            queryParameterNames: sanitizer.parameterNames,
            userAgent: userAgent
        )
    }

    /// Only a final path component that looks like a script or file name
    /// ("get.php", "playlist.m3u"); other paths can embed tokens or
    /// credentials (e.g. "/live/<user>/<pass>/1.ts"), so they're hidden.
    static func endpoint(of url: URL) -> String? {
        let last = url.lastPathComponent
        guard !last.isEmpty, last != "/" else { return "/" }
        let isFileName = last.contains(".") && last.count <= 40
            && last.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) }
        return isFileName ? last : "(path hidden)"
    }

    mutating func record(response: HTTPURLResponse, sanitizer: Sanitizer) {
        httpStatus = response.statusCode
        responseHeaders = Self.headerAllowlist.compactMap { name in
            guard let value = response.value(forHTTPHeaderField: name) else { return nil }
            if name == "Location", let url = URL(string: value, relativeTo: response.url) {
                return Header(name: name, value: Redactor.describe(url.absoluteURL) + " (path hidden)")
            }
            return Header(name: name, value: String(sanitizer.scrub(value).prefix(120)))
        }
    }

    mutating func record(body prefix: Data, totalBytes: Int64, sanitizer: Sanitizer) {
        bytesReceived = totalBytes
        let kind = Self.classify(prefix)
        bodyKind = kind
        switch kind {
        case .html, .json, .xml, .text:
            bodyExcerpt = sanitizer.excerpt(of: prefix, limit: Self.excerptLength)
        default:
            bodyExcerpt = nil
        }
    }

    /// Classifies a body from its first bytes (content, not Content-Type:
    /// providers often send playlists as text/html or octet-stream).
    static func classify(_ data: Data) -> BodyKind {
        if data.isEmpty { return .empty }
        if MPEGTS.looksLikeTransportStream(data) { return .mpegTS }
        guard let text = String(data: data.prefix(4096), encoding: .utf8)
            ?? String(data: data.prefix(4095), encoding: .utf8)
            ?? String(data: data.prefix(4096), encoding: .isoLatin1),
            !text.contains("\0") else { return .binary }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if trimmed.isEmpty { return .empty }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("#extm3u") || lower.hasPrefix("#extinf") {
            return lower.contains("#ext-x-") ? .hlsManifest : .m3u
        }
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") || lower.contains("<body") { return .html }
        if lower.hasPrefix("{") || lower.hasPrefix("[") { return .json }
        if lower.hasPrefix("<?xml") || lower.hasPrefix("<") { return .xml }
        return .text
    }
}

/// Removes everything secret from text derived from one request: URLs
/// (reduced to their origin), userinfo, and every query value and path
/// component of the request URL that could be a credential.
struct Sanitizer: Sendable {
    let parameterNames: [String]
    private let secrets: [String]

    init(url: URL) {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        let items = components?.queryItems ?? []
        parameterNames = items.map(\.name)
        var values = items.compactMap(\.value)
        values += [components?.user, components?.password].compactMap { $0 }
        // Xtream-style paths carry credentials: /live/<user>/<pass>/<id>.ts
        values += url.pathComponents.filter { $0 != "/" }
        var secrets = Set<String>()
        for value in values where value.count >= 3 {
            secrets.insert(value)
            if let decoded = value.removingPercentEncoding { secrets.insert(decoded) }
            if let encoded = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) { secrets.insert(encoded) }
        }
        // Common words would make excerpts unreadable without protecting anything.
        let harmless: Set<String> = ["get.php", "player_api.php", "xmltv.php", "m3u_plus", "m3u", "m3u8", "ts", "hls", "live", "movie", "series"]
        self.secrets = secrets.subtracting(harmless).sorted { $0.count > $1.count }
    }

    func scrub(_ text: String) -> String {
        var result = Redactor.scrub(text)
        for secret in secrets {
            result = result.replacingOccurrences(of: secret, with: "•••", options: .caseInsensitive)
        }
        return result
    }

    func excerpt(of data: Data, limit: Int) -> String? {
        guard let text = String(data: data.prefix(16 * 1024), encoding: .utf8)
            ?? String(data: data.prefix(16 * 1024), encoding: .isoLatin1) else { return nil }
        // Strip tags and collapse whitespace so an HTML error page reads as a sentence.
        let stripped = text
            .replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<style[\\s\\S]*?</style>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = String(scrub(stripped).unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        guard !clean.isEmpty else { return nil }
        return clean.count > limit ? String(clean.prefix(limit)) + "…" : clean
    }
}

enum MPEGTS {
    /// MPEG-TS packets are 188 bytes, each starting with the sync byte 0x47.
    static func looksLikeTransportStream(_ data: Data) -> Bool {
        guard data.count >= 188 * 3 else { return false }
        let start = data.startIndex
        return data[start] == 0x47 && data[start + 188] == 0x47 && data[start + 376] == 0x47
    }
}

/// Collects diagnostics for the import running in the current task.
/// The library installs one per import via `ImportDiagnosticsRecorder.$current`;
/// the downloader fills it in. Lock-protected: URLSession calls back on its
/// own queue.
final class ImportDiagnosticsRecorder: Sendable {
    @TaskLocal static var current: ImportDiagnosticsRecorder?

    private let state = OSAllocatedUnfairLock<ImportDiagnostics?>(initialState: nil)

    var diagnostics: ImportDiagnostics? { state.withLock { $0 } }

    func update(_ body: @Sendable (inout ImportDiagnostics?) -> Void) {
        state.withLock { body(&$0) }
    }
}
