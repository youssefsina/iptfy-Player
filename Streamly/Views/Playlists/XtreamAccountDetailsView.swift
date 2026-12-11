import SwiftUI

/// Account details of an Xtream playlist, exactly as the provider reported
/// them. Values the provider didn't send are shown as "Not provided".
struct XtreamAccountDetailsView: View {
    let playlist: PlaylistInfo
    let job: ImportJob?
    var onEdit: () -> Void
    var onReconnect: () async -> XtreamError?
    var onRefresh: () -> Void

    @State private var isReconnecting = false
    @State private var reconnectError: XtreamError?
    @State private var reconnected = false

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.xs) {
                Image(systemName: PlaylistKind.xtream.symbolName).foregroundStyle(AppColors.accent)
                Text("Account").font(AppTypography.panelTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                statusBadge
            }

            banner

            Grid(alignment: .leading, horizontalSpacing: AppSpacing.md, verticalSpacing: 6) {
                row("Server", playlist.sourceHint.isEmpty ? nil : playlist.sourceHint)
                row("Status", account?.status)
                row("Expires", account.map(expiryText) ?? nil)
                row("Remaining", account?.expiresAt.map { Self.remainingText(until: $0) })
                row("Created", account?.createdAt?.formatted(date: .abbreviated, time: .omitted))
                row("Trial", account?.isTrial.map { $0 ? "Yes" : "No" })
                row("Connections", connectionsText)
                row("Formats", account.flatMap { $0.outputFormats.isEmpty ? nil : $0.outputFormats.joined(separator: ", ") })
                row("Live format", playlist.liveOutputFormat.uppercased())
                row("Server time zone", account?.timezone)
                row("Library", libraryText)
                row("Last sync", playlist.lastRefreshedAt?.formatted(date: .abbreviated, time: .shortened))
                row("Account checked", account?.checkedAt?.formatted(date: .abbreviated, time: .shortened))
            }
            .font(AppTypography.body)

            HStack(spacing: AppSpacing.xs) {
                Button("Edit…", action: onEdit)
                    .buttonStyle(SecondaryButtonStyle())
                    .help("Edit the server, username or password")
                    .accessibilityIdentifier("account.edit")
                Button {
                    Task {
                        isReconnecting = true
                        reconnected = false
                        reconnectError = await onReconnect()
                        reconnected = reconnectError == nil
                        isReconnecting = false
                    }
                } label: {
                    if isReconnecting { ProgressView().controlSize(.small) } else { Text("Reconnect") }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(isReconnecting)
                .help("Sign in again and update the account details (doesn't download the catalog)")
                .accessibilityIdentifier("account.reconnect")
                Button("Refresh", action: onRefresh)
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(job?.isRunning == true)
                    .help("Download the channel, movie and series lists again")
                    .accessibilityIdentifier("account.refresh")
            }
            .padding(.top, AppSpacing.xxs)
            if reconnected {
                Label("Signed in. Account details updated.", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
                    .accessibilityIdentifier("account.reconnected")
            }
        }
        .padding(AppSpacing.lg)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account.details")
    }

    private var account: PlaylistInfo.AccountSnapshot? { playlist.account }

    /// Expired account (provider's answer) vs. a network problem (no answer).
    @ViewBuilder
    private var banner: some View {
        if let reconnectError {
            message(for: reconnectError)
        } else if let account, account.isExpired {
            Label("This account has expired. Renew it with your provider; channels won't play until then.",
                  systemImage: "calendar.badge.exclamationmark")
                .font(.caption).foregroundStyle(.red)
                .accessibilityIdentifier("account.expired")
        } else if playlist.status == .failed, let message = playlist.lastErrorMessage {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func message(for error: XtreamError) -> some View {
        let isAccount = [.expired, .disabled, .authentication].contains(error.category)
        Label(isAccount ? error.localizedDescription
                        : "Network problem — the provider couldn't be reached, so the account status is unknown. \(error.localizedDescription)",
              systemImage: isAccount ? "person.crop.circle.badge.exclamationmark" : "wifi.exclamationmark")
            .font(.caption)
            .foregroundStyle(isAccount ? .red : .orange)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(isAccount ? "account.problem" : "account.networkError")
    }

    @ViewBuilder
    private var statusBadge: some View {
        if let account {
            let (text, color): (String, Color) = account.isExpired ? ("Expired", .red)
                : (account.status ?? "Active").caseInsensitiveCompare("Active") == .orderedSame ? ("Active", .green)
                : (account.status ?? "", .orange)
            Text(text)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(color.opacity(0.18), in: Capsule())
                .foregroundStyle(color)
                .accessibilityIdentifier("account.statusBadge")
        }
    }

    private func row(_ label: String, _ value: String?) -> some View {
        GridRow {
            Text(label).foregroundStyle(AppColors.textSecondary).gridColumnAlignment(.trailing)
            Text(value ?? "Not provided")
                .foregroundStyle(value == nil ? AppColors.textTertiary : AppColors.textPrimary)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }

    private func expiryText(_ account: PlaylistInfo.AccountSnapshot) -> String? {
        // A null/missing exp_date is shown as "Not provided": it may mean
        // "unlimited", but the provider doesn't say so.
        account.expiresAt?.formatted(date: .long, time: .shortened)
    }

    /// Human time left: years/months for long subscriptions rather than
    /// "26685 days" (tested in DesignSystemTests).
    static func remainingText(until date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        guard date > now else { return "Expired" }
        let parts = calendar.dateComponents([.year, .month, .day], from: now, to: date)
        let years = parts.year ?? 0, months = parts.month ?? 0, days = parts.day ?? 0
        if years >= 2 { return "More than \(years) years" }
        if years == 1 { return months > 0 ? "1 year, \(months) month\(months == 1 ? "" : "s")" : "1 year" }
        if months >= 2 { return "\(months) months" }
        let totalDays = calendar.dateComponents([.day], from: now, to: date).day ?? 0
        if totalDays >= 1 { return totalDays == 1 ? "1 day" : "\(totalDays) days" }
        _ = days
        let hours = max(1, Int(date.timeIntervalSince(now) / 3600))
        return hours == 1 ? "Less than 2 hours" : "\(hours) hours"
    }

    private var connectionsText: String? {
        switch (account?.activeConnections, account?.maxConnections) {
        case let (active?, max?): "\(active) of \(max) in use"
        case let (nil, max?): "Up to \(max)"
        case let (active?, nil): "\(active) in use"
        default: nil
        }
    }

    private var libraryText: String {
        var parts = ["\(playlist.channelCount.formatted()) live"]
        let caps = account?.capabilities
        if caps?.movies ?? (playlist.movieCount > 0) { parts.append("\(playlist.movieCount.formatted()) movies") }
        if caps?.series ?? (playlist.seriesCount > 0) { parts.append("\(playlist.seriesCount.formatted()) series") }
        return parts.joined(separator: " · ")
    }
}
