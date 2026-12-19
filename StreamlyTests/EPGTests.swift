import Foundation
import os
import Testing
@testable import Streamly

/// Synthetic XMLTV: three channels, programmes in several UTC offsets.
private let sampleXMLTV = """
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE tv SYSTEM "xmltv.dtd">
<tv generator-info-name="synthetic">
  <channel id="News.example"><display-name>Example News</display-name><display-name>News HD</display-name></channel>
  <channel id="sport.example"><display-name>Example Sport</display-name></channel>
  <channel id="other.example"><display-name>Unrelated Channel</display-name></channel>
  <programme start="20261211180000 +0000" stop="20261211190000 +0000" channel="News.example">
    <title lang="en">Evening News</title><sub-title>Headlines</sub-title>
    <desc lang="en">The day's stories.</desc><category>News</category>
  </programme>
  <programme start="20261211200000 +0100" stop="20261211210000 +0100" channel="News.example">
    <title>Late Report</title>
  </programme>
  <programme start="20261211150000 -0500" stop="201612" channel="news.example">
    <title>Broken Stop Gets An Hour</title>
  </programme>
  <programme start="202612112100" stop="202612112200" channel="NEWS.EXAMPLE">
    <title><![CDATA[Night <Edition>]]></title>
  </programme>
  <programme start="20261211180000 +0000" stop="20261211193000 +0000" channel="sport.example">
    <title>Match\u{0007} Live</title>
  </programme>
  <programme start="20261211180000 +0000" stop="20261211190000 +0000" channel="other.example">
    <title>Not Wanted</title>
  </programme>
  <programme start="20261201180000 +0000" stop="20261201190000 +0000" channel="sport.example">
    <title>Too Old</title>
  </programme>
</tv>
"""

private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

struct XMLTVParsingTests {
    @Test func datesHonorTheirOffsetAndDefaultToUTC() {
        #expect(XMLTVParser.date("20261211180000 +0000") == utc("2026-12-11T18:00:00Z"))
        #expect(XMLTVParser.date("20261211200000 +0100") == utc("2026-12-11T19:00:00Z"))
        #expect(XMLTVParser.date("20261211150000 -0500") == utc("2026-12-11T20:00:00Z"))
        #expect(XMLTVParser.date("20261211203000 +05:30") == utc("2026-12-11T15:00:00Z"))
        // No offset: UTC (XMLTV DTD). Minutes-only precision is allowed.
        #expect(XMLTVParser.date("202612112100") == utc("2026-12-11T21:00:00Z"))
        #expect(XMLTVParser.date("20260329023000") == utc("2026-03-29T02:30:00Z"))
        #expect(XMLTVParser.date("20241231235959 +0000") == utc("2024-12-31T23:59:59Z"))
        #expect(XMLTVParser.date("20240229120000 +0000") == utc("2024-02-29T12:00:00Z"))
        #expect(XMLTVParser.date("garbage") == nil)
        #expect(XMLTVParser.date("20261341000000") == nil)
    }

    @Test func keepsOnlyWantedChannelsInsideTheWindow() throws {
        let filter = XMLTVParser.Filter(channelIDs: ["news.example"], channelNames: [SearchNormalizer.fold("Example Sport")],
                                        windowStart: utc("2026-12-11T00:00:00Z"), windowEnd: utc("2026-12-13T00:00:00Z"))
        let guide = try XMLTVParser.parse(Data(sampleXMLTV.utf8), filter: filter)
        #expect(Set(guide.programs.keys) == ["news.example", "sport.example"])
        let news = guide.schedule("news.example")
        #expect(news.map(\.title) == ["Evening News", "Late Report", "Broken Stop Gets An Hour", "Night <Edition>"])
        #expect(news[0].subtitle == "Headlines")
        #expect(news[0].summary == "The day's stories.")
        #expect(news[0].category == "News")
        // Late Report 19:00–20:00 UTC; the next programme starts at 20:00.
        #expect(news[1].start == utc("2026-12-11T19:00:00Z"))
        // An invalid stop becomes start + 1 h, then is cut by the next programme.
        #expect(news[2].end == utc("2026-12-11T21:00:00Z"))
        // Control characters are stripped from provider text.
        #expect(guide.schedule("sport.example").map(\.title) == ["Match Live"])
        // Matched by display name.
        #expect(guide.channelID(tvgID: nil, names: ["Example Sport"]) == "sport.example")
        #expect(guide.channelID(tvgID: "NEWS.example", names: []) == "news.example")
        #expect(guide.channelID(tvgID: "missing", names: ["nothing"]) == nil)
    }

