import Foundation
import SwiftData

/// Decides whether an M3U entry is a movie. Conservative on purpose: only
/// the Xtream-style VOD address shape `/movie/<user>/<pass>/<id>.<ext>` with
/// a video-file extension counts. Names, groups and keywords are never used
/// (a channel called "Movies 24" stays a channel), and anything uncertain
/// keeps the existing channel behavior. Series episodes stay channels: M3U
/// files don't carry reliable season/episode structure.
enum M3UContentClassifier {
    enum Kind: Equatable, Sendable {
        case channel
        case movie(id: Int, containerExtension: String)
    }

    static let movieExtensions: Set<String> = ["mp4", "mkv", "avi", "mov", "m4v", "wmv", "webm", "mpg", "mpeg", "flv", "3gp"]

    nonisolated static func classify(_ url: URL) -> Kind {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return .channel }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 4, parts[parts.count - 4].lowercased() == "movie" else { return .channel }
        let file = parts[parts.count - 1]
        guard let dot = file.lastIndex(of: ".") else { return .channel }
        let idText = file[..<dot]
        let ext = file[file.index(after: dot)...].lowercased()
        guard movieExtensions.contains(ext), !idText.isEmpty, idText.count <= 12, idText.allSatisfy(\.isASCII),
              let id = Int(idText), id >= 0 else { return .channel }
        return .movie(id: id, containerExtension: ext)
    }
}

struct M3UMovieWriteResult: Sendable, Equatable {
    var movieCount = 0
    var categoryCount = 0
}

extension PlaylistDatabase {
    /// Writes movies classified from an M3U playlist as generation
    /// `generation` (URLs sealed like channel URLs; groups become categories).
    @concurrent
    func writeM3UMovies(_ movies: [(entry: M3UEntry, id: Int, ext: String)], playlistID: UUID, generation: Int,
                        cipher: StreamURLCipher) async throws -> M3UMovieWriteResult {
        var seen = Set<Int>()
        let unique = movies.filter { seen.insert($0.id).inserted }
        var categoryOrder: [String: (index: Int, count: Int)] = [:]
        var start = 0
        while start < unique.count {
            try Task.checkCancellation()
            let end = min(start + chunkSize, unique.count)
            let context = ModelContext(container)
            context.autosaveEnabled = false
            for index in start..<end {
                let (entry, id, ext) = unique[index]
                let group = entry.groupTitle ?? ""
                if var existing = categoryOrder[group] {
                    existing.count += 1
                    categoryOrder[group] = existing
                } else {
                    categoryOrder[group] = (categoryOrder.count, 1)
                }
                let movie = Movie(playlistID: playlistID, generation: generation, streamID: id, name: entry.name,
                                  searchText: SearchNormalizer.fold(entry.name), categoryID: group,
                                  posterURLString: entry.logoURL?.absoluteString, rating: nil, year: nil,
                                  addedAt: nil, containerExtension: ext, sortIndex: index)
                movie.encryptedStreamURL = try cipher.seal(entry.streamURL)
                context.insert(movie)
            }
            try context.save()
            start = end
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for (name, info) in categoryOrder {
            context.insert(ContentCategory(playlistID: playlistID, generation: generation, kind: .movie, categoryID: name,
                                           name: name.isEmpty ? "Uncategorized" : name, sortIndex: info.index, itemCount: info.count))
        }
        try context.save()
        return M3UMovieWriteResult(movieCount: unique.count, categoryCount: categoryOrder.count)
    }
}
