import SwiftUI

/// Rounded search field with a clear button. Focus is driven by the caller
/// (⌘F) through `focus`.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var identifier = "search.field"
    var clearIdentifier: String?
    var onSubmit: () -> Void = {}
    var large = false
    var isBusy = false
    /// Clears the query; defaults to emptying `text`.
    var onClear: (() -> Void)?

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: large ? 14 : 12, weight: .medium))
                .foregroundStyle(AppColors.textSecondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(large ? .system(size: 15) : AppTypography.body)
                .focused(focus)
                .onSubmit(onSubmit)
                // Escape clears the query, then leaves the field.
                .onExitCommand {
                    if text.isEmpty { focus.wrappedValue = false } else { clear() }
                }
                .accessibilityIdentifier(identifier)
            if isBusy { ProgressView().controlSize(.small) }
            if !text.isEmpty {
                Button {
                    clear()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(AppColors.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search (Esc)")
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier(clearIdentifier ?? "\(identifier).clear")
            }
        }
        .padding(.horizontal, AppSpacing.sm - 2)
        .frame(height: large ? 38 : 30)
        .background(AppColors.textPrimary.opacity(0.07), in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                .strokeBorder(focus.wrappedValue ? AppColors.accent.opacity(0.7) : .clear, lineWidth: 1.5)
        }
    }

    private func clear() {
        if let onClear { onClear() } else { text = "" }
    }
}
