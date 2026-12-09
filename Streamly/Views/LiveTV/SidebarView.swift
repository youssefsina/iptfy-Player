import SwiftUI

/// Main sidebar: media sections, personal library, management and (Debug
/// builds only) developer test streams.
struct SidebarView: View {
    @Bindable var model: AppModel
    @Bindable var navigation: AppNavigation

    private var library: PlaylistLibrary { model.library }

    var body: some View {
        List(selection: $navigation.section) {
            Section {
                row(.home, id: "sidebar.home")
                row(.liveTV, id: "sidebar.liveTV", count: library.catalog.channels.count)
                row(.movies, id: "sidebar.movies", count: library.playlists.filter(\.isEnabled).reduce(0) { $0 + $1.movieCount })
                row(.series, id: "sidebar.series", count: library.playlists.filter(\.isEnabled).reduce(0) { $0 + $1.seriesCount })
                row(.search, id: "sidebar.search")
            }

            Section("Library") {
                row(.continueWatching, id: "sidebar.continueWatching", count: library.continueWatching.count)
                row(.favorites, id: "sidebar.favorites", count: library.favoriteItems.count)
                row(.recents, id: "sidebar.recents")
            }

            Section("Manage") {
                HStack {
                    Label("Playlists", systemImage: AppSection.playlists.symbol)
                    Spacer()
                    if library.jobs.values.contains(where: \.isRunning) {
                        ProgressView().controlSize(.mini)
                    } else if library.playlists.contains(where: { $0.status == .failed }) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                            .help("A playlist has an error")
                    } else if !library.playlists.isEmpty {
                        Text(library.playlists.count, format: .number)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .tag(AppSection.playlists)
                .accessibilityIdentifier("sidebar.playlists")
                row(.settings, id: "sidebar.settings")
            }

            if AppSection.showsDeveloperStreams {
                Section("Developer") {
                    ForEach(TestStream.catalog) { stream in
                        Label(stream.name, systemImage: "waveform")
                            .lineLimit(1)
                            .tag(AppSection.sample(stream.id))
                            .help("Public test stream for checking playback (developer builds only)")
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityIdentifier("sidebar")
    }

    private func row(_ section: AppSection, id: String, count: Int = 0) -> some View {
        HStack {
            Label(section.title, systemImage: section.symbol)
                .lineLimit(1)
            Spacer(minLength: 4)
            if count > 0 {
                Text(count, format: .number)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .tag(section)
        .accessibilityIdentifier(id)
    }
}

/// Live TV's own category column: All / Favorites / Recently Watched, then
/// each playlist's groups.
struct LiveCategoryColumn: View {
    @Bindable var liveTV: LiveTVViewModel
    @State private var collapsedPlaylists: Set<UUID> = []

    private var library: PlaylistLibrary { liveTV.library }

    var body: some View {
        List(selection: $liveTV.selection) {
            Section {
                row("All Channels", systemImage: "square.grid.2x2", count: library.catalog.channels.count)
                    .tag(LiveTVSection.all)
                    .accessibilityIdentifier("live.all")
                row("Favorites", systemImage: "star", count: liveTV.favoritesCount)
                    .tag(LiveTVSection.favorites)
                    .accessibilityIdentifier("live.favorites")
                row("Recently Watched", systemImage: "clock.arrow.circlepath", count: liveTV.recentsCount)
                    .tag(LiveTVSection.recents)
                    .accessibilityIdentifier("live.recents")
            }
            ForEach(library.playlists.filter { $0.isEnabled }) { playlist in
                if let groups = library.catalog.groups[playlist.id], !groups.isEmpty {
                    Section(isExpanded: expansion(for: playlist.id)) {
                        ForEach(groups) { group in
                            row(group.displayName, systemImage: "folder", count: group.channelCount)
                                .tag(LiveTVSection.group(group.id))
                                .help(group.displayName)
                        }
                    } header: {
                        Text(playlist.name)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityIdentifier("live.categories")
        .overlay(alignment: .bottom) {
            if library.isLoadingCatalog {
                ProgressView("Loading channels…")
                    .controlSize(.small)
                    .padding(8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 8)
            }
        }
    }

    private func row(_ title: String, systemImage: String, count: Int) -> some View {
        HStack {
            Label(title, systemImage: systemImage).lineLimit(1)
            Spacer(minLength: 4)
            if count > 0 {
                Text(count, format: .number).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private func expansion(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { !collapsedPlaylists.contains(id) },
            set: { expanded in
                if expanded { collapsedPlaylists.remove(id) } else { collapsedPlaylists.insert(id) }
            }
        )
    }
}
