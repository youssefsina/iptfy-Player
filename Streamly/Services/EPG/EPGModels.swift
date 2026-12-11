import Foundation

/// One programme from the provider's guide. Times are absolute instants
/// (the source's UTC offset is applied while parsing); views format them in
/// the user's time zone.
struct EPGProgram: Codable, Hashable, Sendable, Identifiable {
    var start: Date
    var end: Date
    var title: String
    var subtitle: String?
    var summary: String?
    var category: String?

    var id: String { "\(start.timeIntervalSince1970)-\(title)" }
    var duration: TimeInterval { end.timeIntervalSince(start) }

    func contains(_ date: Date) -> Bool { start <= date && date < end }

    /// 0…1 elapsed at `date`.
    func progress(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(start) / duration))
    }
}

/// The guide of one playlist: programmes per XMLTV channel id, sorted by
/// start, limited to the channels of the playlist and a time window.
struct EPGGuide: Codable, Sendable, Equatable {
    static let formatVersion = 1

    var version = EPGGuide.formatVersion
    var fetchedAt: Date
    /// Lowercased channel id → programmes sorted by start (no overlaps kept).
    var programs: [String: [EPGProgram]]
    /// Folded display name → lowercased channel id, for channels without a
    /// usable `tvg-id`.
    var idsByName: [String: String] = [:]

    var channelCount: Int { programs.count }
    var programCount: Int { programs.values.reduce(0) { $0 + $1.count } }
    var isEmpty: Bool { programs.isEmpty }

    static func normalizedID(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The guide channel for a playlist channel: its `tvg-id`, else a name match.
    func channelID(tvgID: String?, names: [String]) -> String? {
        if let tvgID {
            let id = Self.normalizedID(tvgID)
            if !id.isEmpty, programs[id] != nil { return id }
        }
        for name in names {
            let folded = SearchNormalizer.fold(name)
            if let id = idsByName[folded], programs[id] != nil { return id }
        }
        return nil
    }

    func schedule(_ channelID: String) -> [EPGProgram] { programs[channelID] ?? [] }

    /// Index of the first programme ending after `date` (binary search).
    private static func firstEnding(after date: Date, in list: [EPGProgram]) -> Int {
        var low = 0, high = list.count
        while low < high {
            let mid = (low + high) / 2
            if list[mid].end <= date { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// The programme on air at `date` and the one after it.
    func nowNext(_ channelID: String, at date: Date) -> (now: EPGProgram?, next: EPGProgram?) {
        let list = schedule(channelID)
        let index = Self.firstEnding(after: date, in: list)
        guard index < list.count else { return (nil, nil) }
        if list[index].contains(date) {
            return (list[index], index + 1 < list.count ? list[index + 1] : nil)
        }
        // A gap in the schedule: nothing on air, the next one is upcoming.
        return (nil, list[index])
    }

    /// Programmes overlapping `start..<end`.
    func programs(_ channelID: String, from start: Date, to end: Date) -> ArraySlice<EPGProgram> {
        let list = schedule(channelID)
        var index = Self.firstEnding(after: start, in: list)
        let first = index
        while index < list.count, list[index].start < end { index += 1 }
        return list[first..<index]
    }

    /// Combines guides from several sources; existing channels win.
    mutating func merge(_ other: EPGGuide) {
        for (id, list) in other.programs where programs[id] == nil { programs[id] = list }
        for (name, id) in other.idsByName where idsByName[name] == nil { idsByName[name] = id }
    }

    /// Drops programmes that ended before `date` (keeps the cache small).
    mutating func prune(before date: Date) {
        for (id, list) in programs {
            let kept = list.filter { $0.end > date }
            programs[id] = kept.isEmpty ? nil : kept
        }
        let ids = Set(programs.keys)
        idsByName = idsByName.filter { ids.contains($0.value) }
    }
}

/// What a guide load produced, for the UI.
enum EPGStatus: Equatable, Sendable {
    /// The playlist names no guide (and isn't an Xtream account).
    case noSource
    case loading
    case loaded(channels: Int, programs: Int, fetchedAt: Date)
    /// The source answered but had nothing for this playlist's channels.
    case empty(fetchedAt: Date)
    /// User-facing message, never a URL.
    case failed(String)

    var isLoading: Bool { self == .loading }
}
