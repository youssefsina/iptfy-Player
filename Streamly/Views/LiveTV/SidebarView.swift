import SwiftUI

/// Left column: library sections, categories per playlist, management, samples.
struct SidebarView: View {
    @Bindable var liveTV: LiveTVViewModel
    var onAddPlaylist: () -> Void
    @State private var collapsedPlaylists: Set<UUID> = []

    private var library: PlaylistLibrary { liveTV.library }

    var body: some View {
        List(selection: $liveTV.selection) {
            Section("Library") {
                row("All Channels", systemImage: "square.grid.2x2", count: library.catalog.channels.count)
                    .tag(LiveTVSection.all)
                    .accessibilityIdentifier("sidebar.all")
                row("Favorites", systemImage: "star", count: liveTV.favoritesCount)
                    .tag(LiveTVSection.favorites)
                    .accessibilityIdentifier("sidebar.favorites")
                row("Recently Watched", systemImage: "clock.arrow.circlepath", count: liveTV.recentsCount)
                    .tag(LiveTVSection.recents)
                    .accessibilityIdentifier("sidebar.recents")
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

            Section("Manage") {
                HStack {
                    Label("Playlists", systemImage: "list.bullet.rectangle")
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
                .tag(LiveTVSection.playlists)
                .accessibilityIdentifier("sidebar.playlists")
            }

            Section("Samples") {
                ForEach(TestStream.catalog) { stream in
                    Label(stream.name, systemImage: "dot.radiowaves.left.and.right")
                        .tag(LiveTVSection.sample(stream.id))
                        .help("Public test stream for checking playback")
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityIdentifier("sidebar")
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
            Label(title, systemImage: systemImage)
                .lineLimit(1)
            Spacer(minLength: 4)
            if count > 0 {
                Text(count, format: .number)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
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
