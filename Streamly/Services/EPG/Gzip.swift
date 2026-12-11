import Foundation

/// Gzip support for `.xml.gz` guides served without `Content-Encoding`
/// (URLSession already inflates responses that declare it).
enum Gzip {
    static func isCompressed(_ data: Data) -> Bool {
        data.count > 18 && data[data.startIndex] == 0x1f && data[data.startIndex + 1] == 0x8b
    }

    enum GzipError: Error { case corrupt }

    /// Inflates a single-member gzip file (RFC 1952).
    static func decompress(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { throw GzipError.corrupt }
        let flags = bytes[3]
        var index = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard index + 2 <= bytes.count else { throw GzipError.corrupt }
            index += 2 + Int(bytes[index]) + Int(bytes[index + 1]) << 8
        }
        if flags & 0x08 != 0 { while index < bytes.count, bytes[index] != 0 { index += 1 }; index += 1 } // FNAME
        if flags & 0x10 != 0 { while index < bytes.count, bytes[index] != 0 { index += 1 }; index += 1 } // FCOMMENT
        if flags & 0x02 != 0 { index += 2 } // FHCRC
        guard index < bytes.count - 8 else { throw GzipError.corrupt }
        // Apple's "zlib" algorithm is raw DEFLATE (RFC 1951): no header/trailer.
        let deflate = Data(bytes[index..<(bytes.count - 8)])
        guard let inflated = try? (deflate as NSData).decompressed(using: .zlib) as Data else { throw GzipError.corrupt }
        return inflated
    }
}
