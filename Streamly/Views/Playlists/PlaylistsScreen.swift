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
        Group {
            if library.playlists.isEmpty {
                OnboardingView(model: model)
            } else {
                GeometryReader { proxy in
                    if proxy.size.width >= 820 {
                        HStack(spacing: 0) {
                            playlistList
                                .frame(width: min(460, max(340, proxy.size.width * 0.42)))
                            Divider()
                            detailPanel
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    } else {
                        VStack(spacing: 0) {
                            playlistList
                            if selectedXtream != nil {
                                Divider()
                                detailPanel.frame(maxHeight: proxy.size.height * 0.55)
                            }
                        }
                    }
                }
            }
        }
        .background(AppColors.background)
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

    private var playlistList: some View {
        List(selection: $selection) {
            ForEach(library.playlists) { playlist in
                PlaylistRow(
                    playlist: playlist,
                    job: library.job(for: playlist.id),
                    isSelected: selection == playlist.id,
                    onToggleEnabled: { enabled in Task { await library.setEnabled(playlist.id, enabled) } }
                )
                .tag(playlist.id)
                .listRowSeparator(.hidden)
                .contextMenu { menu(for: playlist) }
                .accessibilityIdentifier("playlist.row")
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("playlists.list")
    }

    @ViewBuilder
    private var detailPanel: some View {
        if let selected = selectedXtream {
            ScrollView {
                XtreamAccountDetailsView(
                    playlist: selected,
                    job: library.job(for: selected.id),
                    onEdit: { model.xtreamLoginRequest = XtreamLoginRequest(playlistID: selected.id) },
                    onReconnect: { await library.reconnect(selected.id) },
                    onRefresh: { library.refresh(selected.id) }
                )
                .frame(maxWidth: AppSpacing.readableWidth, alignment: .leading)
                .id(selected.id)
            }
        } else if let selection, let playlist = library.playlist(selection) {
            PlaylistSummaryPanel(playlist: playlist, job: library.job(for: playlist.id),
                                 onEdit: { model.editorRequest = EditorRequest(mode: .edit(playlist.id)) },
                                 onRefresh: { library.refresh(playlist.id) })
        } else {
            EmptyStateView(symbol: "sidebar.right", title: "Select a Playlist",
                           message: "Choose a playlist to see its details. Right-click a playlist for more actions.")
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
    var isSelected = false
    var onToggleEnabled: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: playlist.kind.symbolName)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(playlist.isEnabled ? AppColors.accent : AppColors.textTertiary)
                .frame(width: 34, height: 34)
                .background(AppColors.accent.opacity(playlist.isEnabled ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(playlist.name)
                        .font(AppTypography.bodyEmphasized)
                        .lineLimit(1)
                        .foregroundStyle(playlist.isEnabled ? AppColors.textPrimary : AppColors.textSecondary)
                    KindBadge(kind: playlist.kind)
                    if playlist.account?.isExpired == true {
                        Text("Expired")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("playlist.expired")
                    }
                }
                Text(playlist.sourceHint.isEmpty ? playlist.kind.displayName : "\(playlist.kind.displayName) · \(playlist.sourceHint)")
                    .font(AppTypography.metadata)
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
                statusLine
            }
            Spacer(minLength: 4)
            Toggle(isOn: Binding(get: { playlist.isEnabled }, set: { onToggleEnabled($0) })) {
                Text(playlist.isEnabled ? "On" : "Off")
                    .font(AppTypography.metadata)
                    .foregroundStyle(AppColors.textSecondary)
                    .frame(minWidth: 20, alignment: .trailing)
            }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .fixedSize()
                .accessibilityLabel("Enabled")
                .help(playlist.isEnabled ? "Disable: hide its channels without deleting them" : "Enable")
                .accessibilityIdentifier("playlist.enabled")
        }
        .padding(AppSpacing.sm)
        .background(AppColors.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .strokeBorder(isSelected ? AppColors.accent : AppColors.border.opacity(0.6), lineWidth: isSelected ? 1.5 : 0.5)
        }
        .padding(.vertical, 2)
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

/// Details of a non-Xtream playlist (counts and status; never its URL,
/// which may carry credentials).
struct PlaylistSummaryPanel: View {
    let playlist: PlaylistInfo
    let job: ImportJob?
    var onEdit: () -> Void
    var onRefresh: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                HStack(spacing: AppSpacing.xs) {
                    Image(systemName: playlist.kind.symbolName).foregroundStyle(AppColors.accent)
                    Text(playlist.name).font(AppTypography.panelTitle).lineLimit(1).accessibilityAddTraits(.isHeader)
                    KindBadge(kind: playlist.kind)
                }
                HStack(spacing: AppSpacing.xs) {
                    Button("Edit…", action: onEdit).buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("playlist.edit")
                    Button("Refresh", action: onRefresh).buttonStyle(SecondaryButtonStyle())
                        .disabled(job?.isRunning == true)
                        .accessibilityIdentifier("playlist.refresh")
                }
                Grid(alignment: .leading, horizontalSpacing: AppSpacing.md, verticalSpacing: 6) {
                    row("Type", playlist.kind.displayName)
                    if !playlist.sourceHint.isEmpty { row("Source", playlist.sourceHint) }
                    row("Channels", playlist.channelCount.formatted())
                    row("Groups", playlist.groupCount.formatted())
                    if playlist.movieCount > 0 { row("Movies", playlist.movieCount.formatted()) }
                    row("Status", playlist.isEnabled ? "Enabled" : "Disabled")
                    row("Last updated", playlist.lastRefreshedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Not imported yet")
                }
                .font(AppTypography.body)
                if playlist.status == .failed, let message = playlist.lastErrorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(AppTypography.secondary).foregroundStyle(AppColors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(AppSpacing.lg)
            .frame(maxWidth: AppSpacing.readableWidth, alignment: .leading)
        }
        .accessibilityIdentifier("playlist.summary")
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(AppColors.textSecondary).gridColumnAlignment(.trailing)
            Text(value).foregroundStyle(AppColors.textPrimary).lineLimit(2).textSelection(.enabled)
        }
    }
}
