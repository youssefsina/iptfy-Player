import SwiftUI

/// Central entry point: personal shelves, Live TV shortcuts, recently added
/// (when the provider supplies dates) and the active playlists. Empty
/// shelves are hidden; nothing is invented.
struct HomeView: View {
    @Bindable var model: AppModel
    @Bindable var home: HomeViewModel

    private var library: PlaylistLibrary { model.library }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header

                if !home.continueWatching.isEmpty {
                    Shelf(title: "Continue Watching", count: home.continueWatching.count,
                          action: home.continueWatching.count > 6 ? ("Show All", { model.navigation.go(.continueWatching) }) : nil) {
                        ForEach(home.continueWatching) { entry in
                            ContinueWatchingCard(model: model, entry: entry)
                        }
                    }
                    .accessibilityIdentifier("home.continueWatching")
                }

                if !home.favoriteChannels.isEmpty || !home.recentChannels.isEmpty {
                    Shelf(title: "Live TV", action: ("Open Live TV", { model.navigation.go(.liveTV) })) {
                        ForEach(liveShortcuts) { channel in
                            Button { model.playChannel(channel) } label: {
                                LandscapeCard(title: channel.name, subtitle: channel.groupName.isEmpty ? nil : channel.groupName,
                                              artworkURL: channel.logoURL, caption: library.isFavorite(channel.ref) ? "★ Favorite" : nil,
                                              placeholderSymbol: "dot.radiowaves.left.and.right", width: 200, artworkMode: .fit)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .accessibilityIdentifier("home.liveTV")
                }

                if !home.recentlyWatched.isEmpty {
                    Shelf(title: "Recently Watched", action: ("Show All", { model.navigation.go(.recents) })) {
                        ForEach(home.recentlyWatched) { entry in
                            Button { model.open(entry) } label: {
                                LibraryEntryCard(entry: entry, library: library)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { LibraryEntryMenu(model: model, entry: entry, isHistory: true) }
                        }
                    }
                    .accessibilityIdentifier("home.recentlyWatched")
                }

                posterShelf("Favorite Movies", entries: home.favoriteMovies, id: "home.favoriteMovies")
                posterShelf("Favorite Series", entries: home.favoriteSeries, id: "home.favoriteSeries")

                catalogShelf("Recently Added Movies", items: home.recentlyAddedMovies, id: "home.recentMovies")
                catalogShelf("Recently Added Series", items: home.recentlyAddedSeries, id: "home.recentSeries")

                playlistsSection
            }
            .padding(.vertical, Theme.contentPadding)
        }
        .accessibilityIdentifier("home")
        .task(id: home.signature) { await home.load() }
    }

    private var liveShortcuts: [ChannelSummary] {
        var seen = Set<ChannelRef>()
        return (home.favoriteChannels + home.recentChannels).filter { seen.insert($0.ref).inserted }.prefix(20).map { $0 }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(greeting).font(.largeTitle.weight(.bold))
            Text(summary).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, Theme.contentPadding)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good Morning"
        case 12..<18: "Good Afternoon"
        default: "Good Evening"
        }
    }

    private var summary: String {
        let enabled = library.playlists.filter(\.isEnabled)
        var parts = ["\(library.catalog.channels.count.formatted()) live channels"]
        let movies = enabled.reduce(0) { $0 + $1.movieCount }
        let series = enabled.reduce(0) { $0 + $1.seriesCount }
        if movies > 0 { parts.append("\(movies.formatted()) movies") }
        if series > 0 { parts.append("\(series.formatted()) series") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func posterShelf(_ title: String, entries: [LibraryEntry], id: String) -> some View {
        if !entries.isEmpty {
            Shelf(title: title, count: entries.count, action: ("Show All", { model.navigation.go(.favorites) })) {
                ForEach(entries) { entry in
                    Button { model.open(entry) } label: {
                        PosterCard(title: entry.title, artworkURL: entry.artworkURL, subtitle: entry.subtitle, isFavorite: true,
                                   placeholderSymbol: entry.kind == .series ? "tv" : "film", width: Theme.shelfPosterWidth)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { LibraryEntryMenu(model: model, entry: entry, isHistory: false) }
                }
            }
            .accessibilityIdentifier(id)
        }
    }

    @ViewBuilder
    private func catalogShelf(_ title: String, items: [CatalogItem], id: String) -> some View {
        if !items.isEmpty {
            Shelf(title: title) {
                ForEach(items) { item in
                    Button { model.open(item) } label: {
                        PosterCard(title: item.title, artworkURL: item.artworkURL, subtitle: item.year.map(String.init),
                                   rating: item.rating, isFavorite: library.isFavorite(item.ref),
                                   placeholderSymbol: item.kind == .series ? "tv" : "film", width: Theme.shelfPosterWidth)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { CatalogItemMenu(model: model, item: item) }
                }
            }
            .accessibilityIdentifier(id)
        }
    }

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Your Playlists").font(.title3.weight(.semibold))
                Spacer()
                Button("Manage") { model.navigation.go(.playlists) }.buttonStyle(.link)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 400), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(library.playlists) { playlist in
                    PlaylistSummaryCard(playlist: playlist, job: library.job(for: playlist.id))
                        .onTapGesture { model.navigation.go(.playlists) }
                }
            }
        }
        .padding(.horizontal, Theme.contentPadding)
        .accessibilityIdentifier("home.playlists")
    }
}