    @Test func nowNextAndRangesUseBinarySearch() throws {
        let guide = try XMLTVParser.parse(Data(sampleXMLTV.utf8), filter: .all)
        let atSix30 = guide.nowNext("news.example", at: utc("2026-12-11T18:30:00Z"))
        #expect(atSix30.now?.title == "Evening News")
        #expect(atSix30.next?.title == "Late Report")
        #expect(atSix30.now?.progress(at: utc("2026-12-11T18:30:00Z")) == 0.5)
        let late = guide.nowNext("news.example", at: utc("2026-12-12T03:00:00Z"))
        #expect(late.now == nil && late.next == nil)
        let gap = guide.nowNext("sport.example", at: utc("2026-12-11T12:00:00Z"))
        #expect(gap.now == nil && gap.next?.title == "Match Live")
        let range = guide.programs("news.example", from: utc("2026-12-11T18:30:00Z"), to: utc("2026-12-11T20:01:00Z"))
        #expect(range.map(\.title) == ["Evening News", "Late Report", "Broken Stop Gets An Hour"])
    }

    @Test func rejectsNonGuidesAndToleratesTruncation() throws {
        #expect(throws: XMLTVParser.ParseError.notXMLTV) {
            try XMLTVParser.parse(Data("<html><body>Please log in</body></html>".utf8), filter: .all)
        }
        #expect(throws: XMLTVParser.ParseError.notXMLTV) {
            try XMLTVParser.parse(Data(#"{"user_info":{"auth":0}}"#.utf8), filter: .all)
        }
        // Cut in the middle of the file: what was read is kept.
        let cut = String(sampleXMLTV.prefix(sampleXMLTV.range(of: "Late Report")!.lowerBound.utf16Offset(in: sampleXMLTV)))
        let guide = try XMLTVParser.parse(Data(cut.utf8), filter: .all)
        #expect(guide.schedule("news.example").first?.title == "Evening News")
    }

    @Test func overlappingAndDuplicateProgrammesAreCleaned() throws {
        let xml = """
        <tv><programme start="20261211180000 +0000" stop="20261211200000 +0000" channel="a"><title>Long</title></programme>
        <programme start="20261211180000 +0000" stop="20261211190000 +0000" channel="a"><title>Duplicate start</title></programme>
        <programme start="20261211190000 +0000" stop="20261211200000 +0000" channel="a"><title>Overlap</title></programme>
        <programme start="20261211200000 +0000" stop="20261211180000 +0000" channel="a"><title>Ends before start</title></programme></tv>
        """
        let list = try XMLTVParser.parse(Data(xml.utf8), filter: .all).schedule("a")
        #expect(list.map(\.title) == ["Long", "Overlap"])
        #expect(list[0].end == list[1].start)
    }

    @Test func gzipGuidesAreInflated() throws {
        let gz = try makeGzip(Data(sampleXMLTV.utf8))
        #expect(Gzip.isCompressed(gz))
        #expect(try Gzip.decompress(gz) == Data(sampleXMLTV.utf8))
        #expect(throws: Gzip.GzipError.self) { try Gzip.decompress(Data([0x1f, 0x8b, 8, 0] + Array(repeating: 0, count: 20))) }
    }

    @Test func largeGuideParsesWithinBudget() throws {
        // 2,000 channels × 100 programmes = 200k programmes; keep 500 channels.
        var xml = "<tv>"
        let base = utc("2026-12-11T00:00:00Z").timeIntervalSince1970
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        for channel in 0..<2000 {
            xml += "<channel id=\"c\(channel)\"><display-name>Channel \(channel)</display-name></channel>"
        }
        for channel in 0..<2000 {
            for slot in 0..<100 {
                let start = formatter.string(from: Date(timeIntervalSince1970: base + Double(slot) * 1800))
                let stop = formatter.string(from: Date(timeIntervalSince1970: base + Double(slot + 1) * 1800))
                xml += "<programme start=\"\(start) +0000\" stop=\"\(stop) +0000\" channel=\"c\(channel)\"><title>Show \(slot)</title><desc>Synthetic description \(slot)</desc></programme>"
            }
        }
        xml += "</tv>"
        let data = Data(xml.utf8)
        let wanted = Set((0..<500).map { "c\($0)" })
        let clock = ContinuousClock()
        var guide: EPGGuide?
        let elapsed = try clock.measure {
            guide = try XMLTVParser.parse(data, filter: XMLTVParser.Filter(channelIDs: wanted))
        }
        #expect(guide?.channelCount == 500)
        #expect(guide?.programCount == 50_000)
        print("PERF epg parse \(data.count / 1_048_576) MB, 200000 programmes, keep 500 channels: \(elapsed)")
        let lookups = clock.measure {
            for channel in 0..<500 { _ = guide?.nowNext("c\(channel)", at: Date(timeIntervalSince1970: base + 7200)) }
        }
        print("PERF epg now/next ×500: \(lookups)")
        #expect(elapsed < .seconds(15))
    }
}

