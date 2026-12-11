import SwiftUI
import UniformTypeIdentifiers

/// Shown when the library has no playlists.
struct OnboardingView: View {
    @Bindable var model: AppModel
    @State private var showingFilePicker = false
    @State private var isDropTargeted = false

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.xxl) {
                VStack(spacing: AppSpacing.sm) {
                    BrandMark(size: 72)
                        .accessibilityHidden(true)
                    Text("Welcome to iptfy Player")
                        .font(AppTypography.pageTitle)
                        .foregroundStyle(AppColors.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text("iptfy Player is a player for the IPTV service you already have. It doesn't include any channels, movies or subscriptions. Add your provider's account or playlist to start watching.")
                        .font(AppTypography.body)
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, AppSpacing.xxl)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 260), spacing: AppSpacing.md)], spacing: AppSpacing.md) {
                    OnboardingOption(symbol: PlaylistKind.xtream.symbolName, title: "Xtream Codes Login",
                                     message: "Sign in with the server, username and password from your provider.",
                                     isPrimary: true, identifier: "onboarding.xtream") {
                        model.xtreamLoginRequest = XtreamLoginRequest()
                    }
                    OnboardingOption(symbol: "link", title: "M3U Playlist URL",
                                     message: "Paste the playlist link your provider gave you.",
                                     identifier: "onboarding.importURL") {
                        model.editorRequest = EditorRequest(mode: .add)
                    }
                    OnboardingOption(symbol: "doc.badge.plus", title: "Local M3U File",
                                     message: "Open an .m3u or .m3u8 file saved on this Mac.",
                                     identifier: "onboarding.importFile") {
                        showingFilePicker = true
                    }
                }
                .frame(maxWidth: 820)

                HStack(spacing: AppSpacing.xs) {
                    Image(systemName: "arrow.down.doc").accessibilityHidden(true)
                    Text("Or drop an .m3u / .m3u8 file or link here")
                }
                .font(AppTypography.secondary)
                .foregroundStyle(isDropTargeted ? AppColors.accent : AppColors.textSecondary)
                .frame(maxWidth: 520, minHeight: 64)
                .background {
                    RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .foregroundStyle(isDropTargeted ? AppColors.accent : AppColors.border)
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

                Label("Your playlists stay on this Mac. Passwords are kept in the Keychain.", systemImage: "lock.fill")
                    .font(AppTypography.metadata)
                    .foregroundStyle(AppColors.textTertiary)
            }
            .padding(AppSpacing.xl)
            .frame(maxWidth: .infinity)
        }
        .background(AppColors.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding")
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: UTType.playlistFileTypes) { result in
            if case .success(let url) = result {
                model.editorRequest = EditorRequest(mode: .add, prefillFile: url)
            }
        }
    }
}

/// One way to add content on the welcome screen.
private struct OnboardingOption: View {
    let symbol: String
    let title: String
    let message: String
    var isPrimary = false
    let identifier: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.streamlyReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isPrimary ? AppColors.onAccent : AppColors.accent)
                    .frame(width: 40, height: 40)
                    .background(isPrimary ? AppColors.accent : AppColors.accent.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                Text(title).font(AppTypography.bodyEmphasized).foregroundStyle(AppColors.textPrimary)
                Text(message).font(AppTypography.secondary).foregroundStyle(AppColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(AppSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .background(hovering ? AppColors.elevated : AppColors.surface, in: RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous)
                    .strokeBorder(isPrimary ? AppColors.accent.opacity(0.6) : AppColors.border.opacity(0.7), lineWidth: isPrimary ? 1 : 0.5)
            }
            .scaleEffect(hovering && !reduceMotion ? 1.015 : 1)
            .animation(AppMotion.animation(AppMotion.hover, reduceMotion: reduceMotion), value: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityHint(message)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }
}
