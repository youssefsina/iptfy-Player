import Foundation

/// What a downloaded/opened `.m3u`/`.m3u8` document actually is.
enum PlaylistContentKind: Equatable, Sendable {
    /// An IPTV channel catalog (`#EXTINF` entries pointing at streams).
    case channelList
    /// An HLS master playlist (`#EXT-X-STREAM-INF`): one stream, several renditions.
    case hlsMaster
    /// An HLS media playlist (`#EXT-X-TARGETDURATION`): segments of one stream.
    case hlsMedia
    /// Nothing usable (empty file, HTML page, random text…).
    case unrecognized

    var isHLS: Bool { self == .hlsMaster || self == .hlsMedia }
}

struct M3UEntry: Equatable, Sendable {
    var name: String
    var streamURL: URL
    var tvgID: String?
    var tvgName: String?
    var logoURL: URL?
    var groupTitle: String?
    var channelNumber: Int?
}

struct M3USkippedEntry: Equatable, Sendable {
    enum Reason: String, Error, Sendable {
        case missingURL = "Entry has no stream URL"
        case invalidURL = "Invalid stream URL"
        case unsupportedScheme = "Unsupported URL scheme"
        case relativeURLWithoutBase = "Relative URL with no base location"
        case lineTooLong = "Line too long"
    }

    /// 1-based line number of the offending line.
    var line: Int
    var reason: Reason
}

struct M3UParseResult: Sendable {
    var kind: PlaylistContentKind
    var entries: [M3UEntry]
    var skipped: [M3USkippedEntry]
    var duplicateCount: Int
    /// From `#EXTM3U x-tvg-url="…"` / `url-tvg="…"`.
    var epgURLs: [URL]
    var hadHeader: Bool
}

/// Lenient, allocation-conscious M3U / M3U Plus parser.
///
/// Treats every byte as untrusted: nothing in a playlist is ever executed,
/// only known attributes are read, URL schemes are allow-listed, and a broken
/// entry is skipped (and counted) instead of failing the whole import.
struct M3UParser: Sendable {
    struct Options: Sendable {
        /// Base for resolving relative stream/logo URLs (the playlist's own URL).
        var baseURL: URL?
        /// `file:` stream URLs are only meaningful for local playlists.
        var allowFileURLs = false
        var maxLineLength = 64 * 1024
        var maxNameLength = 300

        init(baseURL: URL? = nil, allowFileURLs: Bool = false) {
            self.baseURL = baseURL
            self.allowFileURLs = allowFileURLs
        }
    }

    static let allowedStreamSchemes: Set<String> = [
        "http", "https", "rtmp", "rtmps", "rtmpe", "rtmpt", "rtsp", "rtsps",
        "rtp", "udp", "mms", "mmsh", "mmst", "srt",
    ]

    var options = Options()

    init(options: Options = Options()) { self.options = options }

    // MARK: - Classification