/// A gzip file (header + raw deflate + CRC/size trailer) for tests.
func makeGzip(_ data: Data) throws -> Data {
    let deflated = try (data as NSData).compressed(using: .zlib) as Data
    var out = Data([0x1f, 0x8b, 8, 0x08, 0, 0, 0, 0, 0, 3])
    out.append(contentsOf: Array("guide.xml".utf8) + [0])
    out.append(deflated)
    out.append(contentsOf: [0, 0, 0, 0]) // CRC not checked by the reader
    let size = UInt32(truncatingIfNeeded: data.count)
    out.append(contentsOf: [UInt8(size & 0xff), UInt8((size >> 8) & 0xff), UInt8((size >> 16) & 0xff), UInt8(size >> 24)])
    return out
}

@MainActor
struct GuideLoadingTests {
    private let playlist = """
    #EXTM3U url-tvg="https://epg.example.com/guide.xml.gz?token=secret-token"
    #EXTINF:-1 tvg-id="news.example" group-title="News",Example News
    http://stream.example.invalid/live/news.ts
    #EXTINF:-1 tvg-name="Example Sport" group-title="Sport",Sport One
    http://stream.example.invalid/live/sport.ts
    #EXTINF:-1 group-title="Other",No Guide Channel
    http://stream.example.invalid/live/other.ts
    """

