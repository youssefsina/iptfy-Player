import SwiftUI

/// Filled accent button for the one main action of a screen (Play, Resume,
/// Add Playlist). Native controls are used everywhere else.
struct PrimaryButtonStyle: ButtonStyle {
    var large = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration, large: large, isEnabled: isEnabled)
    }

    private struct PrimaryButtonBody: View {
        let configuration: ButtonStyle.Configuration
        let large: Bool
        let isEnabled: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(large ? .system(size: 14, weight: .semibold) : AppTypography.button)
                .foregroundStyle(AppColors.onAccent)
                .padding(.horizontal, large ? AppSpacing.lg : AppSpacing.md)
                .frame(minHeight: large ? 36 : 30)
                .background(
                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                        .fill(AppColors.accent)
                        .brightness(configuration.isPressed ? -0.08 : hovering ? 0.05 : 0)
                )
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}

/// Tinted button for secondary actions next to a primary one.
struct SecondaryButtonStyle: ButtonStyle {
    var large = false
    /// Use on artwork/backdrops (always light text on a dark glass).
    var onMedia = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        SecondaryButtonBody(configuration: configuration, large: large, onMedia: onMedia, isEnabled: isEnabled)
    }

    private struct SecondaryButtonBody: View {
        let configuration: ButtonStyle.Configuration
        let large: Bool
        let onMedia: Bool
        let isEnabled: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(large ? .system(size: 14, weight: .semibold) : AppTypography.button)
                .foregroundStyle(onMedia ? Color.white : AppColors.textPrimary)
                .padding(.horizontal, large ? AppSpacing.lg : AppSpacing.md)
                .frame(minHeight: large ? 36 : 30)
                .background {
                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                        .fill(onMedia ? Color.white.opacity(hovering ? 0.26 : 0.18) : AppColors.textPrimary.opacity(hovering ? 0.14 : 0.09))
                }
                .opacity(configuration.isPressed ? 0.75 : isEnabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}

/// Round icon-only button (player overlays, card actions). Always pair with
/// `.help` and an accessibility label.
struct CircleIconButtonStyle: ButtonStyle {
    var diameter: CGFloat = 32
    var onMedia = true

    func makeBody(configuration: Configuration) -> some View {
        CircleBody(configuration: configuration, diameter: diameter, onMedia: onMedia)
    }

    private struct CircleBody: View {
        let configuration: ButtonStyle.Configuration
        let diameter: CGFloat
        let onMedia: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: diameter * 0.42, weight: .semibold))
                .foregroundStyle(onMedia ? Color.white : AppColors.textPrimary)
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(onMedia ? Color.white.opacity(hovering ? 0.24 : 0.14) : AppColors.textPrimary.opacity(hovering ? 0.12 : 0.06)))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Circle())
                .onHover { hovering = $0 }
        }
    }
}

extension View {
    /// Subtle hover background for plain buttons and rows.
    func hoverHighlight(cornerRadius: CGFloat = AppRadius.control, padding: CGFloat = 4) -> some View {
        modifier(HoverHighlight(cornerRadius: cornerRadius, padding: padding))
    }
}

private struct HoverHighlight: ViewModifier {
    let cornerRadius: CGFloat
    let padding: CGFloat
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(hovering ? AppColors.hover : .clear))
            .padding(-padding)
            .onHover { hovering = $0 }
    }
}
