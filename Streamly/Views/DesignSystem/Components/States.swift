import SwiftUI

/// Empty screen: why there's nothing, and what to do about it.
struct EmptyStateView<Actions: View>: View {
    let symbol: String
    let title: String
    var message: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(AppColors.textTertiary)
                .frame(height: 44)
                .accessibilityHidden(true)
            Text(title)
                .font(AppTypography.panelTitle)
                .foregroundStyle(AppColors.textPrimary)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(AppTypography.body)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: AppSpacing.xs) { actions }
                .padding(.top, AppSpacing.xxs)
        }
        .padding(AppSpacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

extension EmptyStateView where Actions == EmptyView {
    init(symbol: String, title: String, message: String? = nil) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

/// Error screen with recovery actions. Messages are already sanitized
/// (Redactor); technical details stay behind a disclosure.
struct ErrorStateView<Actions: View>: View {
    var title = "Something Went Wrong"
    let message: String
    var details: String?
    @ViewBuilder var actions: Actions
    @State private var showsDetails = false

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(AppColors.warning)
                .frame(height: 40)
                .accessibilityHidden(true)
            Text(title).font(AppTypography.panelTitle).foregroundStyle(AppColors.textPrimary)
            Text(message)
                .font(AppTypography.body)
                .foregroundStyle(AppColors.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: AppSpacing.xs) { actions }.padding(.top, AppSpacing.xxs)
            if let details {
                DisclosureGroup("Details", isExpanded: $showsDetails) {
                    Text(details)
                        .font(.system(size: 11).monospaced())
                        .foregroundStyle(AppColors.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: 400, alignment: .leading)
                }
                .font(AppTypography.secondary)
                .frame(maxWidth: 400)
            }
        }
        .padding(AppSpacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("state.error")
    }
}

/// Centered spinner with a short label.
struct LoadingStateView: View {
    var title = "Loading…"

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            ProgressView().controlSize(.regular)
            Text(title).font(AppTypography.secondary).foregroundStyle(AppColors.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("state.loading")
    }
}

/// Placeholder posters shown while a grid's first page loads.
struct SkeletonPosterGrid: View {
    let columns: [GridItem]
    var rows = 2
    @Environment(\.streamlyReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: AppSpacing.xl) {
            ForEach(0..<(columns.count * rows), id: \.self) { _ in
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    RoundedRectangle(cornerRadius: AppRadius.poster, style: .continuous)
                        .fill(AppColors.placeholder)
                        .aspectRatio(AppLayout.posterAspect, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 3).fill(AppColors.placeholder).frame(width: 90, height: 10)
                    RoundedRectangle(cornerRadius: 3).fill(AppColors.placeholder).frame(width: 50, height: 8)
                }
            }
        }
        .opacity(pulse ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

/// Header shared by the add/edit sheets: icon tile, title, subtitle.
struct SheetHeader: View {
    let symbol: String
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppColors.accent)
                .frame(width: 38, height: 38)
                .background(AppColors.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(AppTypography.panelTitle).accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(AppTypography.secondary).foregroundStyle(AppColors.textSecondary)
                }
            }
        }
        .padding([.horizontal, .top], AppSpacing.lg)
        .padding(.bottom, AppSpacing.sm)
    }
}
