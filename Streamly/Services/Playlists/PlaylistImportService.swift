import Foundation

/// Where playlist content comes from. Carries secrets in memory only.
enum PlaylistSource: Sendable {
    case remote(URL)
    /// A file URL the user picked or dropped (security-scoped if needed).
    case localFile(URL)
    /// In-memory text, used by UI tests and the playlist self-test.
    case text(String, baseURL: URL?)
    /// An Xtream Codes–compatible account (credentials in memory only).
    case xtream(XtreamLogin)
}

enum ImportPhase: Equatable, Sendable {
    case connecting
    case authenticating
    /// Downloading a catalog ("Live TV", "Movies & Series").
    case fetching(String)
    case downloading(DownloadProgress)
    case reading
    case parsing
    case saving(done: Int, total: Int)
    case finishing

    var label: String {
        switch self {
        case .connecting: "Connecting…"
        case .authenticating: "Signing in…"
        case .fetching(let what): "Downloading \(what)…"
        case .downloading(let p):
            "Downloading… \(ByteCountFormatter.string(fromByteCount: p.receivedBytes, countStyle: .file))"
        case .reading: "Reading file…"
        case .parsing: "Parsing channels…"
        case .saving(let done, let total): "Saving \(done.formatted()) of \(total.formatted()) channels…"
        case .finishing: "Finishing…"
        }
    }

    /// 0…1 when known.
    var fraction: Double? {
        switch self {
        case .downloading(let p): p.fraction.map { $0 * 0.4 }
        case .parsing: 0.45
        case .authenticating: 0.05
        case .fetching: 0.2
        case .saving(let done, let total): total > 0 ? 0.5 + 0.5 * Double(done) / Double(total) : nil
        case .finishing: 1
        default: nil
        }
    }
}

struct ImportSummary: Equatable, Sendable {
    var channelCount: Int
    var groupCount: Int
    var skippedCount: Int
    var duplicateCount: Int
    /// The source was a single direct stream (HLS manifest / media URL).
    var isDirectStream: Bool
    var epgURLs: [URL]
    var parseDuration: Duration
    var totalDuration: Duration
    /// Set for Xtream accounts.
    var xtream: XtreamSyncResult? = nil
    /// Movies classified from an M3U playlist (`M3UContentClassifier`).
    var m3uMovieCount = 0
    var m3uMovieCategoryCount = 0

    var description: String {
        if isDirectStream { return "Direct stream detected — added as a single channel." }
        if let xtream {
            var parts = ["\(channelCount.formatted()) live channels"]
            if xtream.capabilities.movies { parts.append("\(xtream.movieCount.formatted()) movies") }
            if xtream.capabilities.series { parts.append("\(xtream.seriesCount.formatted()) series") }
            if duplicateCount > 0 { parts.append("\(duplicateCount.formatted()) duplicates removed") }
            if skippedCount > 0 { parts.append("\(skippedCount.formatted()) malformed entries skipped") }
            return parts.joined(separator: " · ")
        }
        var parts = ["\(channelCount.formatted()) channels", "\(groupCount.formatted()) groups"]
        if m3uMovieCount > 0 { parts.append("\(m3uMovieCount.formatted()) movies") }
        if duplicateCount > 0 { parts.append("\(duplicateCount.formatted()) duplicates removed") }
        if skippedCount > 0 { parts.append("\(skippedCount.formatted()) invalid entries skipped") }
        return parts.joined(separator: " · ")
    }
}

protocol PlaylistImporting: Sendable {
    func importPlaylist(
        from source: PlaylistSource,
        playlistID: UUID,
        playlistName: String,
        generation: Int,
        cipher: StreamURLCipher,
        progress: @escaping @Sendable (ImportPhase) -> Void
    ) async throws -> ImportSummary
}

/// Fetch → decode → classify → parse → persist. Runs entirely off the main
/// actor; cancellation propagates through every step.
struct PlaylistImportService: PlaylistImporting {
    let downloader: PlaylistDownloading
    let database: PlaylistDatabase
    let xtream: XtreamSyncing

    init(downloader: PlaylistDownloading, database: PlaylistDatabase, xtream: XtreamSyncing? = nil) {
        self.downloader = downloader
        self.database = database
        self.xtream = xtream ?? XtreamSyncService(
            makeClient: { XtreamAPIClient(login: $0, transport: downloader) }, database: database
        )
    }

    static let playlistExtensions: Set<String> = ["m3u", "m3u8"]

