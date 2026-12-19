import Foundation

/// Geometry and filtering of the TV Guide grid (pure, testable).
struct GuideTimeline: Equatable, Sendable {
    var start: Date
    var hours: Double
    var calendar = Calendar.current

    static let pointsPerHour: Double = 240
    static let step: TimeInterval = 30 * 60

    var end: Date { start.addingTimeInterval(hours * 3600) }

    /// A window starting half an hour before `date`, on a half-hour mark.
    static func aligned(around date: Date, hours: Double, calendar: Calendar = .current) -> GuideTimeline {
        let flooredMinutes = (calendar.component(.minute, from: date) / 30) * 30
        var components = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        components.minute = flooredMinutes
        let mark = calendar.date(from: components) ?? date
        return GuideTimeline(start: mark.addingTimeInterval(-step), hours: hours, calendar: calendar)
    }

    /// Hours that fit `width` points (at least 2, at most 8).
    static func hours(forWidth width: Double) -> Double {
        min(8, max(2, (width / pointsPerHour * 2).rounded(.down) / 2))
    }

    func shifted(by hoursDelta: Double) -> GuideTimeline {
        var copy = self
        copy.start = start.addingTimeInterval(hoursDelta * 3600)
        return copy
    }

    /// Same time of day on another day (DST-safe through the calendar).
    func moved(toDayOffset offset: Int, from today: Date) -> GuideTimeline {
        let time = calendar.dateComponents([.hour, .minute], from: start)
        let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: today)) ?? today
        var copy = self
        copy.start = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day) ?? day
        return copy
    }

    func dayOffset(from today: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: start)).day ?? 0
    }

    /// The day the header shows: today whenever the window includes the
    /// current time (just after midnight it starts on the previous day).
    func displayedDayOffset(now: Date) -> Int {
        start <= now && now < end ? 0 : dayOffset(from: now)
    }

    /// Horizontal placement of a programme in a timeline `width` wide, or nil
    /// when it's outside the window.
    func frame(of program: EPGProgram, width: Double) -> (x: Double, width: Double)? {
        guard program.end > start, program.start < end else { return nil }
        let total = end.timeIntervalSince(start)
        let from = max(program.start, start).timeIntervalSince(start)
        let to = min(program.end, end).timeIntervalSince(start)
        return (from / total * width, max(0, (to - from) / total * width))
    }

    /// x of `date` in a timeline `width` wide, or nil outside the window.
    func position(of date: Date, width: Double) -> Double? {
        guard date >= start, date <= end else { return nil }
        return date.timeIntervalSince(start) / end.timeIntervalSince(start) * width
    }

    /// Half-hour marks inside the window.
    var marks: [Date] {
        stride(from: 0, to: hours * 3600, by: Self.step).map { start.addingTimeInterval($0) }
    }
}

enum GuideFilter {
    /// Channels matching a category, a guide-only switch and a search over
    /// channel names and the day's programme titles.
    @MainActor
    static func channels(_ channels: [ChannelSummary], group: String?, withGuideOnly: Bool, query: String,
                         guide: GuideViewModel, day: (start: Date, end: Date)) -> [ChannelSummary] {
        let folded = SearchNormalizer.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return channels.filter { channel in
            if let group, channel.groupName != group { return false }
            if withGuideOnly, !guide.hasSchedule(channel) { return false }
            guard !folded.isEmpty else { return true }
            if channel.searchText.contains(folded) { return true }
            return guide.programs(channel, from: day.start, to: day.end).contains {
                SearchNormalizer.fold($0.title).contains(folded)
            }
        }
    }
}
