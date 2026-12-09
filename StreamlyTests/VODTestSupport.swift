import AppKit
import Foundation
import Testing
@testable import Streamly

/// Phase 3 fixtures: synthetic panels with movie details and series
/// seasons/episodes (example.com hosts, made-up credentials).
extension XtreamPanel {
    static func movieInfo(name: String = "Movie 1", duration: Int? = 5400, plot: String? = "A plot.", ext: String = "mkv") -> String {
        let durationField = duration.map { #","duration_secs":\#($0),"duration":"01:30:00""# } ?? ""
        let plotField = plot.map { #","plot":"\#($0)""# } ?? ""
        return #"{"info":{"name":"\#(name)","o_name":"Original \#(name)","genre":"Drama","director":"Jane Doe","cast":"A, B","releasedate":"2020-05-01","rating":"7.5","country":"France","movie_image":"https://img.example.com/p.jpg","backdrop_path":["https://img.example.com/b.jpg"]\#(durationField)\#(plotField)},"movie_data":{"stream_id":10000,"container_extension":"\#(ext)"}}"#
    }

    /// `seasons`: episodes per season number. Season 1 is listed out of order.
    static func seriesInfo(seasons: [Int: Int] = [1: 3, 2: 2], specials: Int = 1, startID: Int = 7000) -> String {
        var episodes: [String] = []
        var id = startID
        for (season, count) in seasons.sorted(by: { $0.key < $1.key }) {
            var list: [String] = []
            for number in 1...max(1, count) where count > 0 {
                list.append(#"{"id":"\#(id)","episode_num":\#(number),"title":"S\#(season)E\#(number)","container_extension":"mp4","season":\#(season),"info":{"duration_secs":2700,"plot":"Episode plot","movie_image":"https://img.example.com/e\#(id).jpg"}}"#)
                id += 1
            }
            if season == 1 { list.reverse() }
            episodes.append(#""\#(season)":[\#(list.joined(separator: ","))]"#)
        }
        if specials > 0 {
            var list: [String] = []
            for number in 1...specials {
                list.append(#"{"id":"\#(id)","episode_num":\#(number),"title":"Special \#(number)","container_extension":"mp4"}"#)
                id += 1
            }
            episodes.append(#""0":[\#(list.joined(separator: ","))]"#)
        }
        let metas = (Array(seasons.keys) + (specials > 0 ? [0] : [])).sorted().map { #"{"season_number":\#($0),"name":"Season \#($0)"}"# }
        return #"{"info":{"name":"Series 1","plot":"Series plot","cast":"C, D","genre":"Drama","cover":"https://img.example.com/s.jpg"},"seasons":[\#(metas.joined(separator: ","))],"episodes":{\#(episodes.joined(separator: ","))}}"#
    }

    func serveDetails(on downloader: MockDownloader, movieID: Int = 10000, seriesID: Int = 500,
                      movie: String = XtreamPanel.movieInfo(), series: String = XtreamPanel.seriesInfo()) {
        downloader.set(.text(movie), for: url("get_vod_info", [("vod_id", String(movieID))]))
        downloader.set(.text(series), for: url("get_series_info", [("series_id", String(seriesID))]))
    }
}

extension LibraryHarness {
    @discardableResult
    func addAccount(_ panel: XtreamPanel = XtreamPanel(), name: String = "Provider", liveCount: Int = 6,
                    movieCount: Int = 5, seriesCount: Int = 3) async throws -> UUID {
        panel.serve(on: downloader, liveCount: liveCount, movieCount: movieCount, seriesCount: seriesCount)
        let id = try library.addXtreamPlaylist(name: name, login: panel.login)
        await library.job(for: id)?.wait()
        return id
    }

    func item(_ playlistID: UUID, key: String) async throws -> CatalogItem {
        try #require(await library.catalogItem(playlistID: playlistID, key: key))
    }
}

/// Encoded PNG bytes for artwork tests.
enum TestImages {
    static func png(width: Int = 40, height: Int = 60) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }
}

/// Settings stored in a throwaway suite.
@MainActor
func makeTestSettings() -> AppSettings {
    let suite = "dev.streamly.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return AppSettings(defaults: defaults)
}

/// Suites that allocate a lot (50k–100k-item catalogs) or that assert on
/// memory-cache behavior. Run one after another so NSCache isn't evicted
/// by another suite's memory pressure mid-test.
@Suite(.serialized) enum MemoryHeavySuites {}