    private func makeGuide(_ harness: LibraryHarness, cache: EPGCache? = nil, now: Date) -> GuideViewModel {
        GuideViewModel(library: harness.library, loader: EPGLoader(transport: harness.downloader, now: { now }),
                       cache: cache, clock: { now })
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<300 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func downloadsGzipGuideMatchesChannelsAndCaches() async throws {
        let harness = LibraryHarness()
        let id = try await harness.addRemote(playlist)
        await harness.library.reloadCatalog()
        let guideURL = URL(string: "https://epg.example.com/guide.xml.gz?token=secret-token")!
        harness.downloader.set(.data(try makeGzip(Data(sampleXMLTV.utf8))), for: guideURL)
        let directory = FileManager.default.temporaryDirectory.appending(path: "EPGTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = EPGCache(directory: directory)
        let now = utc("2026-12-11T18:30:00Z")
        let guide = makeGuide(harness, cache: cache, now: now)
        guide.refresh(id)
        #expect(await waitUntil { if case .loaded = guide.statuses[id] { true } else { false } })
        let channels = harness.library.catalog.channels
        let news = try #require(channels.first { $0.name == "Example News" })
        let sport = try #require(channels.first { $0.name == "Sport One" })
        let other = try #require(channels.first { $0.name == "No Guide Channel" })
        #expect(guide.nowNext(news).now?.title == "Evening News")
        #expect(guide.nowNext(sport).now?.title == "Match Live")  // matched by tvg-name
        #expect(guide.hasSchedule(other) == false)
        #expect(guide.nowNext(other).now == nil)                   // never invented
        // Only the playlist's channels were kept.
        #expect(guide.guides[id]?.programs["other.example"] == nil)

        // Cached without any URL or token.
        let file = directory.appending(path: "\(id.uuidString).plist")
        let raw = try Data(contentsOf: file)
        #expect(raw.range(of: Data("secret-token".utf8)) == nil)
        #expect(raw.range(of: Data("epg.example.com".utf8)) == nil)
        let reloaded = await cache.read(id)
        #expect(reloaded == guide.guides[id])

        // A fresh view model starts from the cache without downloading.
        let requestsBefore = harness.downloader.requestedURLs.count
        let second = makeGuide(harness, cache: cache, now: now)
        await second.loadCachesAndRefresh()
        #expect(second.nowNext(news).now?.title == "Evening News")
        #expect(harness.downloader.requestedURLs.count == requestsBefore)
    }

    @Test func failuresAreReportedWithoutURLsAndKeepTheCachedGuide() async throws {
        let harness = LibraryHarness()
        let id = try await harness.addRemote(playlist)
        await harness.library.reloadCatalog()
        let guideURL = URL(string: "https://epg.example.com/guide.xml.gz?token=secret-token")!
        let now = utc("2026-12-11T18:30:00Z")
        let guide = makeGuide(harness, now: now)

        harness.downloader.set(.text("<html>Login required</html>"), for: guideURL)
        guide.refresh(id)
        #expect(await waitUntil { if case .failed = guide.statuses[id] { true } else { false } })
        guard case .failed(let message) = guide.statuses[id] else { Issue.record("not failed"); return }
        #expect(message.contains("XMLTV"))
        #expect(!message.contains("secret-token") && !message.contains("epg.example.com"))

        harness.downloader.set(.text(sampleXMLTV), for: guideURL)
        guide.refresh(id)
        #expect(await waitUntil { if case .loaded = guide.statuses[id] { true } else { false } })

        harness.downloader.set(.failure(.timedOut), for: guideURL)
        guide.refresh(id)
        #expect(await waitUntil { if case .failed = guide.statuses[id] { true } else { false } })
        #expect(guide.guides[id]?.isEmpty == false, "the last good guide is kept")
        #expect(guide.nowNext(try #require(harness.library.catalog.channels.first { $0.name == "Example News" })).now?.title == "Evening News")
    }

    @Test func playlistsWithoutAGuideReportNoSource() async throws {
        let harness = LibraryHarness()
        let id = try await harness.addRemote("#EXTM3U\n#EXTINF:-1,Plain\nhttp://stream.example.invalid/1.ts\n")
        await harness.library.reloadCatalog()
        let guide = makeGuide(harness, now: Date())
        guide.refresh(id)
        #expect(guide.statuses[id] == .noSource)
        #expect(guide.overallStatus == .noSource)
        #expect(harness.downloader.requestedURLs.allSatisfy { !$0.absoluteString.contains("xmltv") })
    }

    @Test func xtreamAccountsUseXmltvAndShortEPGFallback() async throws {
        let panel = XtreamPanel()
        let harness = LibraryHarness()
        let id = try await harness.addAccount(panel, liveCount: 3)
        await harness.library.reloadCatalog()
        let urls = harness.library.epgURLs(for: id)
        #expect(urls.count == 1)
        #expect(urls.first?.path == "/base/xmltv.php")
        #expect(harness.library.epgFilter(for: id, now: Date()).channelIDs == ["ch1.example", "ch2.example", "ch3.example"])

        // The panel has no xmltv.php (404): the guide fails, the short EPG fills in.
        let now = Date()
        let guide = makeGuide(harness, now: now)
        guide.refresh(id)
        #expect(await waitUntil { if case .failed = guide.statuses[id] { true } else { false } })
        let start = Int(now.timeIntervalSince1970) - 600, end = start + 3600
        let title = Data("Panel Show".utf8).base64EncodedString()
        harness.downloader.set(.text(#"{"epg_listings":[{"title":"\#(title)","description":"","start_timestamp":"\#(start)","stop_timestamp":"\#(end)"}]}"#),
                               for: panel.url("get_short_epg", [("stream_id", "1"), ("limit", "8")]))
        let channel = try #require(harness.library.catalog.channels.first { $0.xtreamStreamID == 1 })
        guide.loadShortScheduleIfNeeded(channel)
        #expect(await waitUntil { guide.nowNext(channel).now != nil })
        #expect(guide.nowNext(channel).now?.title == "Panel Show")
        // Not requested again within 15 minutes.
        let requests = harness.downloader.requestedURLs.count
        guide.loadShortScheduleIfNeeded(channel)
        #expect(harness.downloader.requestedURLs.count == requests)
    }

    @Test func staleGuidesRefreshOnlyAfterTheInterval() async throws {
        let harness = LibraryHarness()
        let id = try await harness.addRemote(playlist)
        await harness.library.reloadCatalog()
        let guideURL = URL(string: "https://epg.example.com/guide.xml.gz?token=secret-token")!
        harness.downloader.set(.text(sampleXMLTV), for: guideURL)
        let clock = OSAllocatedUnfairLock(initialState: utc("2026-12-11T18:30:00Z"))
        let guide = GuideViewModel(library: harness.library, loader: EPGLoader(transport: harness.downloader, now: { clock.withLock { $0 } }),
                                   cache: nil, clock: { clock.withLock { $0 } })
        func advance(_ seconds: TimeInterval) { clock.withLock { $0 = $0.addingTimeInterval(seconds) } }
        guide.refreshIntervalHours = { 12 }
        guide.refreshStale()
        #expect(await waitUntil { if case .loaded = guide.statuses[id] { true } else { false } })
        let count = { harness.downloader.requestedURLs.filter { $0 == guideURL }.count }
        #expect(count() == 1)
        advance(3600)
        guide.refreshStale()
        try await Task.sleep(for: .milliseconds(50))
        #expect(count() == 1, "fresh guide not downloaded again")
        advance(12 * 3600)
        guide.refreshStale()
        #expect(await waitUntil { count() == 2 })
        guide.refreshIntervalHours = { 0 }
        advance(48 * 3600)
        try await Task.sleep(for: .milliseconds(50))
        guide.refreshStale()
        try await Task.sleep(for: .milliseconds(50))
        #expect(count() == 2, "manual mode never refreshes on its own")
    }
}

struct GuideTimelineTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    @Test func windowAlignsToHalfHoursAndPlacesProgrammes() {
        let now = utc("2026-12-11T18:47:00Z") // 19:47 in Paris
        let timeline = GuideTimeline.aligned(around: now, hours: 3, calendar: calendar)
        #expect(timeline.start == utc("2026-12-11T18:00:00Z"))
        #expect(timeline.end == utc("2026-12-11T21:00:00Z"))
        #expect(timeline.marks.count == 6)
        let program = EPGProgram(start: utc("2026-12-11T17:30:00Z"), end: utc("2026-12-11T19:30:00Z"), title: "Clipped")
        let frame = timeline.frame(of: program, width: 720)
        #expect(frame?.x == 0)
        #expect(frame?.width == 360)
        #expect(timeline.frame(of: EPGProgram(start: utc("2026-12-11T22:00:00Z"), end: utc("2026-12-11T23:00:00Z"), title: "Later"), width: 720) == nil)
        #expect(timeline.position(of: now, width: 720) == 188)
        #expect(GuideTimeline.hours(forWidth: 300) == 2)
        #expect(GuideTimeline.hours(forWidth: 1000) == 4)
        #expect(GuideTimeline.hours(forWidth: 5000) == 8)
    }

    @Test func dayNavigationKeepsTheLocalTimeAcrossDST() {
        // 28 March 2026 → 29 March: Paris switches to summer time.
        let today = utc("2026-03-28T19:00:00Z")
        let timeline = GuideTimeline.aligned(around: today, hours: 3, calendar: calendar) // 19:30 local
        let tomorrow = timeline.moved(toDayOffset: 1, from: today)
        #expect(calendar.component(.hour, from: tomorrow.start) == calendar.component(.hour, from: timeline.start))
        #expect(calendar.component(.minute, from: tomorrow.start) == calendar.component(.minute, from: timeline.start))
        #expect(tomorrow.start.timeIntervalSince(timeline.start) == 23 * 3600)
        #expect(tomorrow.dayOffset(from: today) == 1)
        #expect(timeline.shifted(by: 1.5).start == timeline.start.addingTimeInterval(5400))
    }

    @Test func headerSaysTodayJustAfterMidnight() {
        let now = utc("2026-03-28T23:20:00Z") // 00:20 local on the 29th
        let timeline = GuideTimeline.aligned(around: now, hours: 3, calendar: calendar) // starts 23:30 on the 28th
        #expect(timeline.dayOffset(from: now) == -1)
        #expect(timeline.displayedDayOffset(now: now) == 0)
        #expect(timeline.moved(toDayOffset: 2, from: now).displayedDayOffset(now: now) == 2)
    }

    @Test func laterDayTitlesCountFromToday() {
        let today = utc("2026-03-28T12:00:00Z")
        let expected = Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: today))!
        #expect(TVGuideView.dayTitle(3, today: today) == expected.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
    }
}