/// A Continue Watching card with resume and a context menu.
struct ContinueWatchingCard: View {
    let model: AppModel
    let entry: ProgressEntry
    var width: CGFloat = Theme.shelfLandscapeWidth

    var body: some View {
        Button { model.resume(entry) } label: {
            LandscapeCard(title: entry.kind == .episode ? (entry.subtitle?.components(separatedBy: " · ").first ?? entry.title) : entry.title,
                          subtitle: entry.kind == .episode ? episodeLine : remainingText,
                          artworkURL: entry.artworkURL, progress: entry.fraction,
                          caption: entry.kind == .episode ? remainingText : nil,
                          placeholderSymbol: entry.kind == .episode ? "tv" : "film", width: width)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("continueWatching.item")
        .contextMenu {
            Button("Resume") { model.resume(entry) }
            Button("Play from Beginning") { model.resume(entry, fromBeginning: true) }
            Button(entry.kind == .episode ? "Go to Series" : "Show Details") { model.openDetails(entry) }
            Divider()
            Button("Remove from Continue Watching") { model.library.removeProgress(entry.ref) }
        }
    }

    private var episodeLine: String {
        let code = entry.subtitle?.components(separatedBy: " · ").dropFirst().joined(separator: " · ") ?? ""
        return code.isEmpty ? entry.title : "\(code) — \(entry.title)"
    }

    private var remainingText: String? {
        entry.remaining.map { "\(Theme.duration($0)) left" }
    }
}

/// A history/favorite entry as a landscape card.
struct LibraryEntryCard: View {
    let entry: LibraryEntry
    let library: PlaylistLibrary

    var body: some View {
        LandscapeCard(title: entry.title, subtitle: subtitle, artworkURL: entry.artworkURL,
                      caption: kindCaption, placeholderSymbol: symbol, width: 220,
                      artworkMode: entry.kind == .channel ? .fit : .fill)
    }

    private var subtitle: String? {
        entry.kind == .episode ? entry.subtitle : entry.subtitle
    }

    private var kindCaption: String {
        switch entry.kind {
        case .channel: "Live"
        case .movie: "Movie"
        case .series: "Series"
        case .episode: "Episode"
        }
    }

    private var symbol: String {
        switch entry.kind {
        case .channel: "dot.radiowaves.left.and.right"
        case .movie: "film"
        case .series, .episode: "tv"
        }
    }
}

/// Context menu for a favorite/history entry.
struct LibraryEntryMenu: View {
    let model: AppModel
    let entry: LibraryEntry
    let isHistory: Bool

    var body: some View {
        switch entry.kind {
        case .channel: Button("Play") { model.open(entry) }
        case .movie, .series: Button("Show Details") { model.open(entry) }
        case .episode: Button("Go to Series") { model.open(entry) }
        }
        if let progress = model.library.progress(playlistID: entry.playlistID, key: entry.key), !progress.isFinished,
           progress.position >= model.library.progressPolicy.minimumSeconds {
            Button("Resume") { model.resume(progress) }
        }
        Divider()
        if entry.kind != .episode {
            Button(model.library.favoriteSet.contains(entry.ref) ? "Remove from Favorites" : "Add to Favorites") {
                model.library.toggleFavorite(entry)
            }
        }
        if isHistory {
            Button("Remove from History") { model.library.removeHistoryEntry(entry.ref) }
        }
    }
}

/// Context menu for a movie/series poster.
struct CatalogItemMenu: View {
    let model: AppModel
    let item: CatalogItem

    var body: some View {
        Button("Show Details") { model.open(item) }
        if item.kind == .movie {
            Button("Play") { model.play(.movie(item), resume: nil) }
            if model.library.resumePosition(playlistID: item.playlistID, contentKey: item.key) != nil {
                Button("Play from Beginning") { model.play(.movie(item), resume: false) }
            }
        }
        Divider()
        Button(model.library.isFavorite(item.ref) ? "Remove from Favorites" : "Add to Favorites") {
            model.library.toggleFavorite(LibraryEntry(item))
        }
    }
}

/// Compact playlist status for Home.
struct PlaylistSummaryCard: View {
    let playlist: PlaylistInfo
    let job: ImportJob?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: playlist.kind.symbolName)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(playlist.name).font(.headline).lineLimit(1)
                    Text(playlist.kind.badge).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
                Text(counts).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(status).font(.caption).foregroundStyle(statusColor).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .contentShape(Rectangle())
    }

    private var counts: String {
        var parts = ["\(playlist.channelCount.formatted()) channels"]
        if playlist.movieCount > 0 { parts.append("\(playlist.movieCount.formatted()) movies") }
        if playlist.seriesCount > 0 { parts.append("\(playlist.seriesCount.formatted()) series") }
        return parts.joined(separator: " · ")
    }

    private var status: String {
        if job?.isRunning == true { return "Updating…" }
        if !playlist.isEnabled { return "Disabled" }
        switch playlist.status {
        case .failed: return playlist.lastErrorMessage ?? "Update failed"
        default:
            if let account = playlist.account {
                if account.isExpired { return "Account expired" }
                if let expires = account.expiresAt { return "Active · expires \(expires.formatted(date: .abbreviated, time: .omitted))" }
                return account.status.map { "Account \($0.lowercased())" } ?? "Active"
            }
            if let refreshed = playlist.lastRefreshedAt { return "Updated \(refreshed.formatted(.relative(presentation: .named)))" }
            return "Ready"
        }
    }

    private var statusColor: Color {
        if playlist.status == .failed || playlist.account?.isExpired == true { return .red }
        return .secondary
    }
}