    /// Cheap check used before a full parse (and for remote URLs that turn
    /// out to be direct HLS streams).
    static func classify(_ text: String) -> PlaylistContentKind {
        var sawEXTINF = false
        var sawURL = false
        // A header alone (no entries) is classified unrecognized; the importer
        // reports it as an empty playlist.
        var linesSeen = 0
        for rawLine in Lines(text) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            linesSeen += 1
            // HTML/XML (e.g. a provider's login or error page served with 200).
            if linesSeen == 1, line.hasPrefix("<") { return .unrecognized }
            if line.hasPrefix("#EXT-X-STREAM-INF") { return .hlsMaster }
            if line.hasPrefix("#EXT-X-TARGETDURATION") || line.hasPrefix("#EXT-X-MEDIA-SEQUENCE") {
                return .hlsMedia
            }
            if line.hasPrefix("#EXTINF") { sawEXTINF = true }
            else if !line.hasPrefix("#"), startsWithScheme(line) { sawURL = true }
            // HLS tags always appear near the top; a catalog is decided early.
            if linesSeen > 200, sawEXTINF || sawURL { break }
        }
        if sawEXTINF || sawURL { return .channelList }
        return .unrecognized
    }

    /// `scheme://…` per RFC 3986 (letter, then letters/digits/+/-/.).
    private static func startsWithScheme(_ line: String) -> Bool {
        var sawLetter = false
        for (offset, byte) in line.utf8.enumerated() {
            if offset > 10 { return false }
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"): sawLetter = true
            case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "+"), UInt8(ascii: "-"), UInt8(ascii: "."):
                if !sawLetter { return false }
            case UInt8(ascii: ":"): return sawLetter && line.utf8.dropFirst(offset).starts(with: "://".utf8)
            default: return false
            }
        }
        return false
    }

    // MARK: - Parsing

    func parse(_ text: String) -> M3UParseResult {
        let kind = Self.classify(text)
        var result = M3UParseResult(
            kind: kind, entries: [], skipped: [], duplicateCount: 0, epgURLs: [], hadHeader: false
        )
        guard kind == .channelList else { return result }

        var pendingInfo: ExtInf?
        var pendingInfoLine = 0
        var pendingGroup: String?
        var seenURLs = Set<String>()
        var seenEPG = Set<String>()
        var lineNumber = 0

        for rawLine in Lines(text) {
            lineNumber += 1
            if rawLine.utf8.count > options.maxLineLength {
                result.skipped.append(.init(line: lineNumber, reason: .lineTooLong))
                pendingInfo = nil
                continue
            }
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("#") {
                if hasTag(line, "#EXTM3U") {
                    result.hadHeader = true
                    let attributes = AttributeScanner.scan(Substring(line.dropFirst(7))).attributes
                    for key in ["x-tvg-url", "url-tvg", "tvg-url"] {
                        guard let value = attributes[key] else { continue }
                        for part in value.split(separator: ",") {
                            let trimmed = part.trimmingCharacters(in: .whitespaces)
                            if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
                               scheme == "http" || scheme == "https", seenEPG.insert(url.absoluteString).inserted {
                                result.epgURLs.append(url)
                            }
                        }
                    }
                } else if hasTag(line, "#EXTINF:") {
                    if pendingInfo != nil {
                        // Previous #EXTINF never got a URL line.
                        result.skipped.append(.init(line: pendingInfoLine, reason: .missingURL))
                    }
                    pendingInfo = ExtInf.parse(Substring(line.dropFirst(8)))
                    pendingInfoLine = lineNumber
                } else if hasTag(line, "#EXTGRP:") {
                    let group = clean(String(line.dropFirst(8)))
                    pendingGroup = group.isEmpty ? nil : group
                }
                // Every other directive (#EXTVLCOPT, #KODIPROP, #EXT-X-…) is ignored.
                continue
            }

            // A URI line.
            let info = pendingInfo
            let infoLine = pendingInfo == nil ? lineNumber : pendingInfoLine
            pendingInfo = nil
            let group = pendingGroup
            pendingGroup = nil

            let resolved: URL
            switch resolveStreamURL(line) {
            case .success(let url): resolved = url
            case .failure(let reason):
                result.skipped.append(.init(line: infoLine, reason: reason))
                continue
            }

            guard seenURLs.insert(resolved.absoluteString).inserted else {
                result.duplicateCount += 1
                continue
            }

            result.entries.append(makeEntry(info: info, group: group, url: resolved))
        }

        if pendingInfo != nil {
            result.skipped.append(.init(line: pendingInfoLine, reason: .missingURL))
        }
        return result
    }

    // MARK: - Helpers

    private func hasTag(_ line: String, _ tag: String) -> Bool {
        line.utf8.count >= tag.utf8.count
            && line.prefix(tag.count).caseInsensitiveCompare(tag) == .orderedSame
    }

    private func makeEntry(info: ExtInf?, group: String?, url: URL) -> M3UEntry {
        let attributes = info?.attributes ?? [:]
        let tvgName = attributes["tvg-name"].map(clean).flatMap { $0.isEmpty ? nil : $0 }
        let tvgID = attributes["tvg-id"].map(clean).flatMap { $0.isEmpty ? nil : $0 }

        var name = info.map { clean($0.title) } ?? ""
        if name.isEmpty { name = tvgName ?? "" }
        if name.isEmpty { name = Self.fallbackName(for: url) }
        if name.count > options.maxNameLength { name = String(name.prefix(options.maxNameLength)) }

        var groupTitle = attributes["group-title"].map(clean) ?? group
        if groupTitle?.isEmpty == true { groupTitle = nil }
        if let g = groupTitle, g.count > options.maxNameLength { groupTitle = String(g.prefix(options.maxNameLength)) }

        let numberText = attributes["tvg-chno"] ?? attributes["channel-number"] ?? attributes["tvg-chn"]
        let number = numberText.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0 >= 0 ? $0 : nil }

        let logo = (attributes["tvg-logo"] ?? attributes["logo"]).flatMap(resolveLogoURL)

        return M3UEntry(
            name: name, streamURL: url, tvgID: tvgID, tvgName: tvgName,
            logoURL: logo, groupTitle: groupTitle, channelNumber: number
        )
    }

    static func fallbackName(for url: URL) -> String {
        let last = url.deletingPathExtension().lastPathComponent
        if !last.isEmpty, last != "/" { return last }
        return url.host(percentEncoded: false) ?? "Untitled channel"
    }

    /// Strips control characters (keeps letters/marks of every script,
    /// including Arabic) and collapses whitespace.
    private func clean(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        var lastWasSpace = true
        for scalar in text.unicodeScalars {
            if scalar.properties.generalCategory == .control || scalar.value == 0xFEFF { continue }
            if scalar.properties.isWhitespace {
                if !lastWasSpace { scalars.append(" ") }
                lastWasSpace = true
            } else {
                scalars.append(scalar)
                lastWasSpace = false
            }
        }
        var result = String(scalars)
        if result.hasSuffix(" ") { result.removeLast() }
        return result
    }

    private func makeURL(_ text: String) -> URL? {
        if let url = URL(string: text) { return url }
        // Tolerate spaces and other unescaped characters some providers emit.
        let allowed = CharacterSet.urlQueryAllowed.union(.urlPathAllowed).union(CharacterSet(charactersIn: "#%"))
        return text.addingPercentEncoding(withAllowedCharacters: allowed).flatMap(URL.init(string:))
    }

    private func resolveStreamURL(_ text: String) -> Result<URL, M3USkippedEntry.Reason> {
        guard let parsed = makeURL(text) else { return .failure(.invalidURL) }
        let url: URL
        if let scheme = parsed.scheme, !scheme.isEmpty, text.contains(":") {
            url = parsed
        } else {
            guard let base = options.baseURL,
                  let relative = URL(string: parsed.relativeString, relativeTo: base)?.absoluteURL else {
                return .failure(.relativeURLWithoutBase)
            }
            url = relative
        }
        guard let scheme = url.scheme?.lowercased() else { return .failure(.invalidURL) }
        if scheme == "file" {
            return options.allowFileURLs ? .success(url) : .failure(.unsupportedScheme)
        }
        guard Self.allowedStreamSchemes.contains(scheme) else { return .failure(.unsupportedScheme) }
        if scheme != "udp", scheme != "rtp", (url.host(percentEncoded: false) ?? "").isEmpty {
            return .failure(.invalidURL)
        }
        return .success(url)
    }

    private func resolveLogoURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let parsed = makeURL(trimmed) else { return nil }
        let url: URL
        if parsed.scheme != nil {
            url = parsed
        } else if let base = options.baseURL, !base.isFileURL,
                  let relative = URL(string: parsed.relativeString, relativeTo: base)?.absoluteURL {
            url = relative
        } else {
            return nil
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }
}

