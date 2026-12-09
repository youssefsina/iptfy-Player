import AppKit
import SwiftUI

/// Shows the result of "Test Connection": each check, a conclusion with the
/// next step, and sanitized technical details that can be copied.
struct ConnectionTestSheet: View {
    @State var viewModel: ConnectionTestViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connection Test").font(.title2.weight(.semibold))
                Text(viewModel.serverDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 12)

            ScrollView {
                content
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 220, maxHeight: 460)

            Divider()
            HStack {
                if let report = viewModel.report {
                    Button("Copy Report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report.text, forType: .string)
                    }
                    .help("Copies the results without any credentials")
                    .accessibilityIdentifier("connectionTest.copy")
                    Button("Test Again") { Task { await viewModel.run() } }
                        .accessibilityIdentifier("connectionTest.again")
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("connectionTest.done")
            }
            .padding(16)
        }
        .frame(width: 560)
        .task { await viewModel.run() }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .running:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Contacting the server…").foregroundStyle(.secondary)
            }
            .padding(.vertical, 20)
            .accessibilityIdentifier("connectionTest.running")
        case .finished(let report):
            VStack(alignment: .leading, spacing: 14) {
                ForEach(report.items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        LevelIcon(level: item.level)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.headline)
                            Text(item.detail).textSelection(.enabled)
                        }
                    }
                }
                GroupBox {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        LevelIcon(level: report.conclusionLevel)
                        Text(report.conclusion)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("connectionTest.conclusion")
                        Spacer(minLength: 0)
                    }
                    .padding(4)
                }
                if let diagnostics = report.diagnostics {
                    DiagnosticsDisclosure(diagnostics: diagnostics)
                }
            }
            .padding(.bottom, 12)
        }
    }
}

struct LevelIcon: View {
    let level: ConnectionReport.Level

    var body: some View {
        switch level {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .info: Image(systemName: "info.circle.fill").foregroundStyle(.blue)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .failure: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }
}

/// "Technical Details" disclosure with the sanitized request report.
struct DiagnosticsDisclosure: View {
    let diagnostics: ImportDiagnostics
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView {
                    Text(diagnostics.report)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("diagnostics.report")
                }
                .frame(maxHeight: 170)
                HStack {
                    Text("Credentials and full addresses are never included.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy Details") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(diagnostics.report, forType: .string)
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("diagnostics.copy")
                }
            }
            .padding(.top, 6)
        } label: {
            // On macOS only the chevron toggles a DisclosureGroup; make the
            // title clickable too.
            Button {
                withAnimation { expanded.toggle() }
            } label: {
                Text("Technical Details").font(.callout.weight(.medium))
            }
            .buttonStyle(.plain)
        }
        .accessibilityIdentifier("diagnostics.disclosure")
    }
}
