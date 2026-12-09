import Foundation

/// Navigation/playback actions shared by Home, Favorites, Recently Watched,
/// Continue Watching and Search.
extension AppModel {
    /// Opens a library entry: channels play in Live TV, movies and series
    /// open their details (episodes open their series).
    func open(_ entry: LibraryEntry) {
        switch entry.kind {
        case .channel:
            playChannel(entry.ref)
        case .movie, .series, .episode:
            if let route = ContentRoute(entry) { navigation.open(route) }
        }
    }

    func open(_ item: CatalogItem) {
        navigation.open(ContentRoute(item))
    }

    func playChannel(_ ref: ChannelRef) {
        guard let channel = library.catalog.channel(for: ref) else {
            library.lastError = "This channel isn't in your playlists anymore. Refresh the playlist or remove it from your library."
            return
        }
        playChannel(channel)
    }

    func playChannel(_ channel: ChannelSummary) {
        vod.close()
        navigation.go(.liveTV)
        liveTV.play(channel)
    }

    /// Opens details for a Continue Watching entry.
    func openDetails(_ entry: ProgressEntry) {
        let key = entry.kind == .episode ? entry.seriesKey : entry.key
        guard let key else { return }
        let kind: LibraryItemKind = entry.kind == .episode ? .series : .movie
        let library = LibraryEntry(playlistID: entry.playlistID, key: key, kind: kind,
                                   title: entry.kind == .episode ? (entry.subtitle?.components(separatedBy: " · ").first ?? entry.title) : entry.title,
                                   subtitle: nil, artworkURL: entry.kind == .episode ? nil : entry.artworkURL)
        if let route = ContentRoute(library) { navigation.open(route) }
    }

    /// Opens a category from search.
    func open(_ hit: CategoryHit) {
        switch hit.kind {
        case .live(let key):
            navigation.go(.liveTV)
            liveTV.searchText = ""
            liveTV.selection = .group(key)
        case .content(let kind, let selection):
            let browser = kind == .movie ? movies : series
            browser.searchText = ""
            browser.scope = .all
            browser.category = selection
            navigation.setPath([], for: kind == .movie ? .movies : .series)
            navigation.go(kind == .movie ? .movies : .series)
        }
    }
}
