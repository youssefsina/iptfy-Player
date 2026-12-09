import Foundation

// Models for Xtream Codes–compatible provider APIs (`player_api.php`).
// There is no official specification; field names follow the widely
// implemented Xtream Codes / XUI.one responses. Every field is optional
// unless an item is useless without it (ids), and is decoded leniently.

// MARK: - Server & credentials

/// A provider server address, normalized: scheme, host, optional port and
/// optional base path ("http://line.example.com:8080/panel"). Never holds
/// credentials, a query or a script name.
struct XtreamServer: Equatable, Sendable, Codable {
    let baseURL: URL

    enum ParseError: Error, Equatable, Sendable, LocalizedError {
        case empty
        case invalid
        case unsupportedScheme
        case missingHost

        var errorDescription: String? {
            switch self {
            case .empty: "Enter the server address your provider gave you."
            case .invalid: "This isn't a valid server address."
            case .unsupportedScheme: "Only http:// and https:// server addresses are supported."
            case .missingHost: "The server address is missing a host name."
            }
        }
    }

    /// Result of parsing what the user typed or pasted.
    struct Parsed: Equatable, Sendable {
        var server: XtreamServer
        /// The text had no scheme; "http://" was assumed.
        var assumedHTTP: Bool
        /// Credentials found in a pasted get.php / player_api.php URL.
        var embeddedUsername: String?
        var embeddedPassword: String?
    }

    static let scriptNames: Set<String> = ["get.php", "player_api.php", "xmltv.php", "panel_api.php", "portal.php"]

    static func parse(_ text: String) -> Result<Parsed, ParseError> {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        var assumedHTTP = false
        if !trimmed.contains("://") {
            trimmed = "http://" + trimmed
            assumedHTTP = true
        }
        guard !trimmed.contains(where: \.isWhitespace), var components = URLComponents(string: trimmed) else {
            return .failure(.invalid)
        }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return .failure(.unsupportedScheme)
        }
        guard let host = components.host, !host.isEmpty else { return .failure(.missingHost) }
        if let port = components.port, !(1...65535).contains(port) { return .failure(.invalid) }

        let items = components.percentEncodedQueryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name.lowercased() == name }?.value.flatMap { $0.removingPercentEncoding ?? $0 }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let username = value("username") ?? components.user
        let password = value("password") ?? components.password

        var path = components.path
        // Drop a pasted script name and trailing slashes; keep a base path.
        if let last = path.split(separator: "/").last, scriptNames.contains(last.lowercased()) {
            path = String(path.dropLast(last.count))
        }
        while path.hasSuffix("/") { path.removeLast() }

        components.scheme = scheme
        components.host = host.lowercased()
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        components.path = path
        guard let url = components.url else { return .failure(.invalid) }
        return .success(Parsed(server: XtreamServer(baseURL: url), assumedHTTP: assumedHTTP,
                               embeddedUsername: username, embeddedPassword: password))
    }

    init(baseURL: URL) { self.baseURL = baseURL }

    var isSecure: Bool { baseURL.scheme?.lowercased() == "https" }

    /// "http://host:8080" — safe to display.
    var displayName: String {
        let base = Redactor.describe(baseURL)
        let path = baseURL.path()
        return path.isEmpty || path == "/" ? base : base + path
    }

    // MARK: URL building (secret-bearing: build only when needed, never log)

    /// Characters left unescaped in credentials; everything else (including
    /// "+", "&", "/", "#") is percent-encoded so PHP reads it literally.
    private static let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    private func url(path: String, query: [(String, String)] = []) -> URL {
        var text = baseURL.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        text += path
        if !query.isEmpty {
            text += "?" + query.map { "\(Self.encode($0.0))=\(Self.encode($0.1))" }.joined(separator: "&")
        }
        return URL(string: text)!
    }

    func apiURL(_ credentials: XtreamCredentials, action: String? = nil, parameters: [(String, String)] = []) -> URL {
        var query = [("username", credentials.username), ("password", credentials.password)]
        if let action { query.append(("action", action)) }
        query += parameters
        return url(path: "/player_api.php", query: query)
    }

    func xmltvURL(_ credentials: XtreamCredentials) -> URL {
        url(path: "/xmltv.php", query: [("username", credentials.username), ("password", credentials.password)])
    }

    private func streamURL(_ kind: String, _ credentials: XtreamCredentials, id: String, ext: String) -> URL {
        let safeExt = ext.filter { $0.isLetter || $0.isNumber }
        return url(path: "/\(kind)/\(Self.encode(credentials.username))/\(Self.encode(credentials.password))/\(Self.encode(id))" + (safeExt.isEmpty ? "" : ".\(safeExt)"))
    }

    func liveStreamURL(_ credentials: XtreamCredentials, streamID: Int, format: String) -> URL {
        streamURL("live", credentials, id: String(streamID), ext: format)
    }

    func movieStreamURL(_ credentials: XtreamCredentials, streamID: Int, containerExtension: String) -> URL {
        streamURL("movie", credentials, id: String(streamID), ext: containerExtension)
    }

    func episodeStreamURL(_ credentials: XtreamCredentials, episodeID: String, containerExtension: String) -> URL {
        streamURL("series", credentials, id: episodeID, ext: containerExtension)
    }
}