// MARK: - #EXTINF

/// Parsed `#EXTINF:<duration> key="value" …,<title>` payload.
struct ExtInf: Sendable {
    var duration: String
    var attributes: [String: String]
    var title: String

    static func parse(_ payload: Substring) -> ExtInf {
        // Duration runs until the first space or comma.
        var index = payload.startIndex
        while index < payload.endIndex, payload[index] != " ", payload[index] != "," { index = payload.index(after: index) }
        let duration = String(payload[payload.startIndex..<index])
        let scan = AttributeScanner.scan(payload[index...])
        return ExtInf(duration: duration, attributes: scan.attributes, title: scan.title ?? "")
    }
}

/// Scans `key="value" key2=value2 …[,title]`. Keys are lowercased. Commas
/// inside quotes are part of the value; the first unquoted comma starts the
/// title. Malformed input (missing quotes, stray text) degrades gracefully.
enum AttributeScanner {
    static func scan(_ text: Substring) -> (attributes: [String: String], title: String?) {
        let bytes = Array(text.utf8)
        var attributes: [String: String] = [:]
        var i = 0
        let n = bytes.count

        func string(_ start: Int, _ end: Int) -> String {
            String(decoding: bytes[start..<end], as: UTF8.self)
        }

        while i < n {
            // Skip whitespace.
            while i < n, bytes[i] == 0x20 || bytes[i] == 0x09 { i += 1 }
            guard i < n else { break }
            if bytes[i] == UInt8(ascii: ",") {
                return (attributes, string(i + 1, n).trimmingCharacters(in: .whitespaces))
            }
            // Key.
            let keyStart = i
            while i < n, bytes[i] != UInt8(ascii: "="), bytes[i] != 0x20, bytes[i] != UInt8(ascii: ",") { i += 1 }
            let key = string(keyStart, i).lowercased()
            guard i < n, bytes[i] == UInt8(ascii: "=") else { continue } // bare word: ignore
            i += 1
            // Value.
            guard i < n else { attributes[key] = ""; break }
            let quote = bytes[i]
            if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                i += 1
                let valueStart = i
                while i < n, bytes[i] != quote { i += 1 }
                if i < n {
                    attributes[key] = string(valueStart, i)
                    i += 1
                } else {
                    // Unterminated quote: value runs to the last comma, if any.
                    if let comma = bytes[valueStart..<n].lastIndex(of: UInt8(ascii: ",")) {
                        attributes[key] = string(valueStart, comma)
                        return (attributes, string(comma + 1, n).trimmingCharacters(in: .whitespaces))
                    }
                    attributes[key] = string(valueStart, n)
                }
            } else {
                let valueStart = i
                while i < n, bytes[i] != 0x20, bytes[i] != UInt8(ascii: ",") { i += 1 }
                attributes[key] = string(valueStart, i)
            }
        }
        return (attributes, nil)
    }
}

// MARK: - Line splitting

/// Iterates lines split on LF, CRLF or lone CR, working on UTF-8 bytes
/// (much faster than grapheme-based splitting on multi-MB playlists).
struct Lines: Sequence {
    let text: String
    init(_ text: String) { self.text = text }

    func makeIterator() -> AnyIterator<String> {
        var utf8 = Substring(text).utf8[...]
        // Skip a UTF-8 BOM if the decoder left one in.
        if utf8.starts(with: [0xEF, 0xBB, 0xBF]) { utf8 = utf8.dropFirst(3) }
        return AnyIterator {
            guard !utf8.isEmpty else { return nil }
            if let end = utf8.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let line = utf8[utf8.startIndex..<end]
                var next = utf8.index(after: end)
                if utf8[end] == 0x0D, next < utf8.endIndex, utf8[next] == 0x0A { next = utf8.index(after: next) }
                utf8 = utf8[next...]
                return String(Substring(line))
            }
            let line = utf8
            utf8 = utf8[utf8.endIndex...]
            return String(Substring(line))
        }
    }
}
