import SwiftUI
import UniformTypeIdentifiers

/// Shown when the library has no playlists.
struct OnboardingView: View {
    @Bindable var model: AppModel
    @State private var showingFilePicker = false
    @State private var isDropTargeted = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                    .symbolRenderingMode(.hierarchical)
                    .padding(.top, 24)

                VStack(spacing: 6) {
                    Text("Welcome to Streamly")
                        .font(.title2.weight(.semibold))
                    Text("Sign in to your IPTV provider or add your own playlist to start watching. Streamly doesn't include any channels or subscriptions.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 10) {
                    Button {
                        model.xtreamLoginRequest = XtreamLoginRequest()
                    } label: {
                        Label("Xtream Codes Login", systemImage: PlaylistKind.xtream.symbolName)
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("onboarding.xtream")

                    Button {
                        model.editorRequest = EditorRequest(mode: .add)
                    } label: {
                        Label("Import M3U URL", systemImage: "link")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .accessibilityIdentifier("onboarding.importURL")

                    Button {
                        showingFilePicker = true
                    } label: {
                        Label("Import Local M3U File", systemImage: "doc.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .accessibilityIdentifier("onboarding.importFile")
                }
                .frame(maxWidth: 260)

                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc")
                        .font(.title2)
                    Text("Or drop an .m3u / .m3u8 file or link here")
                        .font(.caption)
                }
                .foregroundStyle(isDropTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(maxWidth: 260, minHeight: 84)
                .background {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .foregroundStyle(isDropTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first else { return false }
                    if url.isFileURL {
                        model.editorRequest = EditorRequest(mode: .add, prefillFile: url)
                    } else {
                        model.editorRequest = EditorRequest(mode: .add, prefillURL: url)
                    }
                    return true
                } isTargeted: { isDropTargeted = $0 }

                Text("Your playlists stay on this Mac. Credentials are kept in the Keychain.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("onboarding")
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: UTType.playlistFileTypes) { result in
            if case .success(let url) = result {
                model.editorRequest = EditorRequest(mode: .add, prefillFile: url)
            }
        }
    }
}