/// Username and password. Lives in memory and in the Keychain only.
struct XtreamCredentials: Equatable, Sendable, Codable {
    var username: String
    var password: String
}

extension XtreamCredentials: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "XtreamCredentials(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// What the Keychain item of an Xtream playlist holds (inside `PlaylistSecrets`).
struct XtreamLogin: Equatable, Sendable, Codable {
    var server: XtreamServer
    var credentials: XtreamCredentials
}

extension XtreamLogin: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "XtreamLogin(\(server.displayName), <redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

// MARK: - Account

/// `user_info` + `server_info` from `player_api.php` (no action).
struct XtreamAccount: Decodable, Equatable, Sendable {
    var username: String?
    /// `auth` == 1. Providers answer 200 with auth 0 for wrong credentials.
    var isAuthenticated: Bool
    /// "Active", "Expired", "Banned", "Disabled"… as reported.
    var status: String?
    var expiresAt: Date?
    var createdAt: Date?
    var isTrial: Bool?
    var activeConnections: Int?
    var maxConnections: Int?
    var allowedOutputFormats: [String]
    /// Provider message (e.g. "Welcome"), shown as-is.
    var message: String?
    var serverURL: String?
    var serverPort: Int?
    var serverHTTPSPort: Int?
    var serverProtocol: String?
    var timezone: String?
    var serverTime: Date?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let user = root.nested("user_info") else {
            // Some panels answer wrong credentials with `"user_info": []`.
            guard root.contains(AnyCodingKey("user_info")) else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no user_info"))
            }
            self = XtreamAccount(isAuthenticated: false, status: nil)
            return
        }
        username = user.string("username")
        isAuthenticated = user.int("auth") == 1
        status = user.string("status")
        expiresAt = user.date("exp_date")
        createdAt = user.date("created_at")
        isTrial = user.bool("is_trial")
        activeConnections = user.int("active_cons")
        maxConnections = user.int("max_connections")
        allowedOutputFormats = user.strings("allowed_output_formats")
        message = user.string("message")
        let server = root.nested("server_info")
        serverURL = server?.string("url")
        serverPort = server?.int("port")
        serverHTTPSPort = server?.int("https_port")
        serverProtocol = server?.string("server_protocol")
        timezone = server?.string("timezone")
        serverTime = server?.date("timestamp_now")
    }

    init(username: String? = nil, isAuthenticated: Bool, status: String? = "Active", expiresAt: Date? = nil,
         createdAt: Date? = nil, isTrial: Bool? = nil, activeConnections: Int? = nil, maxConnections: Int? = nil,
         allowedOutputFormats: [String] = [], message: String? = nil) {
        self.username = username
        self.isAuthenticated = isAuthenticated
        self.status = status
        self.expiresAt = expiresAt
        self.createdAt = createdAt
        self.isTrial = isTrial
        self.activeConnections = activeConnections
        self.maxConnections = maxConnections
        self.allowedOutputFormats = allowedOutputFormats
        self.message = message
    }

    var isStatusActive: Bool { (status ?? "Active").caseInsensitiveCompare("Active") == .orderedSame }

    func isExpired(now: Date) -> Bool {
        if status?.caseInsensitiveCompare("Expired") == .orderedSame { return true }
        if let expiresAt { return expiresAt < now }
        return false
    }

    /// "ts" when allowed (or nothing is listed), else "m3u8".
    var preferredLiveFormat: String {
        let formats = allowedOutputFormats.map { $0.lowercased() }
        if formats.isEmpty || formats.contains("ts") { return "ts" }
        if formats.contains("m3u8") { return "m3u8" }
        return formats.first ?? "ts"
    }
}

