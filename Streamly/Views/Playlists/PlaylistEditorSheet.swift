import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// .m3u / .m3u8 (and whatever types the system maps them to).
    static var playlistFileTypes: [UTType] {
        var types: [UTType] = [.m3uPlaylist]
        for ext in ["m3u", "m3u8"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) { types.append(type) }
        }
        return types
    }
}

struct PlaylistEditorSheet: View {
    @State var viewModel: PlaylistEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showingFilePicker = false
    @FocusState private var focusedField: Field?

    private enum Field { case name, url }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(symbol: "list.bullet.rectangle", title: viewModel.title,
                        subtitle: "An M3U playlist from your provider, by link or file.")

            if let job = viewModel.visibleJob {
                ImportStatusView(job: job, viewModel: viewModel)
                    .padding(.horizontal, 20)
            } else {
                form
            }

            Divider().padding(.top, 16)
            buttons
                .padding(16)
        }
        .frame(width: 520)
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: UTType.playlistFileTypes) { result in
            if case .success(let url) = result { viewModel.chooseFile(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard viewModel.visibleJob == nil, let url = urls.first else { return false }
            if url.isFileURL { viewModel.chooseFile(url) } else { viewModel.urlText = url.absoluteString; viewModel.sourceType = .url }
            return true
        }
        .onAppear { focusedField = viewModel.sourceType == .url && viewModel.urlText.isEmpty ? .url : .name }
        .sheet(item: $viewModel.connectionTest) { test in
            ConnectionTestSheet(viewModel: test)
        }
    }

    private var form: some View {
        Form {
            TextField("Name", text: $viewModel.name, prompt: Text(viewModel.resolvedName))
                .focused($focusedField, equals: .name)
                .accessibilityIdentifier("editor.name")

            Picker("Source", selection: $viewModel.sourceType) {
                ForEach(PlaylistEditorViewModel.SourceType.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("editor.sourceType")

            if viewModel.sourceType == .url {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("M3U URL", text: $viewModel.urlText, prompt: Text("https://provider.example/playlist.m3u"))
                        .focused($focusedField, equals: .url)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        .onSubmit(submit)
                        .accessibilityIdentifier("editor.url")
                    if let message = viewModel.urlMessage {
                        Label(message, systemImage: viewModel.urlIsInsecureWarning ? "lock.open" : "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(viewModel.urlIsInsecureWarning ? .orange : .red)
                            .accessibilityIdentifier("editor.urlMessage")
                    }
                    Text("The URL is stored in your Keychain. Only the server name is shown in the app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if viewModel.xtreamLink != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Use the Xtream Codes API (recommended)", isOn: $viewModel.useXtreamAPI)
                            .accessibilityIdentifier("editor.useXtream")
                        Text(viewModel.useXtreamAPI
                             ? "This is an Xtream Codes link. iptfy Player signs in with the same server, username and password and loads live TV, movies and series through the provider's API, which keeps working when the provider refuses the M3U download (for example HTTP 884)."
                             : "iptfy Player will download the M3U file from this link.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("editor.xtreamNotice")
                    }
                }
            } else {
                LabeledContent("File") {
                    HStack {
                        Text(viewModel.fileURL?.lastPathComponent ?? "No file selected")
                            .foregroundStyle(viewModel.fileURL == nil ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose…") { showingFilePicker = true }
                            .accessibilityIdentifier("editor.chooseFile")
                    }
                }
                Text("Choose or drop an .m3u or .m3u8 file. iptfy Player keeps read-only access so you can refresh it later.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = viewModel.submitError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(minHeight: viewModel.xtreamLink == nil ? 230 : 330)
    }

    @ViewBuilder
    private var buttons: some View {
        HStack {
            if let job = viewModel.visibleJob {
                switch job.state {
                case .running:
                    Spacer()
                    Button("Cancel Import", role: .cancel) { viewModel.cancelImport() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("editor.cancelImport")
                case .finished:
                    Spacer()
                    Button("Done") { close() }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("editor.done")
                case .failed:
                    recoveryButtons
                case .cancelled:
                    recoveryButtons
                }
            } else {
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("editor.cancel")
                Button(viewModel.mode == .add ? "Import" : "Save", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!viewModel.canSubmit && viewModel.attemptedSubmit)
                    .accessibilityIdentifier("editor.submit")
            }
        }
    }

    @ViewBuilder
    private var recoveryButtons: some View {
        Button("Close") { close() }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("editor.close")
        Spacer()
        if viewModel.canTestConnection {
            Button("Test Connection") { viewModel.testConnection() }
                .accessibilityIdentifier("editor.testConnection")
        }
        Button("Edit Source") { viewModel.backToForm() }
            .accessibilityIdentifier("editor.editSource")
        if viewModel.canSwitchToXtream {
            Button("Retry") { viewModel.retry() }
                .accessibilityIdentifier("editor.retry")
            Button("Use Xtream API") { viewModel.switchToXtream() }
                .keyboardShortcut(.defaultAction)
                .help("Sign in to this provider's Xtream Codes API with the same account instead of downloading the M3U file")
                .accessibilityIdentifier("editor.switchToXtream")
        } else {
            Button("Retry") { viewModel.retry() }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("editor.retry")
        }
    }

    private func submit() {
        if viewModel.submit() { dismiss() }
    }

    private func close() {
        Task {
            await viewModel.dismiss()
            dismiss()
        }
    }
}

/// Progress, then summary or error, for the import the sheet started.
struct ImportStatusView: View {
    let job: ImportJob
    let viewModel: PlaylistEditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch job.state {
            case .running(let phase):
                Text("Importing “\(viewModel.resolvedName)”").font(.headline)
                if let fraction = phase.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                Text(phase.label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("import.phase")
            case .finished(let summary):
                Label("Import complete", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Text(summary.description)
                    .accessibilityIdentifier("import.summary")
                if summary.skippedCount > 0 {
                    Text("Skipped entries were missing a stream address or used an unsupported/unsafe URL.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .failed(let message, _):
                Label("Import failed", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(message)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("import.error")
                if let diagnostics = job.diagnostics {
                    DiagnosticsDisclosure(diagnostics: diagnostics)
                }
            case .cancelled:
                Label("Import cancelled", systemImage: "xmark.circle")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("import.cancelled")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
    }
}
