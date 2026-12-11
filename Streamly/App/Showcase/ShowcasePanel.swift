#if DEBUG
import Foundation

/// In-process Xtream panel answering `player_api.php` for the synthetic
/// showcase account. Any other host or credential is refused, so this can
/// never reach the network or stand in for a real provider.
struct ShowcasePanel: PlaylistDownloading {
    func download(from url: URL, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws -> DownloadedPlaylist {
        guard url.host == ShowcaseCatalog.host, url.path.hasSuffix("player_api.php") else {
            throw PlaylistImportError.cannotConnect
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let body: Any
        if value("username") != ShowcaseCatalog.username || value("password") != ShowcaseCatalog.password {
            body = ["user_info": ["auth": 0]]
        } else {
            body = Self.response(action: value("action"), query: value)
        }
        let data = try JSONSerialization.data(withJSONObject: body)
        progress(DownloadProgress(receivedBytes: Int64(data.count), expectedBytes: Int64(data.count)))
        return DownloadedPlaylist(data: data, finalURL: url, mimeType: "application/json", textEncodingName: "utf-8", isMediaStream: false)
    }

    private static func response(action: String?, query: (String) -> String?) -> Any {
        typealias C = ShowcaseCatalog
        switch action {
        case nil:
            return [
                "user_info": ["username": C.username, "auth": 1, "status": "Active", "exp_date": "4102444800", "is_trial": "0",
                              "active_cons": "0", "created_at": "1700000000", "max_connections": "2",
                              "allowed_output_formats": ["m3u8", "ts"]],
                "server_info": ["url": C.host, "port": "80", "server_protocol": "http", "timezone": "UTC", "timestamp_now": 1_765_000_000],
            ]
        case "get_live_categories":
            return C.liveCategories.map { ["category_id": "\($0.0)", "category_name": $0.1, "parent_id": 0] }
        case "get_live_streams":
            return C.channels.enumerated().map { index, channel in
                ["num": index + 1, "name": channel.name, "stream_id": channel.id, "stream_icon": C.logoURL(channel: channel.id),
                 "epg_channel_id": "c\(channel.id)", "category_id": "\(channel.category)"] as [String: Any]
            }
        case "get_vod_categories":
            return C.vodCategories.map { ["category_id": "\($0.0)", "category_name": $0.1] }
        case "get_vod_streams":
            return C.movies.enumerated().map { index, movie in
                ["name": movie.title, "stream_id": movie.id, "stream_icon": C.posterURL(movie: movie.id), "rating": "\(movie.rating)",
                 "added": "\(C.added(index))", "category_id": "\(movie.category)", "container_extension": "mp4",
                 "year": "\(movie.year)"] as [String: Any]
            }
        case "get_series_categories":
            return C.seriesCategories.map { ["category_id": "\($0.0)", "category_name": $0.1] }
        case "get_series":
            return C.series.enumerated().map { index, series in
                ["name": series.title, "series_id": series.id, "cover": C.posterURL(series: series.id), "plot": series.plot,
                 "genre": series.genre, "releaseDate": "\(series.year)-03-01", "rating": "\(series.rating)",
                 "last_modified": "\(C.added(index * 2))", "category_id": "\(series.category)",
                 "backdrop_path": [C.backdropURL("s\(series.id)")]] as [String: Any]
            }
        case "get_vod_info":
            guard let id = query("vod_id").flatMap(Int.init), let movie = C.movies.first(where: { $0.id == id }) else { return [:] }
            return [
                "info": ["name": movie.title, "plot": movie.plot, "genre": movie.genre, "director": "Ada Marlow",
                         "cast": "Noor Haddad, Lucas Ferreira, Mira Holm, Theo Grant", "releasedate": "\(movie.year)-05-14",
                         "duration_secs": movie.minutes * 60, "duration": String(format: "%02d:%02d:00", movie.minutes / 60, movie.minutes % 60),
                         "country": "Synthetic", "rating": "\(movie.rating)", "movie_image": C.posterURL(movie: movie.id),
                         "backdrop_path": [C.backdropURL("m\(movie.id)")]] as [String: Any],
                "movie_data": ["stream_id": movie.id, "container_extension": "mp4", "name": movie.title] as [String: Any],
            ]
        case "get_series_info":
            guard let id = query("series_id").flatMap(Int.init), let series = C.series.first(where: { $0.id == id }) else { return [:] }
            let episodes = C.episodes(of: series)
            var bySeason: [String: [[String: Any]]] = [:]
            for episode in episodes {
                bySeason["\(episode.season)", default: []].append([
                    "id": "\(episode.id)", "episode_num": episode.number, "title": episode.title, "container_extension": "mp4", "season": episode.season,
                    "info": ["duration_secs": episode.minutes * 60, "plot": "Episode \(episode.number) of \(series.title). \(series.plot)",
                             "movie_image": C.stillURL(episode: episode.id), "air_date": "\(series.year + max(0, episode.season - 1))-04-\(String(format: "%02d", min(28, episode.number * 3)))"] as [String: Any],
                ])
            }
            var seasons: [[String: Any]] = series.seasons.indices.map { ["season_number": $0 + 1, "name": "Season \($0 + 1)"] }
            if series.specials > 0 { seasons.append(["season_number": 0, "name": "Specials"]) }
            return [
                "info": ["name": series.title, "plot": series.plot, "genre": series.genre, "cast": "Noor Haddad, Lucas Ferreira, Mira Holm",
                         "director": "Ada Marlow", "releaseDate": "\(series.year)-03-01", "rating": "\(series.rating)",
                         "cover": C.posterURL(series: series.id), "backdrop_path": [C.backdropURL("s\(series.id)")]] as [String: Any],
                "seasons": seasons,
                "episodes": bySeason,
            ]
        default:
            return [Any]()
        }
    }
}
#endif
