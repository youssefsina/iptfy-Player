import Foundation

/// Decoding helpers for provider JSON, which is untrusted and inconsistent:
/// Xtream-compatible panels return numbers as strings ("1", "1.5"), strings as
/// numbers, `null`, `""`, missing keys, `false` instead of an empty list, or a
/// dictionary keyed by id instead of an array. Nothing here throws for a bad
/// field: a bad value becomes `nil`, a bad list element is skipped and counted.
struct AnyCodingKey: CodingKey, Hashable {
    var stringValue: String
    var intValue: Int?
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
}

extension KeyedDecodingContainer where K == AnyCodingKey {
    private func first<T>(_ keys: [String], _ read: (AnyCodingKey) -> T?) -> T? {
        for key in keys {
            if let value = read(AnyCodingKey(key)) { return value }
        }
        return nil
    }

    /// Non-empty, trimmed string; numbers are converted.
    func string(_ keys: String...) -> String? {
        first(keys) { key in
            if let s = try? decodeIfPresent(String.self, forKey: key) {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            if let i = try? decodeIfPresent(Int.self, forKey: key) { return String(i) }
            if let d = try? decodeIfPresent(Double.self, forKey: key) { return String(d) }
            return nil
        }
    }

    func int(_ keys: String...) -> Int? {
        first(keys) { key in
            if let i = try? decodeIfPresent(Int.self, forKey: key) { return i }
            if let d = try? decodeIfPresent(Double.self, forKey: key), d.isFinite, abs(d) < 1e15 { return Int(d) }
            if let s = try? decodeIfPresent(String.self, forKey: key) { return Lenient.int(s) }
            if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b ? 1 : 0 }
            return nil
        }
    }

    func double(_ keys: String...) -> Double? {
        first(keys) { key in
            if let d = try? decodeIfPresent(Double.self, forKey: key), d.isFinite { return d }
            if let s = try? decodeIfPresent(String.self, forKey: key) { return Lenient.double(s) }
            return nil
        }
    }

    /// true/false, 1/0, "1"/"0", "true"/"false", "yes"/"no".
    func bool(_ keys: String...) -> Bool? {
        first(keys) { key in
            if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
            if let i = try? decodeIfPresent(Int.self, forKey: key) { return i != 0 }
            if let s = try? decodeIfPresent(String.self, forKey: key) {
                switch s.trimmingCharacters(in: .whitespaces).lowercased() {
                case "1", "true", "yes": return true
                case "0", "false", "no": return false
                default: return nil
                }
            }
            return nil
        }
    }

    /// Unix timestamp (number or numeric string) or "yyyy-MM-dd[ HH:mm:ss]".
    func date(_ keys: String...) -> Date? {
        first(keys) { key in
            if let seconds = int(key.stringValue), seconds > 0 { return Date(timeIntervalSince1970: TimeInterval(seconds)) }
            if let text = try? decodeIfPresent(String.self, forKey: key) { return Lenient.date(text) }
            return nil
        }
    }

    /// An array of strings, a single string, or a comma-separated string.
    func strings(_ keys: String...) -> [String] {
        first(keys) { key -> [String]? in
            if let values = try? decodeIfPresent([LenientString].self, forKey: key) {
                let list = values.compactMap(\.value)
                return list.isEmpty ? nil : list
            }
            if let single = string(key.stringValue) {
                return single.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            return nil
        } ?? []
    }

    func nested(_ key: String) -> KeyedDecodingContainer<AnyCodingKey>? {
        try? nestedContainer(keyedBy: AnyCodingKey.self, forKey: AnyCodingKey(key))
    }
}

enum Lenient {
    static func int(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let i = Int(trimmed) { return i }
        if let d = Double(trimmed), d.isFinite, abs(d) < 1e15 { return Int(d) }
        return nil
    }

    static func double(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let d = Double(trimmed), d.isFinite else { return nil }
        return d
    }

    private static let dateFormats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd", "yyyy"]

    static func date(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let seconds = Int(trimmed), seconds > 100_000 { return Date(timeIntervalSince1970: TimeInterval(seconds)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in dateFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    /// Four-digit year from "2021", "2021-05-03" or a date.
    static func year(_ text: String?) -> Int? {
        guard let text, text.count >= 4, let year = Int(text.prefix(4)), (1870...2200).contains(year) else { return nil }
        return year
    }

    /// Only http(s) URLs are kept from provider data (logos, posters).
    static func webURL(_ text: String?) -> String? {
        guard let text, let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        return text
    }

    /// Decodes base64 text (EPG titles) and falls back to the original.
    static func base64Text(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        if let data = Data(base64Encoded: text), let decoded = String(data: data, encoding: .utf8), !decoded.isEmpty {
            return decoded
        }
        return text
    }
}

/// A string-ish JSON value (string or number) inside an array.
struct LenientString: Decodable {
    let value: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s.isEmpty ? nil : s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let d = try? c.decode(Double.self) { value = String(d) }
        else { value = nil }
    }
}

/// Swallows any JSON value (used to skip malformed list elements).
private struct Skip: Decodable {
    init(from decoder: Decoder) throws {}
}

/// A list of `Element`s that tolerates malformed members and odd shapes:
/// an array, an object whose values are elements, `null`, `false`, `""`.
struct LossyList<Element: Decodable>: Decodable {
    // Sendable when Element is (see extension below).

    var elements: [Element] = []
    /// Members that couldn't be decoded (reported, never fatal).
    var skipped = 0
    /// The value wasn't a list at all (e.g. an error object).
    var wasList = true

    init(elements: [Element] = [], skipped: Int = 0) {
        self.elements = elements
        self.skipped = skipped
    }

    init(from decoder: Decoder) throws {
        if var array = try? decoder.unkeyedContainer() {
            elements.reserveCapacity(array.count ?? 0)
            while !array.isAtEnd {
                if let element = try? array.decode(Element.self) {
                    elements.append(element)
                } else {
                    skipped += 1
                    _ = try? array.decode(Skip.self)
                }
            }
            return
        }
        if let object = try? decoder.container(keyedBy: AnyCodingKey.self) {
            // Keyed by id: {"12": {...}, "13": {...}}. Sort numerically for a stable order.
            let keys = object.allKeys.sorted { (Int($0.stringValue) ?? .max, $0.stringValue) < (Int($1.stringValue) ?? .max, $1.stringValue) }
            for key in keys {
                if let element = try? object.decode(Element.self, forKey: key) {
                    elements.append(element)
                } else {
                    skipped += 1
                }
            }
            // An error object ({"user_info": …} or {"error": …}) has no element-shaped values.
            if elements.isEmpty && !keys.isEmpty { wasList = false }
            return
        }
        // null / false / "" → an empty list.
    }
}

extension LossyList: Sendable where Element: Sendable {}
extension LossyList: Equatable where Element: Equatable {}
