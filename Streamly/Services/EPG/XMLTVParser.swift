import Foundation

/// Streaming XMLTV parser (`<tv><channel/><programme/></tv>`). Keeps only the
/// channels a playlist has and programmes inside a time window, so even very
/// large guides stay small in memory. Provider text is untrusted: titles and
/// descriptions are cleaned and length-limited.
enum XMLTVParser {
    struct Filter: Sendable {
        /// Lowercased `tvg-id`s wanted; nil keeps every channel.
        var channelIDs: Set<String>?
        /// Folded channel names wanted (matched against `<display-name>`).
        var channelNames: Set<String> = []
        var windowStart: Date = .distantPast
        var windowEnd: Date = .distantFuture
        /// Upper bound per channel, against runaway feeds.
        var maxProgramsPerChannel = 1500

        static let all = Filter(channelIDs: nil)
    }

    enum ParseError: Error, Equatable {
        case notXMLTV
        case malformed
    }

    static func parse(_ data: Data, filter: Filter, fetchedAt: Date = Date()) throws -> EPGGuide {
        guard looksLikeXMLTV(data) else { throw ParseError.notXMLTV }
        let delegate = Delegate(filter: filter)
        let parser = XMLParser(data: sanitized(data))
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        let ok = parser.parse()
        // A truncated or partly broken file still yields what was read; only
        // a file with no usable content at all is an error.
        if !ok && delegate.programCount == 0 && !delegate.sawTV { throw ParseError.malformed }
        var guide = EPGGuide(fetchedAt: fetchedAt, programs: [:], idsByName: delegate.idsByName)
        for (id, var list) in delegate.programs {
            list.sort { $0.start < $1.start }
            // Drop exact duplicates and programmes swallowed by the previous one.
            var cleaned: [EPGProgram] = []
            cleaned.reserveCapacity(list.count)
            for program in list {
                if let last = cleaned.last, program.start < last.end {
                    if program.start == last.start { continue }
                    cleaned[cleaned.count - 1].end = program.start
                }
                cleaned.append(program)
            }
            guide.programs[id] = Array(cleaned.suffix(filter.maxProgramsPerChannel))
        }
        let ids = Set(guide.programs.keys)
        guide.idsByName = guide.idsByName.filter { ids.contains($0.value) }
        return guide
    }

    /// Control characters other than tab/LF/CR are invalid in XML 1.0 and make
    /// XMLParser stop, losing the rest of the guide: they become spaces.
    static func sanitized(_ data: Data) -> Data {
        func invalid(_ byte: UInt8) -> Bool { byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D }
        guard data.contains(where: invalid) else { return data }
        var copy = data
        copy.withUnsafeMutableBytes { buffer in
            for index in buffer.indices where invalid(buffer[index]) { buffer[index] = 0x20 }
        }
        return copy
    }

    /// Cheap check of the first bytes, so an HTML login page or JSON error
    /// isn't parsed as a guide.
    static func looksLikeXMLTV(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        return head.contains("<tv")
    }