    @concurrent
    func importPlaylist(
        from source: PlaylistSource,
        playlistID: UUID,
        playlistName: String,
        generation: Int,
        cipher: StreamURLCipher,
        progress: @escaping @Sendable (ImportPhase) -> Void
    ) async throws -> ImportSummary {
        if case .xtream(let login) = source {
            return try await xtream.sync(login, playlistID: playlistID, generation: generation, progress: progress)
        }
        let clock = ContinuousClock()
        let started = clock.now

        let text: String
        let baseURL: URL?
        let isLocal: Bool
        var directStreamURL: URL?

        switch source {
        case .remote(let url):
            progress(.connecting)
            let downloaded = try await downloader.download(from: url) { progress(.downloading($0)) }
            if downloaded.isMediaStream {
                directStreamURL = url
                text = ""
            } else {
                guard let decoded = PlaylistTextDecoder.decode(downloaded.data, declaredEncoding: downloaded.textEncodingName) else {
                    throw PlaylistImportError.unreadableText
                }
                text = decoded
            }
            baseURL = downloaded.finalURL
            isLocal = false
        case .localFile(let url):
            progress(.reading)
            text = try Self.readLocalFile(url)
            baseURL = url.deletingLastPathComponent()
            isLocal = true
        case .text(let value, let base):
            text = value
            baseURL = base
            isLocal = base?.isFileURL ?? false
        case .xtream:
            preconditionFailure("handled above")
        }
        try Task.checkCancellation()

        progress(.parsing)
        let parseStart = clock.now
        var entries: [M3UEntry]
        var skipped = 0
        var duplicates = 0
        var epgURLs: [URL] = []

        if let directStreamURL {
            entries = [M3UEntry(name: playlistName, streamURL: directStreamURL)]
        } else {
            let kind = M3UParser.classify(text)
            switch kind {
            case .hlsMaster, .hlsMedia:
                // A single HLS stream, not a catalog: one channel that plays it.
                guard case .remote(let url) = source else {
                    throw PlaylistImportError.notAPlaylist
                }
                entries = [M3UEntry(name: playlistName, streamURL: url)]
                directStreamURL = url
            case .unrecognized:
                // Only comments/directives (e.g. a bare "#EXTM3U") → empty.
                let hasContent = Lines(text).contains { line in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    return !trimmed.isEmpty && !trimmed.hasPrefix("#")
                }
                throw hasContent ? PlaylistImportError.notAPlaylist : PlaylistImportError.emptyPlaylist
            case .channelList:
                let parser = M3UParser(options: .init(baseURL: baseURL, allowFileURLs: isLocal))
                let result = parser.parse(text)
                entries = result.entries
                skipped = result.skipped.count
                duplicates = result.duplicateCount
                epgURLs = result.epgURLs
                if entries.isEmpty {
                    if skipped == 0 && duplicates == 0 { throw PlaylistImportError.emptyPlaylist }
                    throw PlaylistImportError.noChannels(skipped: skipped)
                }
            }
        }
        let parseDuration = clock.now - parseStart
        try Task.checkCancellation()

        // Movies with an unambiguous VOD address go to the Movies catalog.
        var movies: [(entry: M3UEntry, id: Int, ext: String)] = []
        if directStreamURL == nil {
            var channels: [M3UEntry] = []
            channels.reserveCapacity(entries.count)
            for entry in entries {
                if case .movie(let id, let ext) = M3UContentClassifier.classify(entry.streamURL) {
                    movies.append((entry, id, ext))
                } else {
                    channels.append(entry)
                }
            }
            entries = channels
        }

        progress(.saving(done: 0, total: entries.count + movies.count))
        let written: ChannelWriteResult
        do {
            written = try await database.writeChannels(
                entries, playlistID: playlistID, generation: generation, cipher: cipher
            ) { done, total in progress(.saving(done: done, total: total)) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw PlaylistImportError.persistence
        }
        var movieResult = M3UMovieWriteResult()
        if !movies.isEmpty {
            do {
                movieResult = try await database.writeM3UMovies(movies, playlistID: playlistID, generation: generation, cipher: cipher)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw PlaylistImportError.persistence
            }
        }
        progress(.finishing)

        return ImportSummary(
            channelCount: written.channelCount,
            groupCount: written.groupCount,
            skippedCount: skipped,
            duplicateCount: duplicates,
            isDirectStream: directStreamURL != nil,
            epgURLs: epgURLs,
            parseDuration: parseDuration,
            totalDuration: clock.now - started,
            m3uMovieCount: movieResult.movieCount,
            m3uMovieCategoryCount: movieResult.categoryCount
        )
    }

    static func readLocalFile(_ url: URL) throws -> String {
        guard url.isFileURL else { throw PlaylistImportError.invalidURL }
        guard playlistExtensions.contains(url.pathExtension.lowercased()) else {
            throw PlaylistImportError.unsupportedFileType
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if Int64(size) > URLSessionPlaylistDownloader.maximumSize { throw PlaylistImportError.tooLarge }
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch let error as PlaylistImportError {
            throw error
        } catch let error as CocoaError {
            switch error.code {
            case .fileReadNoSuchFile, .fileNoSuchFile: throw PlaylistImportError.fileNotFound
            case .fileReadNoPermission: throw PlaylistImportError.fileAccessDenied
            default: throw PlaylistImportError.fileAccessDenied
            }
        }
        guard let text = PlaylistTextDecoder.decode(data) else { throw PlaylistImportError.unreadableText }
        return text
    }
}

extension M3UEntry {
    init(name: String, streamURL: URL) {
        self.init(name: name, streamURL: streamURL, tvgID: nil, tvgName: nil, logoURL: nil, groupTitle: nil, channelNumber: nil)
    }
}
