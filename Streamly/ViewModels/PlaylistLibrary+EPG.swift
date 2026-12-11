import Foundation

/// Guide sources come from the Keychain at request time and stay in memory.
extension PlaylistLibrary {
    /// XMLTV addresses for a playlist: the Xtream account's `xmltv.php`, or the
    /// M3U header's `url-tvg` / `x-tvg-url` links. Empty when there is none.
    func epgURLs(for playlistID: UUID) -> [URL] {
        if let login = xtreamLogin(for: playlistID) {
            return [login.server.xmltvURL(login.credentials)]
        }
        guard let stored = try? secrets.secrets(for: playlistID) else { return [] }
        var seen = Set<String>()
        return stored.epgURLs.compactMap { text -> URL? in
            guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  seen.insert(url.absoluteString).inserted else { return nil }
            return url
        }
    }

    /// Channels of a playlist as the guide parser wants them.
    func epgFilter(for playlistID: UUID, now: Date) -> XMLTVParser.Filter {
        var ids = Set<String>()
        var names = Set<String>()
        for channel in catalog.channels where channel.playlistID == playlistID {
            if let id = channel.tvgID.map(EPGGuide.normalizedID), !id.isEmpty { ids.insert(id) }
            names.insert(SearchNormalizer.fold(channel.tvgName ?? channel.name))
            if channel.tvgName != nil { names.insert(SearchNormalizer.fold(channel.name)) }
        }
        return XMLTVParser.Filter(channelIDs: ids, channelNames: names,
                                  windowStart: now.addingTimeInterval(-6 * 3600),
                                  windowEnd: now.addingTimeInterval(8 * 86_400))
    }
}