// MARK: - Catalog

struct XtreamCategory: Decodable, Equatable, Sendable {
    var id: String
    var name: String
    var parentID: Int?

    init(id: String, name: String, parentID: Int? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let id = c.string("category_id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "category without id"))
        }
        self.id = id
        name = ProviderText.clean(c.string("category_name")) ?? "Category \(id)"
        parentID = c.int("parent_id")
    }
}

struct XtreamLiveChannel: Decodable, Equatable, Sendable {
    var streamID: Int
    var name: String
    var number: Int?
    var iconURL: String?
    var epgChannelID: String?
    var categoryID: String?
    var hasArchive: Bool?
    var archiveDays: Int?
    var addedAt: Date?

    init(streamID: Int, name: String, number: Int? = nil, iconURL: String? = nil, epgChannelID: String? = nil, categoryID: String? = nil) {
        self.streamID = streamID
        self.name = name
        self.number = number
        self.iconURL = iconURL
        self.epgChannelID = epgChannelID
        self.categoryID = categoryID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let id = c.int("stream_id"), id >= 0 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "stream without id"))
        }
        streamID = id
        name = ProviderText.clean(c.string("name", "title")) ?? "Channel \(id)"
        number = c.int("num").flatMap { $0 > 0 ? $0 : nil }
        iconURL = Lenient.webURL(c.string("stream_icon"))
        epgChannelID = c.string("epg_channel_id")
        categoryID = c.string("category_id") ?? c.strings("category_ids").first
        hasArchive = c.bool("tv_archive")
        archiveDays = c.int("tv_archive_duration")
        addedAt = c.date("added")
    }
}

struct XtreamMovie: Decodable, Equatable, Sendable {
    var streamID: Int
    var name: String
    var posterURL: String?
    var rating: Double?
    var year: Int?
    var addedAt: Date?
    var categoryID: String?
    var containerExtension: String?

    init(streamID: Int, name: String, categoryID: String? = nil, containerExtension: String? = "mp4") {
        self.streamID = streamID
        self.name = name
        self.categoryID = categoryID
        self.containerExtension = containerExtension
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let id = c.int("stream_id"), id >= 0 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "movie without id"))
        }
        streamID = id
        name = ProviderText.clean(c.string("name", "title")) ?? "Movie \(id)"
        posterURL = Lenient.webURL(c.string("stream_icon", "cover"))
        rating = c.double("rating").flatMap { $0 > 0 ? $0 : nil } ?? c.double("rating_5based").flatMap { $0 > 0 ? $0 * 2 : nil }
        year = c.int("year").flatMap { (1870...2200).contains($0) ? $0 : nil } ?? Lenient.year(c.string("releaseDate", "release_date"))
        addedAt = c.date("added")
        categoryID = c.string("category_id") ?? c.strings("category_ids").first
        containerExtension = c.string("container_extension")
    }
}

struct XtreamSeries: Decodable, Equatable, Sendable {
    var seriesID: Int
    var name: String
    var coverURL: String?
    var backdropURL: String?
    var plot: String?
    var cast: String?
    var director: String?
    var genre: String?
    var releaseDate: String?
    var year: Int?
    var rating: Double?
    var lastModified: Date?
    var categoryID: String?

