import Foundation

/// Turns raw playlist bytes into text, coping with BOMs, UTF-16 and legacy
/// single-byte encodings some providers still serve.
enum PlaylistTextDecoder {
    static func decode(_ data: Data, declaredEncoding: String? = nil) -> String? {
        if data.isEmpty { return "" }

        // 1. Byte order marks.
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if data.starts(with: [0xFF, 0xFE]) { return String(data: data, encoding: .utf16LittleEndian).map(stripBOM) }
        if data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16BigEndian).map(stripBOM) }

        // 2. Strict UTF-8 (by far the most common; .m3u8 is UTF-8 by definition).
        if let text = String(data: data, encoding: .utf8) { return text } // nil if invalid

        // 3. Charset declared by the server, if any.
        if let declaredEncoding {
            let cf = CFStringConvertIANACharSetNameToEncoding(declaredEncoding as CFString)
            if cf != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if let text = String(data: data, encoding: encoding) { return text }
            }
        }

        // 4. Let Foundation guess among likely legacy encodings (Arabic and
        //    Western European first), then fall back to lossy UTF-8.
        var converted: NSString?
        var lossy = ObjCBool(false)
        let candidates: [NSNumber] = [
            NSNumber(value: String.Encoding.windowsCP1252.rawValue),
            NSNumber(value: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsArabic.rawValue))),
            NSNumber(value: String.Encoding.isoLatin1.rawValue),
        ]
        let guessed = NSString.stringEncoding(
            for: data,
            encodingOptions: [.suggestedEncodingsKey: candidates, .allowLossyKey: false],
            convertedString: &converted,
            usedLossyConversion: &lossy
        )
        if guessed != 0, let converted { return converted as String }
        return String(decoding: data, as: UTF8.self)
    }

    private static func stripBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}
