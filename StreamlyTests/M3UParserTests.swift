import Foundation
import Testing
@testable import Streamly

struct M3UParserTests {
    let parser = M3UParser()

    @Test func parsesStandardAttributes() throws {
        let result = parser.parse(Fixtures.basic)
        #expect(result.kind == .channelList)
        #expect(result.hadHeader)
        #expect(result.entries.count == 4)
        #expect(result.skipped.isEmpty)
        #expect(result.duplicateCount == 0)

        let first = try #require(result.entries.first)
        #expect(first.name == "News One HD")
        #expect(first.tvgID == "news.one")
        #expect(first.tvgName == "News One")
        #expect(first.logoURL?.absoluteString == "https://logos.example.com/news1.png")
        #expect(first.groupTitle == "News")
        #expect(first.channelNumber == 101)
        #expect(first.streamURL.absoluteString == Fixtures.streamURLs[0])
    }

    @Test func collectsEPGURLsFromHeaderWithoutDuplicates() {
        let result = parser.parse(Fixtures.basic)
        #expect(result.epgURLs.map(\.absoluteString) == [
            "https://epg.example.com/guide.xml.gz", "https://epg2.example.com/guide.xml",
        ])
    }

    @Test func keepsArabicAndFrenchNames() {
        let result = parser.parse(Fixtures.basic)
        #expect(result.entries[2].name == "الجزيرة الإخبارية")
        #expect(result.entries[2].groupTitle == "عربي")
        #expect(result.entries[2].tvgName == "الجزيرة")
        #expect(result.entries[3].name == "TF1 Séries Films")
    }

    @Test func handlesCRLFAndBOMAndLoneCR() {
        let crlf = "\u{FEFF}#EXTM3U\r\n#EXTINF:-1,A\r\nhttp://a.example.com/1\r\n#EXTINF:-1,B\r\nhttp://a.example.com/2\r\n"
        #expect(parser.parse(crlf).entries.map(\.name) == ["A", "B"])
        let cr = "#EXTM3U\r#EXTINF:-1,A\rhttp://a.example.com/1\r"
        #expect(parser.parse(cr).entries.map(\.name) == ["A"])
    }

    @Test func missingMetadataFallsBack() {
        let text = """
        #EXTM3U
        #EXTINF:-1,
        http://a.example.com/live/stream-one.m3u8
        #EXTINF:-1 tvg-name="Named By Tvg",
        http://a.example.com/2
        http://a.example.com/plain/bare.ts
        """
        let result = parser.parse(text)
        #expect(result.entries.map(\.name) == ["stream-one", "Named By Tvg", "bare"])
        #expect(result.entries.allSatisfy { $0.groupTitle == nil && $0.logoURL == nil && $0.channelNumber == nil })
    }

    @Test func malformedEntriesAreSkippedNotFatal() {
        let text = """
        #EXTM3U
        #EXTINF:-1 group-title="News",Has no URL
        #EXTINF:-1 group-title="News,Unterminated quote
        http://a.example.com/ok1
        #EXTINF:-1,JavaScript
        javascript:alert(1)
        #EXTINF:-1,File in remote list
        file:///etc/passwd
        #EXTINF:-1,Garbage URL
        http://
        #EXTINF:-1 tvg-chno="abc" tvg-logo="data:image/png;base64,AAAA",Weird attrs
        http://a.example.com/ok2
        #EXTINF:-1,Dangling at end
        """
        let result = parser.parse(text)
        #expect(result.entries.count == 2)
        #expect(result.entries[0].streamURL.absoluteString == "http://a.example.com/ok1")
        #expect(result.entries[1].name == "Weird attrs")
        #expect(result.entries[1].channelNumber == nil)
        #expect(result.entries[1].logoURL == nil, "data: logos are not loaded")
        #expect(result.skipped.map(\.reason) == [.missingURL, .unsupportedScheme, .unsupportedScheme, .invalidURL, .missingURL])
        #expect(result.skipped.first?.line == 2)
    }

    @Test func unterminatedQuoteStillYieldsTitle() {
        let info = ExtInf.parse(Substring("-1 group-title=\"News,Channel X"))
        #expect(info.attributes["group-title"] == "News")
        #expect(info.title == "Channel X")
    }

    @Test func commasInsideQuotesAndTitle() {
        let info = ExtInf.parse(Substring("-1 tvg-name=\"A, B\" group-title='Docs, Kids',Title, with comma"))
        #expect(info.attributes["tvg-name"] == "A, B")
        #expect(info.attributes["group-title"] == "Docs, Kids")
        #expect(info.title == "Title, with comma")
        #expect(info.duration == "-1")
    }

    @Test func unquotedAndUppercaseAttributes() {
        let info = ExtInf.parse(Substring("0 TVG-ID=abc Group-Title=Movies,Film"))
        #expect(info.attributes["tvg-id"] == "abc")
        #expect(info.attributes["group-title"] == "Movies")
        #expect(info.title == "Film")
    }

    @Test func duplicatesAreCountedAndDropped() {
        let text = """
        #EXTM3U
        #EXTINF:-1,One
        http://a.example.com/1
        #EXTINF:-1,One again
        http://a.example.com/1
        #EXTINF:-1,One (same name, other URL)
        http://a.example.com/2
        """
        let result = parser.parse(text)
        #expect(result.entries.count == 2)
        #expect(result.duplicateCount == 1)
    }

    @Test func extgrpAppliesToNextEntryWhenNoGroupTitle() {
        let text = """
        #EXTM3U
        #EXTINF:-1,A
        #EXTGRP:Music
        http://a.example.com/1
        #EXTINF:-1 group-title="Override",B
        #EXTGRP:Ignored
        http://a.example.com/2
        #EXTINF:-1,C
        http://a.example.com/3
        """
        let groups = parser.parse(text).entries.map(\.groupTitle)
        #expect(groups == ["Music", "Override", nil])
    }

    @Test func emptyGroupTitleBecomesUncategorized() {
        let text = "#EXTM3U\n#EXTINF:-1 group-title=\"  \",A\nhttp://a.example.com/1\n"
        #expect(parser.parse(text).entries.first?.groupTitle == nil)
    }

    @Test func resolvesRelativeURLsAgainstBase() {
        let text = """
        #EXTM3U
        #EXTINF:-1 tvg-logo="logos/a.png",A
        streams/a.m3u8
        #EXTINF:-1,B
        /abs/b.ts
        #EXTINF:-1,C
        ../up/c.ts
        """
        let base = URL(string: "https://cdn.example.com/lists/main.m3u")!
        let result = M3UParser(options: .init(baseURL: base)).parse(text)
        #expect(result.entries.map(\.streamURL.absoluteString) == [
            "https://cdn.example.com/lists/streams/a.m3u8",
            "https://cdn.example.com/abs/b.ts",
            "https://cdn.example.com/up/c.ts",
        ])
        #expect(result.entries[0].logoURL?.absoluteString == "https://cdn.example.com/lists/logos/a.png")

        let noBase = M3UParser().parse(text)
        #expect(noBase.entries.isEmpty)
        #expect(noBase.skipped.allSatisfy { $0.reason == .relativeURLWithoutBase })
    }

    @Test func localPlaylistsAllowFileURLs() {
        let text = "#EXTM3U\n#EXTINF:-1,Local\nvideos/clip.mp4\n"
        let base = URL(fileURLWithPath: "/Users/me/Movies/")
        let result = M3UParser(options: .init(baseURL: base, allowFileURLs: true)).parse(text)
        #expect(result.entries.first?.streamURL.path == "/Users/me/Movies/videos/clip.mp4")
    }

    @Test func detectsHLSManifestsInsteadOfImportingSegments() {
        #expect(M3UParser.classify(Fixtures.hlsMaster) == .hlsMaster)
        #expect(M3UParser.classify(Fixtures.hlsMedia) == .hlsMedia)
        #expect(parser.parse(Fixtures.hlsMedia).entries.isEmpty, "segments must not become channels")
        #expect(M3UParser.classify(Fixtures.basic) == .channelList)
    }

    @Test func rejectsHTMLAndEmptyContent() {
        #expect(M3UParser.classify("<!DOCTYPE html><html><a href=\"http://x.example.com\">login</a></html>") == .unrecognized)
        #expect(M3UParser.classify("") == .unrecognized)
        #expect(M3UParser.classify("#EXTM3U\n") == .unrecognized)
        #expect(M3UParser.classify("just some text\nwith lines") == .unrecognized)
    }

    @Test func acceptsOtherStreamingSchemesAndSpaces() {
        let text = """
        #EXTM3U
        #EXTINF:-1,RTMP
        rtmp://live.example.com/app/stream
        #EXTINF:-1,UDP
        udp://@239.0.0.1:1234
        #EXTINF:-1,Spaces
        http://a.example.com/my stream.ts
        """
        let result = parser.parse(text)
        #expect(result.entries.count == 3)
        #expect(result.entries[2].streamURL.absoluteString == "http://a.example.com/my%20stream.ts")
    }

    @Test func stripsControlCharactersAndLimitsLength() {
        let longName = String(repeating: "x", count: 1000)
        let text = "#EXTM3U\n#EXTINF:-1,Bad\u{0007}Name\u{0000}  here\nhttp://a.example.com/1\n#EXTINF:-1,\(longName)\nhttp://a.example.com/2\n"
        let result = parser.parse(text)
        #expect(result.entries[0].name == "BadName here")
        #expect(result.entries[1].name.count == 300)
    }

    @Test func ignoresUnknownDirectivesSafely() {
        let text = """
        #EXTM3U
        #EXTVLCOPT:http-user-agent=Mozilla
        #KODIPROP:inputstream=adaptive
        #EXTINF:-1,A
        http://a.example.com/1
        """
        #expect(parser.parse(text).entries.count == 1)
    }

    @Test func headerlessPlainURLListIsAccepted() {
        let result = parser.parse("http://a.example.com/1.ts\nhttp://a.example.com/2.ts\n")
        #expect(result.kind == .channelList)
        #expect(result.entries.count == 2)
        #expect(!result.hadHeader)
    }
}

