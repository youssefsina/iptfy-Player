import SwiftUI

/// Middle column when "Playlists" is selected: add, edit, delete, refresh,
/// enable/disable, with live import status.
struct PlaylistsScreen: View {
    @Bindable var model: AppModel
    @State private var pendingDelete: PlaylistInfo?
    @State private var connectionTest: ConnectionTestViewModel?
    @State private var selection: UUID?

    private var library: PlaylistLibrary { model.library }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Playlists").font(.title3.weight(.semibold))
                Spacer()
                Menu {
                    Button("Xtream Codes Login…") { model.xtreamLoginRequest = XtreamLoginRequest() }
                        .accessibilityIdentifier("playlists.add.xtream")
                    Button("M3U URL or File…") { model.editorRequest = EditorRequest(mode: .add) }
                        .accessibilityIdentifier("playlists.add.m3u")
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .fixedSize()
                .help("Add an Xtream Codes account (⇧⌘N) or an M3U playlist (⌘N)")
                .accessibilityIdentifier("playlists.add")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()

            if library.playlists.isEmpty {
                OnboardingView(model: model)
            } else {
                List(selection: $selection) {
                    ForEach(library.playlists) { playlist in
                        PlaylistRow(
                            playlist: playlist,
                            job: library.job(for: playlist.id),
                            onToggleEnabled: { enabled in Task { await library.setEnabled(playlist.id, enabled) } }
                        )
                        .tag(playlist.id)
                        .contextMenu { menu(for: playlist) }
                        .accessibilityIdentifier("playlist.row")
                    }
                }
                .listStyle(.inset)
                .accessibilityIdentifier("playlists.list")

                if let selected = selectedXtream {
                    Divider()
                    ScrollView {
                        XtreamAccountDetailsView(
                            playlist: selected,
                            job: library.job(for: selected.id),
                            onEdit: { model.xtreamLoginRequest = XtreamLoginRequest(playlistID: selected.id) },
                            onReconnect: { await library.reconnect(selected.id) },
                            onRefresh: { library.refresh(selected.id) }
                        )
                        .id(selected.id)
                    }
                    .frame(maxHeight: 540)
                }
            }
        }
        .sheet(item: $connectionTest) { test in
            ConnectionTestSheet(viewModel: test)
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.name ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { playlist in
            Button("Delete", role: .destructive) {
                Task { await library.delete(playlist.id) }
            }
            .accessibilityIdentifier("playlists.confirmDelete")
        } message: { playlist in
            Text(playlist.kind == .xtream
                 ? "Its \(playlist.channelCount.formatted()) channels, movie and series catalog, favorites, history and the saved login will be removed. Other playlists aren't affected."
                 : "Its \(playlist.channelCount.formatted()) channels, favorites and history will be removed. Other playlists aren't affected.")
        }
    }

    /// The selected playlist, or the only Xtream one, when it's an Xtream account.
    private var selectedXtream: PlaylistInfo? {
        if let selection, let playlist = library.playlist(selection) {
            return playlist.kind == .xtream ? playlist : nil
        }
        let xtream = library.playlists.filter { $0.kind == .xtream }
        return xtream.count == 1 && library.playlists.count == 1 ? xtream[0] : nil
    }

    @ViewBuilder
    private func menu(for playlist: PlaylistInfo) -> some View {
        let running = library.job(for: playlist.id)?.isRunning == true
        if running {
            Button("Cancel Import") { library.cancelImport(playlist.id) }
        } else {
            Button("Refresh") { library.refresh(playlist.id) }
        }
        if playlist.kind == .xtream {
            Button("Edit Credentials…") { model.xtreamLoginRequest = XtreamLoginRequest(playlistID: playlist.id) }
            Button("Test & Reconnect") { Task { await library.reconnect(playlist.id) } }
            Button("Show Account Details") { selection = playlist.id }
        } else {
            Button("Edit…") { model.editorRequest = EditorRequest(mode: .edit(playlist.id)) }
        }
        if playlist.kind != .m3uFile, playlist.kind != .xtream, let url = library.remoteURL(for: playlist.id) {
            Button("Test Connection…") {
                connectionTest = ConnectionTestViewModel(url: url, tester: model.environment.connectionTester)
            }
        }
        Button(playlist.isEnabled ? "Disable" : "Enable") {
            Task { await library.setEnabled(playlist.id, !playlist.isEnabled) }
        }
        Divider()
        Button("Delete…", role: .destructive) { pendingDelete = playlist }
    }
}

struct PlaylistRow: View {
    let playlist: PlaylistInfo
    let job: ImportJob?
    var onToggleEnabled: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: playlist.kind.symbolName)
                .font(.title3)
                .foregroundStyle(playlist.isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .frame(width: 24)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(playlist.name)
                        .font(.headline)
                        .lineLimit(1)
                        .foregroundStyle(playlist.isEnabled ? .primary : .secondary)
                    KindBadge(kind: playlist.kind)
                    if playlist.account?.isExpired == true {
                        Text("Expired")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("playlist.expired")
                    }
                }
                Text(playlist.sourceHint.isEmpty ? playlist.kind.displayName : "\(playlist.kind.displayName) · \(playlist.sourceHint)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                statusLine
            }
            Spacer(minLength: 4)
            Toggle("Enabled", isOn: Binding(get: { playlist.isEnabled }, set: { onToggleEnabled($0) }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .help(playlist.isEnabled ? "Disable: hide its channels without deleting them" : "Enable")
                .accessibilityIdentifier("playlist.enabled")
        }
        .padding(.vertical, 4)
    }

    private var xtreamCounts: String {
        var parts = ["\(playlist.channelCount.formatted()) channels", "\(playlist.groupCount.formatted()) groups"]
        if playlist.movieCount > 0 { parts.append("\(playlist.movieCount.formatted()) movies") }
        if playlist.seriesCount > 0 { parts.append("\(playlist.seriesCount.formatted()) series") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var statusLine: some View {
        if let job, case .running(let phase) = job.state {
            VStack(alignment: .leading, spacing: 3) {
                if let fraction = phase.fraction {
                    ProgressView(value: fraction).controlSize(.small)
                } else {
                    ProgressView().progressViewStyle(.linear).controlSize(.small)
                }
                Text(phase.label).font(.caption).foregroundStyle(.secondary)
            }
        } else if playlist.status == .failed, let message = playlist.lastErrorMessage {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(3)
                .accessibilityIdentifier("playlist.error")
        } else {
            if playlist.kind == .xtream {
                // Four counts: one line of text so nothing wraps mid-word.
                Text(xtreamCounts)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .accessibilityIdentifier("playlist.counts")
            } else {
                HStack(spacing: 8) {
                    Label("\(playlist.channelCount.formatted()) channels", systemImage: "tv")
                    Label("\(playlist.groupCount.formatted()) groups", systemImage: "folder")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }
            Group {
                if let refreshed = playlist.lastRefreshedAt {
                    Text("Updated \(refreshed, format: .relative(presentation: .named))")
                } else if let message = playlist.lastErrorMessage {
                    Text(message)
                } else {
                    Text("Not imported yet")
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }
}

/// Small provider-type tag ("Xtream", "M3U", "File", "Stream").
struct KindBadge: View {
    let kind: PlaylistKind

    var body: some View {
        Text(kind.badge)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(kind == .xtream ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(kind == .xtream ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)))
            .accessibilityLabel(kind.displayName)
            .accessibilityIdentifier("playlist.kind")
    }
}
