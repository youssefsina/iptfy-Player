import Foundation

/// A guide download for one playlist. `urls` are secret-bearing (Xtream
/// `xmltv.php` carries the credentials, M3U `url-tvg` links may too): kept in
/// memory only, never logged, cached or shown.
struct EPGRequest: Sendable {
    var playlistID: UUID
    var urls: [URL]
    var filter: XMLTVParser.Filter
}

enum EPGError: Error, Equatable, LocalizedError {
    case download(PlaylistImportError)
    case notXMLTV
    case damaged

    var errorDescription: String? {
        switch self {
        case .download(let error): error.errorDescription ?? "The TV guide couldn't be downloaded."
        case .notXMLTV: "The provider's guide address didn't return a TV guide (XMLTV)."
        case .damaged: "The TV guide file is damaged or incomplete."
        }
    }
}

protocol EPGLoading: Sendable {
    func load(_ request: EPGRequest) async throws -> EPGGuide
}

/// Downloads (gzip-aware), validates and parses XMLTV off the main actor.
/// Several sources are merged; the load fails only if every source fails.
final class EPGLoader: EPGLoading {
    private let transport: PlaylistDownloading
    private let now: @Sendable () -> Date

    init(transport: PlaylistDownloading, now: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.now = now
    }

    @concurrent
    func load(_ request: EPGRequest) async throws -> EPGGuide {
        var merged: EPGGuide?
        var firstError: Error?
        for url in request.urls {
            try Task.checkCancellation()
            do {
                let guide = try await loadOne(url, filter: request.filter)
                if merged == nil { merged = guide } else { merged?.merge(guide) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                firstError = firstError ?? error
            }
        }
        if let merged { return merged }
        throw firstError ?? EPGError.notXMLTV
    }

    private func loadOne(_ url: URL, filter: XMLTVParser.Filter) async throws -> EPGGuide {
        let downloaded: DownloadedPlaylist
        do {
            downloaded = try await transport.download(from: url) { _ in }
        } catch let error as PlaylistImportError {
            throw EPGError.download(error)
        }
        guard !downloaded.isMediaStream else { throw EPGError.notXMLTV }
        var data = downloaded.data
        if Gzip.isCompressed(data) {
            guard let inflated = try? Gzip.decompress(data) else { throw EPGError.damaged }
            data = inflated
        }
        do {
            return try XMLTVParser.parse(data, filter: filter, fetchedAt: now())
        } catch XMLTVParser.ParseError.notXMLTV {
            throw EPGError.notXMLTV
        } catch {
            throw EPGError.damaged
        }
    }
}

/// On-disk guide cache, one binary property list per playlist. Holds only
/// programme data and channel ids/names: no URLs, no credentials.
struct EPGCache: Sendable {
    let directory: URL

    static var standard: EPGCache {
        EPGCache(directory: URL.cachesDirectory.appending(path: "EPG", directoryHint: .isDirectory))
    }

    private func file(_ playlistID: UUID) -> URL { directory.appending(path: "\(playlistID.uuidString).plist") }

    @concurrent
    func read(_ playlistID: UUID) async -> EPGGuide? {
        guard let data = try? Data(contentsOf: file(playlistID)),
              let guide = try? PropertyListDecoder().decode(EPGGuide.self, from: data),
              guide.version == EPGGuide.formatVersion else { return nil }
        return guide
    }

    @concurrent
    func write(_ guide: EPGGuide, for playlistID: UUID) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(guide) else { return }
        try? data.write(to: file(playlistID), options: .atomic)
    }

    func remove(_ playlistID: UUID) {
        try? FileManager.default.removeItem(at: file(playlistID))
    }

    func size() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}