struct PlaylistTextDecoderTests {
    @Test func decodesUTF8WithAndWithoutBOM() {
        let text = "#EXTM3U\n#EXTINF:-1,الجزيرة\n"
        #expect(PlaylistTextDecoder.decode(Data(text.utf8)) == text)
        #expect(PlaylistTextDecoder.decode(Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)) == text)
    }

    @Test func decodesUTF16WithBOM() {
        let text = "#EXTM3U\n#EXTINF:-1,Télé\n"
        let le = Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!
        let be = Data([0xFE, 0xFF]) + text.data(using: .utf16BigEndian)!
        #expect(PlaylistTextDecoder.decode(le) == text)
        #expect(PlaylistTextDecoder.decode(be) == text)
    }

    @Test func fallsBackForLegacyEncodings() {
        let latin = "#EXTM3U\n#EXTINF:-1,Chaîne Télé\n"
        let data = latin.data(using: .windowsCP1252)!
        #expect(PlaylistTextDecoder.decode(data) == latin)

        let arabic = "#EXTINF:-1,قناة\n"
        let cp1256 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)))
        let arabicData = arabic.data(using: cp1256)!
        #expect(PlaylistTextDecoder.decode(arabicData, declaredEncoding: "windows-1256") == arabic)
    }
}

struct SearchNormalizerTests {
    @Test func foldsCaseAccentsAndWidth() {
        #expect(SearchNormalizer.fold("TÉLÉ  Chaîne") == "tele chaine")
        #expect(SearchNormalizer.fold("ＢＢＣ") == "bbc")
    }