    init(seriesID: Int, name: String, categoryID: String? = nil) {
        self.seriesID = seriesID
        self.name = name
        self.categoryID = categoryID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let id = c.int("series_id"), id >= 0 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "series without id"))
        }
        seriesID = id
        name = ProviderText.clean(c.string("name", "title")) ?? "Series \(id)"
        coverURL = Lenient.webURL(c.string("cover"))
        backdropURL = Lenient.webURL(c.strings("backdrop_path").first)
        plot = ProviderText.clean(c.string("plot", "description"), limit: 4000)
        cast = ProviderText.clean(c.string("cast"), limit: 1000)
        director = ProviderText.clean(c.string("director"), limit: 500)
        genre = ProviderText.clean(c.string("genre"), limit: 200)
        releaseDate = c.string("releaseDate", "release_date")
        year = c.int("year").flatMap { (1870...2200).contains($0) ? $0 : nil } ?? Lenient.year(releaseDate)
        rating = c.double("rating").flatMap { $0 > 0 ? $0 : nil } ?? c.double("rating_5based").flatMap { $0 > 0 ? $0 * 2 : nil }
        lastModified = c.date("last_modified")
        categoryID = c.string("category_id") ?? c.strings("category_ids").first
    }
}

// MARK: - On-demand details

/// `get_vod_info`: full metadata of one movie.
struct XtreamMovieInfo: Decodable, Equatable, Sendable {
    var streamID: Int?
    var name: String?
    var plot: String?
    var cast: String?
    var director: String?
    var genre: String?
    var releaseDate: String?
    var year: Int?
    var durationSeconds: Int?
    var rating: Double?
    var posterURL: String?
    var backdropURL: String?
    var trailer: String?
    var containerExtension: String?
    /// Original-language title when the provider gives one ("o_name").
    var originalName: String?
    var country: String?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let info = root.nested("info")
        let data = root.nested("movie_data")
        guard info != nil || data != nil else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no movie info"))
        }
        streamID = data?.int("stream_id")
        name = ProviderText.clean(info?.string("name", "title") ?? data?.string("name"))
        plot = ProviderText.clean(info?.string("plot", "description"), limit: 4000)
        cast = ProviderText.clean(info?.string("cast", "actors"), limit: 1000)
        director = ProviderText.clean(info?.string("director"), limit: 500)
        genre = ProviderText.clean(info?.string("genre"), limit: 200)
        releaseDate = info?.string("releasedate", "releaseDate", "release_date")
        year = Lenient.year(releaseDate)
        durationSeconds = info?.int("duration_secs") ?? info?.string("duration").flatMap(Self.parseDuration)
        rating = info?.double("rating").flatMap { $0 > 0 ? $0 : nil }
        posterURL = Lenient.webURL(info?.string("movie_image", "cover_big"))
        backdropURL = Lenient.webURL(info?.strings("backdrop_path").first)
        trailer = info?.string("youtube_trailer")
        containerExtension = data?.string("container_extension")
        originalName = ProviderText.clean(info?.string("o_name", "original_name"), limit: 300)
        country = ProviderText.clean(info?.string("country"), limit: 200)
    }

    /// "01:52:30" → seconds.
    static func parseDuration(_ text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
}

struct XtreamEpisode: Decodable, Equatable, Sendable {
    /// Opaque id used in the stream URL.
    var id: String
    var episodeNumber: Int?
    var season: Int?
    var title: String
    var containerExtension: String?
    var plot: String?
    var durationSeconds: Int?
    var imageURL: String?
    var rating: Double?
    var releaseDate: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let id = c.string("id", "stream_id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "episode without id"))
        }
        self.id = id
        episodeNumber = c.int("episode_num")
        season = c.int("season")
        title = ProviderText.clean(c.string("title", "name")) ?? "Episode \(episodeNumber.map(String.init) ?? id)"
        containerExtension = c.string("container_extension")
        let info = c.nested("info")
        plot = ProviderText.clean(info?.string("plot"), limit: 4000)
        durationSeconds = info?.int("duration_secs") ?? info?.string("duration").flatMap(XtreamMovieInfo.parseDuration)
        imageURL = Lenient.webURL(info?.string("movie_image"))
        rating = info?.double("rating").flatMap { $0 > 0 ? $0 : nil }
        releaseDate = info?.string("releasedate", "air_date")
    }
}

