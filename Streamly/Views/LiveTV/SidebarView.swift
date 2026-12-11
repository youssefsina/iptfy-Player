import SwiftUI

/// Main sidebar: Discover, Library, Manage and (Debug builds only)
/// developer test streams. Native source list on the sidebar token color.
struct SidebarView: View {
    @Bindable var model: AppModel
    @Bindable var navigation: AppNavigation

    private var library: PlaylistLibrary { model.library }
    private var enabled: [PlaylistInfo] { library.playlists.filter(\.isEnabled) }

    var body: some View {
        List(selection: $navigation.section) {
            Section("Discover") {
                row(.home, id: "sidebar.home")
                row(.liveTV, id: "sidebar.liveTV", count: library.catalog.channels.count)
                row(.guide, id: "sidebar.guide")
                row(.movies, id: "sidebar.movies", count: enabled.reduce(0) { $0 + $1.movieCount })
                row(.series, id: "sidebar.series", count: enabled.reduce(0) { $0 + $1.seriesCount })
                row(.search, id: "sidebar.search")
            }

            Section("Library") {
                row(.continueWatching, id: "sidebar.continueWatching", count: library.continueWatching.count)
                row(.favorites, id: "sidebar.favorites", count: library.favoriteItems.count)
                row(.recents, id: "sidebar.recents")
            }

            Section("Manage") {
                HStack(spacing: AppSpacing.xs) {
                    Label(AppSection.playlists.title, systemImage: AppSection.playlists.symbol)
                    Spacer(minLength: AppSpacing.xxs)
                    if library.jobs.values.contains(where: \.isRunning) {
                        ProgressView().controlSize(.mini)
                            .accessibilityLabel("Updating")
                    } else if library.playlists.contains(where: { $0.status == .failed }) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppColors.warning)
                            .help("A playlist has an error")
                            .accessibilityLabel("A playlist has an error")
                    } else if !library.playlists.isEmpty {
                        countText(library.playlists.count)
                    }
                }
                .tag(AppSection.playlists)
                .accessibilityIdentifier("sidebar.playlists")
                row(.settings, id: "sidebar.settings")
            }

            if AppSection.showsDeveloperStreams && !LaunchOptions.showcase {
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
        .scrollContentBackground(.hidden)
        .background(AppColors.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            BrandLockup()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppSpacing.md)
                .padding(.top, AppSpacing.xxs)
                .padding(.bottom, AppSpacing.xs)
        }
        .accessibilityIdentifier("sidebar")
    }

    private func row(_ section: AppSection, id: String, count: Int = 0) -> some View {
        HStack(spacing: AppSpacing.xs) {
            Label(section.title, systemImage: section.symbol)
                .lineLimit(1)
            Spacer(minLength: AppSpacing.xxs)
            if count > 0 { countText(count) }
        }
        .tag(section)
        .accessibilityIdentifier(id)
    }

    private func countText(_ count: Int) -> some View {
        Text(count, format: .number)
            .font(AppTypography.metadata)
            .monospacedDigit()
            .foregroundStyle(AppColors.textTertiary)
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
                CountedRow(title: "All Channels", symbol: "square.grid.2x2", count: library.catalog.channels.count)
                    .tag(LiveTVSection.all)
                    .accessibilityIdentifier("live.all")
                CountedRow(title: "Favorites", symbol: "star", count: liveTV.favoritesCount)
                    .tag(LiveTVSection.favorites)
                    .accessibilityIdentifier("live.favorites")
                CountedRow(title: "Recently Watched", symbol: "clock.arrow.circlepath", count: liveTV.recentsCount)
                    .tag(LiveTVSection.recents)
                    .accessibilityIdentifier("live.recents")
            }
            ForEach(library.playlists.filter { $0.isEnabled }) { playlist in
                if let groups = library.catalog.groups[playlist.id], !groups.isEmpty {
                    Section(isExpanded: expansion(for: playlist.id)) {
                        ForEach(groups) { group in
                            CountedRow(title: group.displayName, symbol: nil, count: group.channelCount)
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
        .scrollContentBackground(.hidden)
        .background(AppColors.sidebar)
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

    private func expansion(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { !collapsedPlaylists.contains(id) },
            set: { expanded in
                if expanded { collapsedPlaylists.remove(id) } else { collapsedPlaylists.insert(id) }
            }
        )
    }
}