    @Test func foldsArabicVariants() {
        #expect(SearchNormalizer.fold("الإخبارية") == SearchNormalizer.fold("الاخباريه"))
        #expect(SearchNormalizer.fold("قَنَاة") == SearchNormalizer.fold("قناه"))
        #expect(SearchNormalizer.fold("مـصـر") == "مصر")
        #expect(SearchNormalizer.fold("الأولى") == SearchNormalizer.fold("الاولي"))
    }

    @Test func tokensMustAllMatch() {
        let haystack = SearchNormalizer.fold("BeIN Sports 1 HD 201 Sports")
        #expect(SearchNormalizer.matches(haystack, tokens: SearchNormalizer.tokens(for: "bein hd")))
        #expect(!SearchNormalizer.matches(haystack, tokens: SearchNormalizer.tokens(for: "bein 4k")))
        #expect(SearchNormalizer.matches(haystack, tokens: SearchNormalizer.tokens(for: "  ")))
    }

    @Test func channelIdentityIsStableAndUnique() {
        let a = ChannelIdentity.baseKey(name: "News One HD", tvgID: "news.one")
        #expect(a == ChannelIdentity.baseKey(name: "NEWS one hd", tvgID: "NEWS.ONE"))
        #expect(ChannelIdentity.assignKeys([a, a, "x"]) == [a, "\(a)#2", "x"])
    }
}
