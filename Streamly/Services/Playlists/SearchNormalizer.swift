import Foundation

/// Unicode-aware folding used both when indexing channels and when matching
/// queries, so "CANAL+", "canal +", "Télé" / "tele" and Arabic spellings with
/// or without diacritics / hamza variants all match.
enum SearchNormalizer {
    nonisolated static func fold(_ text: String) -> String {
        var folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil
        )
        // Arabic: unify letter variants commonly typed interchangeably and drop
        // tatweel / harakat (the folding above already strips most marks).
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(folded.unicodeScalars.count)
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            let mapped: Unicode.Scalar?
            switch scalar.value {
            case 0x0622, 0x0623, 0x0625, 0x0671: mapped = "\u{0627}" // آ أ إ ٱ → ا
            case 0x0649: mapped = "\u{064A}" // ى → ي
            case 0x0629: mapped = "\u{0647}" // ة → ه
            case 0x0624: mapped = "\u{0648}" // ؤ → و
            case 0x0626: mapped = "\u{064A}" // ئ → ي
            case 0x0640, 0x064B...0x065F, 0x0670: mapped = nil // tatweel, harakat
            default: mapped = scalar
            }
            guard let mapped else { continue }
            if mapped.properties.isWhitespace {
                if !lastWasSpace { scalars.append(" ") }
                lastWasSpace = true
            } else {
                scalars.append(mapped)
                lastWasSpace = false
            }
        }
        folded = String(scalars)
        if folded.hasSuffix(" ") { folded.removeLast() }
        return folded
    }

    /// Splits a folded query into tokens; every token must match.
    nonisolated static func tokens(for query: String) -> [String] {
        fold(query).split(separator: " ").map(String.init)
    }

    nonisolated static func matches(_ searchText: String, tokens: [String]) -> Bool {
        for token in tokens where !searchText.contains(token) { return false }
        return true
    }
}

/// Derives a channel identity that survives playlist refreshes, used to
/// re-attach favorites and history. Stream URLs are deliberately not used:
/// they often rotate tokens/credentials between refreshes.
enum ChannelIdentity {
    nonisolated static func baseKey(name: String, tvgID: String?) -> String {
        let id = tvgID.map(SearchNormalizer.fold) ?? ""
        return "\(id)|\(SearchNormalizer.fold(name))"
    }

    /// Assigns unique keys in playlist order: the n-th channel sharing a base
    /// key gets "#n" appended (deterministic as long as order is stable).
    nonisolated static func assignKeys(_ bases: [String]) -> [String] {
        var seen: [String: Int] = [:]
        seen.reserveCapacity(bases.count)
        return bases.map { base in
            let n = seen[base, default: 0]
            seen[base] = n + 1
            return n == 0 ? base : "\(base)#\(n + 1)"
        }
    }
}