    /// XMLTV dates: `YYYYMMDDhhmmss ±hhmm` (seconds, minutes and the offset are
    /// optional; no offset means UTC, as the XMLTV DTD says).
    static func date(_ text: String) -> Date? {
        let scalars = Array(text.utf8)
        var digits: [Int] = []
        var index = 0
        while index < scalars.count, scalars[index] >= 48, scalars[index] <= 57, digits.count < 14 {
            digits.append(Int(scalars[index] - 48)); index += 1
        }
        guard digits.count >= 8 else { return nil }
        func number(_ from: Int, _ length: Int) -> Int {
            guard from + length <= digits.count else { return 0 }
            return digits[from..<from + length].reduce(0) { $0 * 10 + $1 }
        }
        let year = number(0, 4), month = number(4, 2), day = number(6, 2)
        let hour = number(8, 2), minute = number(10, 2), second = number(12, 2)
        guard (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61 else { return nil }
        // Skip any non-digit fraction/space before the offset.
        while index < scalars.count, scalars[index] != 43, scalars[index] != 45 { index += 1 } // + or -
        var offset = 0
        if index < scalars.count {
            let sign = scalars[index] == 45 ? -1 : 1
            let rest = scalars[(index + 1)...].filter { $0 >= 48 && $0 <= 57 }.map { Int($0 - 48) }
            if rest.count >= 2 {
                let hours = rest[0] * 10 + rest[1]
                let minutes = rest.count >= 4 ? rest[2] * 10 + rest[3] : 0
                if hours <= 14, minutes < 60 { offset = sign * (hours * 3600 + minutes * 60) }
            }
        }
        let days = daysFromCivil(year: year, month: month, day: day)
        let seconds = days * 86_400 + hour * 3600 + minute * 60 + second - offset
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// Days since 1970-01-01 for a proleptic Gregorian date (H. Hinnant).
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        let filter: Filter
        var programs: [String: [EPGProgram]] = [:]
        var idsByName: [String: String] = [:]
        var programCount = 0
        var sawTV = false
        /// Channel ids accepted from `<channel>` elements (by id or name).
        private var acceptedIDs: Set<String> = []

        private var channelID: String?
        private var channelNames: [String] = []
        private var programme: (channel: String, start: Date, end: Date)?
        private var title: String?
        private var subtitle: String?
        private var summary: String?
        private var category: String?
        private var field: String?
        private var text = ""

        init(filter: Filter) { self.filter = filter }

        /// One-line fields: runs of whitespace become one space.
        private func collapsed(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        private func wants(_ id: String) -> Bool {
            guard let wanted = filter.channelIDs else { return true }
            return wanted.contains(id) || acceptedIDs.contains(id)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "tv":
                sawTV = true
            case "channel":
                channelID = attributes["id"].map(EPGGuide.normalizedID)
                channelNames = []
            case "display-name" where channelID != nil:
                field = name; text = ""
            case "programme":
                guard let rawChannel = attributes["channel"],
                      let start = attributes["start"].flatMap(XMLTVParser.date) else { return }
                let channel = EPGGuide.normalizedID(rawChannel)
                guard wants(channel) else { return }
                // A missing/invalid stop is closed by the next programme later.
                let end = attributes["stop"].flatMap(XMLTVParser.date) ?? start.addingTimeInterval(3600)
                guard end > start, end > filter.windowStart, start < filter.windowEnd,
                      end.timeIntervalSince(start) <= 48 * 3600 else { return }
                programme = (channel, start, end)
                title = nil; subtitle = nil; summary = nil; category = nil
            case "title", "sub-title", "desc", "category":
                if programme != nil { field = name; text = "" }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard field != nil, text.utf8.count < 4000 else { return }
            text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard field != nil, text.utf8.count < 4000 else { return }
            text += String(decoding: CDATABlock, as: UTF8.self)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "display-name":
                if field == name, let value = ProviderText.clean(collapsed(text), limit: 120) { channelNames.append(value) }
                field = nil
            case "channel":
                if let id = channelID {
                    let folded = channelNames.map(SearchNormalizer.fold)
                    let byName = folded.contains { filter.channelNames.contains($0) }
                    if filter.channelIDs == nil || filter.channelIDs?.contains(id) == true || byName {
                        acceptedIDs.insert(id)
                        for name in folded where !name.isEmpty && idsByName[name] == nil { idsByName[name] = id }
                    }
                }
                channelID = nil
            case "title":
                if field == name, title == nil { title = ProviderText.clean(collapsed(text), limit: 200) }
                field = nil
            case "sub-title":
                if field == name, subtitle == nil { subtitle = ProviderText.clean(collapsed(text), limit: 200) }
                field = nil
            case "desc":
                if field == name, summary == nil { summary = ProviderText.clean(text, limit: 1500) }
                field = nil
            case "category":
                if field == name, category == nil { category = ProviderText.clean(collapsed(text), limit: 60) }
                field = nil
            case "programme":
                if let programme, let title {
                    programs[programme.channel, default: []].append(
                        EPGProgram(start: programme.start, end: programme.end, title: title,
                                   subtitle: subtitle, summary: summary, category: category))
                    programCount += 1
                }
                programme = nil
            default:
                break
            }
        }
    }
}
