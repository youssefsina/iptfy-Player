import SwiftUI

/// Middle column when "Playlists" is selected: add, edit, delete, refresh,
/// enable/disable, with live import status.
struct PlaylistsScreen: View {
    @Bindable var model: AppModel
    @State private var pendingDelete: PlaylistInfo?
    @State private var connectionTest: ConnectionTestViewModel?

    private var library: PlaylistLibrary { model.library }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Playlists").font(.title3.weight(.semibold))
                Spacer()
                Button {
                    model.editorRequest = EditorRequest(mode: .add)
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("Add a playlist (⌘N)")
                .accessibilityIdentifier("playlists.add")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()

            if library.playlists.isEmpty {
                OnboardingView(model: model)
            } else {
                List {
                    ForEach(library.playlists) { playlist in
                        PlaylistRow(
                            playlist: playlist,
                            job: library.job(for: playlist.id),
                            onToggleEnabled: { enabled in Task { await library.setEnabled(playlist.id, enabled) } }
                        )
                        .contextMenu { menu(for: playlist) }
                        .accessibilityIdentifier("playlist.row")
                    }
                }
                .listStyle(.inset)
                .accessibilityIdentifier("playlists.list")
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
            Text("Its \(playlist.channelCount.formatted()) channels, favorites and history will be removed. Other playlists aren't affected.")
        }
    }

    @ViewBuilder
    private func menu(for playlist: PlaylistInfo) -> some View {
        let running = library.job(for: playlist.id)?.isRunning == true
        if running {
            Button("Cancel Import") { library.cancelImport(playlist.id) }
        } else {
            Button("Refresh") { library.refresh(playlist.id) }
        }
        Button("Edit…") { model.editorRequest = EditorRequest(mode: .edit(playlist.id)) }
        if playlist.kind != .m3uFile, let url = library.remoteURL(for: playlist.id) {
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
                Text(playlist.name)
                    .font(.headline)
                    .lineLimit(1)
                    .foregroundStyle(playlist.isEnabled ? .primary : .secondary)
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
            HStack(spacing: 8) {
                Label("\(playlist.channelCount.formatted()) channels", systemImage: "tv")
                Label("\(playlist.groupCount.formatted()) groups", systemImage: "folder")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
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
