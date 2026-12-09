import SwiftUI

/// Sign in to an Xtream Codes–compatible provider (add or edit an account).
struct XtreamLoginSheet: View {
    @State var viewModel: XtreamLoginViewModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?

    private enum Field { case name, server, username, password }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: PlaylistKind.xtream.symbolName)
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text(viewModel.title)
                    .font(.title2.weight(.semibold))
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 8)

            form
            status
                .padding(.horizontal, 20)

            Divider().padding(.top, 12)
            buttons.padding(16)
        }
        .frame(width: 520)
        .onAppear { focusedField = viewModel.serverText.isEmpty ? .server : .password }
    }

    private var editable: Bool { !viewModel.isBusy && !viewModel.isFinished }

    private var form: some View {
        Form {
            TextField("Name", text: $viewModel.name, prompt: Text(viewModel.resolvedName))
                .focused($focusedField, equals: .name)
                .accessibilityIdentifier("xtream.name")

            VStack(alignment: .leading, spacing: 4) {
                TextField("Server URL", text: $viewModel.serverText, prompt: Text("http://provider.example.com:8080"))
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .server)
                    .onChange(of: viewModel.serverText) { _, _ in viewModel.serverTextChanged() }
                    .accessibilityIdentifier("xtream.server")
                if let message = viewModel.serverMessage {
                    Label(message, systemImage: viewModel.serverIsInsecure ? "lock.open.fill" : "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(viewModel.serverIsInsecure ? AnyShapeStyle(.orange) : AnyShapeStyle(.red))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(viewModel.serverIsInsecure ? "xtream.httpWarning" : "xtream.serverError")
                }
            }

            TextField("Username", text: $viewModel.username)
                .textContentType(.username)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .username)
                .accessibilityIdentifier("xtream.username")

            HStack(spacing: 6) {
                Group {
                    if viewModel.showsPassword {
                        TextField("Password", text: $viewModel.password)
                            .accessibilityIdentifier("xtream.passwordVisible")
                    } else {
                        SecureField("Password", text: $viewModel.password)
                            .accessibilityIdentifier("xtream.password")
                    }
                }
                .textContentType(.password)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .password)
                .onSubmit { viewModel.submit() }

                Button {
                    viewModel.showsPassword.toggle()
                } label: {
                    Image(systemName: viewModel.showsPassword ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .help(viewModel.showsPassword ? "Hide password" : "Show password")
                .accessibilityLabel(viewModel.showsPassword ? "Hide password" : "Show password")
                .accessibilityIdentifier("xtream.togglePassword")
            }
            if let message = viewModel.credentialsMessage {
                Text(message).font(.caption).foregroundStyle(.red)
            }

            Text("Use only an account you're authorized to use. Your username and password are stored in your Mac's Keychain and sent only to this server.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
        .disabled(!editable)
    }

    @ViewBuilder
    private var status: some View {
        let phase = viewModel.phase
        if phase != .idle {
            HStack(alignment: .top, spacing: 10) {
                Group {
                    if phase.isBusy {
                        ProgressView().controlSize(.small)
                    } else if phase.isError {
                        Image(systemName: icon(for: phase)).foregroundStyle(.orange)
                    } else if case .success = phase {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(phase.title)
                        .font(.callout.weight(.semibold))
                        .accessibilityIdentifier("xtream.status")
                    if let detail = phase.detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("xtream.statusDetail")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func icon(for phase: XtreamLoginViewModel.Phase) -> String {
        switch phase {
        case .authenticationFailed: "person.crop.circle.badge.xmark"
        case .accountExpired: "calendar.badge.exclamationmark"
        case .accountDisabled: "nosign"
        case .timeout: "clock.badge.exclamationmark"
        case .serverUnavailable: "wifi.exclamationmark"
        default: "exclamationmark.triangle.fill"
        }
    }

    private var buttons: some View {
        HStack {
            Button("Test Connection") { viewModel.testConnection() }
                .disabled(!viewModel.canSubmit)
                .accessibilityIdentifier("xtream.test")
            Spacer()
            if viewModel.isBusy {
                Button("Stop") { viewModel.cancel() }
                    .accessibilityIdentifier("xtream.stop")
            }
            Button(viewModel.isFinished ? "Done" : "Cancel") {
                Task {
                    if !viewModel.isFinished { await viewModel.dismiss() }
                    dismiss()
                }
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("xtream.cancel")
            if !viewModel.isFinished {
                Button(viewModel.submitTitle) { viewModel.submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!viewModel.canSubmit)
                    .accessibilityIdentifier("xtream.submit")
            }
        }
    }
}