struct XtreamSeason: Equatable, Sendable {
    var number: Int
    var name: String?
    var overview: String?
    var coverURL: String?
    var airDate: String?
    var episodes: [XtreamEpisode]
}

/// `get_series_info`: seasons and episodes of one series.
struct XtreamSeriesInfo: Decodable, Equatable, Sendable {
    var name: String?
    var plot: String?
    var cast: String?
    var genre: String?
    var coverURL: String?
    var seasons: [XtreamSeason]

    private struct SeasonMeta: Decodable {
        var number: Int?
        var name: String?
        var overview: String?
        var cover: String?
        var airDate: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: AnyCodingKey.self)
            number = c.int("season_number")
            name = ProviderText.clean(c.string("name"))
            overview = ProviderText.clean(c.string("overview"), limit: 4000)
            cover = Lenient.webURL(c.string("cover", "cover_big"))
            airDate = c.string("air_date")
        }
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: AnyCodingKey.self)
        let info = root.nested("info")
        name = ProviderText.clean(info?.string("name"))
        plot = ProviderText.clean(info?.string("plot"), limit: 4000)
        cast = ProviderText.clean(info?.string("cast"), limit: 1000)
        genre = ProviderText.clean(info?.string("genre"), limit: 200)
        coverURL = Lenient.webURL(info?.string("cover"))

        let metas = (try? root.decodeIfPresent(LossyList<SeasonMeta>.self, forKey: AnyCodingKey("seasons")))?.elements ?? []
        // "episodes" is usually {"1": [...], "2": [...]} but some panels send [[...], [...]].
        var bySeason: [Int: [XtreamEpisode]] = [:]
        if let keyed = root.nested("episodes") {
            for key in keyed.allKeys {
                let list = (try? keyed.decode(LossyList<XtreamEpisode>.self, forKey: key))?.elements ?? []
                let number = Int(key.stringValue) ?? list.first?.season ?? 0
                bySeason[number, default: []] += list
            }
        } else if let nested = try? root.decodeIfPresent([LossyList<XtreamEpisode>].self, forKey: AnyCodingKey("episodes")) {
            for (index, list) in nested.enumerated() {
                let number = list.elements.first?.season ?? index + 1
                bySeason[number, default: []] += list.elements
            }
        }
        guard info != nil || !bySeason.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no series info"))
        }
        var seasons: [XtreamSeason] = []
        for number in Set(bySeason.keys).union(metas.compactMap(\.number)).sorted() {
            let meta = metas.first { $0.number == number }
            let episodes = (bySeason[number] ?? []).sorted { ($0.episodeNumber ?? .max) < ($1.episodeNumber ?? .max) }
            guard !episodes.isEmpty || meta != nil else { continue }
            seasons.append(XtreamSeason(number: number, name: meta?.name, overview: meta?.overview,
                                        coverURL: meta?.cover, airDate: meta?.airDate, episodes: episodes))
        }
        self.seasons = seasons
    }
}

/// One programme from `get_short_epg` (titles are base64 on most panels).
struct XtreamEPGEntry: Decodable, Equatable, Sendable {
    var title: String
    var description: String?
    var start: Date?
    var end: Date?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        guard let title = Lenient.base64Text(c.string("title")) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "programme without title"))
        }
        self.title = ProviderText.clean(title) ?? title
        description = ProviderText.clean(Lenient.base64Text(c.string("description")), limit: 2000)
        start = c.date("start_timestamp") ?? c.date("start")
        end = c.date("stop_timestamp") ?? c.date("end")
    }
}

struct XtreamShortEPG: Decodable, Sendable {
    var listings: [XtreamEPGEntry]
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        listings = (try? c.decodeIfPresent(LossyList<XtreamEPGEntry>.self, forKey: AnyCodingKey("epg_listings")))?.elements ?? []
    }
}

/// Provider text is untrusted: strip control characters and bound its length.
enum ProviderText {
    static func clean(_ text: String?, limit: Int = 300) -> String? {
        guard let text else { return nil }
        let scalars = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || $0 == "\n" }
        var result = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        if result.count > limit { result = String(result.prefix(limit)) }
        return result.isEmpty ? nil : result
    }
}
