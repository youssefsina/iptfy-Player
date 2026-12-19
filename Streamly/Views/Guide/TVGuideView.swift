import SwiftUI

/// TV Guide: channels down, a paged timeline across (its span follows the
/// window width), day navigation, category filter and search. Programmes come
/// only from the provider's guide; channels without data say so.
struct TVGuideView: View {
    let model: AppModel
    @Bindable var guide: GuideViewModel
    @Environment(\.streamlyReduceMotion) private var reduceMotion
    @State private var timeline: GuideTimeline?
    @State private var group: String?
    @State private var withGuideOnly = true
    @State private var query = ""
    @State private var debouncedQuery = ""
    @State private var selection: Selection?
    @FocusState private var searchFocused: Bool

    private static let channelColumn: CGFloat = 210
    private static let rowHeight: CGFloat = 58

    struct Selection: Equatable {
        var channel: ChannelSummary
        var program: EPGProgram
    }

    private var library: PlaylistLibrary { model.library }

    var body: some View {
        GeometryReader { proxy in
            let timelineWidth = max(240, proxy.size.width - Self.channelColumn - AppSpacing.md)
            let hours = GuideTimeline.hours(forWidth: Double(timelineWidth))
            let window = currentTimeline(hours: hours)
            VStack(spacing: 0) {
                header(window)
                Divider()
                content(window, width: timelineWidth)
                if let selection {
                    Divider()
                    ProgramDetailPanel(selection: selection, now: guide.now,
                                       onWatch: { watch(selection.channel) },
                                       onClose: { self.selection = nil })
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(AppMotion.animation(AppMotion.standard, reduceMotion: reduceMotion), value: selection)
            .onChange(of: hours) { _, newHours in timeline?.hours = newHours }
        }
        .background(AppColors.background)
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { debouncedQuery = query }
        }
        .onChange(of: model.navigation.searchFocusRequest) { _, _ in searchFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide")
    }

    private func currentTimeline(hours: Double) -> GuideTimeline {
        if var timeline { timeline.hours = hours; return timeline }
        return .aligned(around: guide.now, hours: hours)
    }

    // MARK: Header

    private func header(_ window: GuideTimeline) -> some View {
        let offset = window.displayedDayOffset(now: guide.now)
        return HStack(spacing: AppSpacing.sm) {
            ControlGroup {
                Button { timeline = window.shifted(by: -window.hours / 2) } label: {
                    Label("Earlier", systemImage: "chevron.left")
                }
                .help("Earlier")
                .accessibilityIdentifier("guide.earlier")
                Button("Now") { timeline = .aligned(around: guide.now, hours: window.hours) }
                    .help("Jump to the current time")
                    .accessibilityIdentifier("guide.now")
                Button { timeline = window.shifted(by: window.hours / 2) } label: {
                    Label("Later", systemImage: "chevron.right")
                }
                .help("Later")
                .accessibilityIdentifier("guide.later")
            }
            .fixedSize()
            Menu {
                ForEach(-1...6, id: \.self) { day in
                    Button(Self.dayTitle(day, today: guide.now)) {
                        timeline = window.moved(toDayOffset: day, from: guide.now)
                    }
                }
            } label: {
                Text(Self.dayTitle(offset, today: guide.now))
            }
            .fixedSize()
            .help("Choose a day")
            .accessibilityIdentifier("guide.day")
            Picker("Category", selection: $group) {
                Text("All Categories").tag(String?.none)
                ForEach(categoryNames, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .labelsHidden()
            .frame(maxWidth: 200)
            .accessibilityIdentifier("guide.category")
            Toggle("With Guide Only", isOn: $withGuideOnly)
                .toggleStyle(.checkbox)
                .help("Hide channels the provider has no programme information for")
                .accessibilityIdentifier("guide.withGuideOnly")
            Spacer(minLength: AppSpacing.xs)
            SearchField(prompt: "Search channels and programmes", text: $query, focus: $searchFocused,
                        identifier: "guide.search", clearIdentifier: "guide.clearSearch")
                .frame(maxWidth: 280)
            Button { guide.refreshAll() } label: {
                if guide.isLoading { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
            }
            .buttonStyle(.borderless)
            .disabled(guide.isLoading)
            .help(refreshHelp)
            .accessibilityLabel("Refresh TV Guide")
            .accessibilityIdentifier("guide.refresh")
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.xs)
    }

    private var refreshHelp: String {
        guard let updated = guide.lastUpdated else { return "Download the TV guide" }
        return "Updated \(updated.formatted(.relative(presentation: .named))). Download the TV guide again"
    }

    static func dayTitle(_ offset: Int, today: Date) -> String {
        switch offset {
        case -1: return "Yesterday"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default:
            let day = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: today)) ?? today
            return day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        }
    }

    private var categoryNames: [String] {
        var seen = Set<String>()
        var names: [String] = []
        for playlist in library.playlists where playlist.isEnabled {
            for group in library.catalog.groups[playlist.id] ?? [] where seen.insert(group.name).inserted {
                names.append(group.name)
            }
        }
        return names
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ window: GuideTimeline, width: CGFloat) -> some View {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: window.start)
        let day = (dayStart, calendar.date(byAdding: .day, value: 1, to: dayStart) ?? window.end)
        let _ = guide.revision
        let channels = GuideFilter.channels(library.catalog.channels, group: group, withGuideOnly: withGuideOnly && guide.hasAnyGuide,
                                            query: debouncedQuery, guide: guide, day: day)
        if library.catalog.channels.isEmpty {
            EmptyStateView(symbol: "calendar.day.timeline.left", title: "No Channels",
                           message: "Add a playlist with live channels to see its TV guide.")
        } else if !guide.hasAnyGuide {
            statusState
        } else if channels.isEmpty {
            EmptyStateView(symbol: "magnifyingglass", title: "No Matches",
                           message: debouncedQuery.isEmpty ? "No channel in this category has guide information."
                                                           : "No channel or programme matches “\(debouncedQuery)”.")
        } else {
            VStack(spacing: 0) {
                if case .failed(let message) = guide.overallStatus { banner(message) }
                TimeRuler(timeline: window, width: width, channelColumn: Self.channelColumn)
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(channels) { channel in
                            GuideRow(channel: channel, programs: guide.programs(channel, from: window.start, to: window.end),
                                     timeline: window, width: width, now: guide.now,
                                     channelColumn: Self.channelColumn, height: Self.rowHeight,
                                     selected: selection?.channel.id == channel.id ? selection?.program : nil,
                                     isPlaying: model.liveTV.isCurrent(channel),
                                     onSelect: { program in selection = Selection(channel: channel, program: program) },
                                     onWatch: { watch(channel) })
                                .onAppear { guide.loadShortScheduleIfNeeded(channel) }
                            Divider().opacity(0.5)
                        }
                    }
                    .overlay(alignment: .topLeading) { nowLine(window, width: width) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("guide.grid")
            }
        }
    }

    @ViewBuilder
    private var statusState: some View {
        switch guide.overallStatus {
        case .loading:
            LoadingStateView(title: "Downloading the TV guide…")
        case .failed(let message):
            EmptyStateView(symbol: "exclamationmark.triangle", title: "TV Guide Unavailable", message: message) {
                Button("Try Again") { guide.refreshAll() }.buttonStyle(PrimaryButtonStyle())
            }
        case .empty:
            EmptyStateView(symbol: "calendar.badge.exclamationmark", title: "No Programme Information",
                           message: "The provider's guide has no programmes for your channels.") {
                Button("Check Again") { guide.refreshAll() }.buttonStyle(SecondaryButtonStyle())
            }
        case .noSource, .loaded:
            EmptyStateView(symbol: "calendar.day.timeline.left", title: "No TV Guide",
                           message: "Your playlists don't include a TV guide. Xtream Codes accounts and M3U playlists with a guide link (url-tvg) show programmes here.")
        }
    }

    private func banner(_ message: String) -> some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AppColors.warning)
            Text("The guide couldn't be updated: \(message) Showing the last downloaded guide.")
                .font(AppTypography.secondary)
                .foregroundStyle(AppColors.textSecondary)
                .lineLimit(2)
            Spacer()
            Button("Try Again") { guide.refreshAll() }.controlSize(.small)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.xs)
        .background(AppColors.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide.banner")
    }

    @ViewBuilder
    private func nowLine(_ window: GuideTimeline, width: CGFloat) -> some View {
        if let x = window.position(of: guide.now, width: Double(width)) {
            Rectangle()
                .fill(AppColors.live)
                .frame(width: 2)
                .frame(maxHeight: .infinity)
                .offset(x: Self.channelColumn + CGFloat(x) - 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func watch(_ channel: ChannelSummary) {
        model.liveTV.play(channel)
        model.navigation.go(.liveTV)
    }
}

/// Time labels every half hour above the grid.
private struct TimeRuler: View {
    let timeline: GuideTimeline
    let width: CGFloat
    let channelColumn: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: 26)
            ForEach(timeline.marks, id: \.self) { mark in
                if let x = timeline.position(of: mark, width: Double(width)) {
                    Text(mark.formatted(date: .omitted, time: .shortened))
                        .font(AppTypography.metadata)
                        .foregroundStyle(AppColors.textSecondary)
                        .offset(x: channelColumn + CGFloat(x) + 4, y: 6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.surface)
        .accessibilityHidden(true)
    }
}

/// One channel: name cell plus its programmes laid out on the timeline.
private struct GuideRow: View {
    let channel: ChannelSummary
    let programs: [EPGProgram]
    let timeline: GuideTimeline
    let width: CGFloat
    let now: Date
    let channelColumn: CGFloat
    let height: CGFloat
    let selected: EPGProgram?
    let isPlaying: Bool
    var onSelect: (EPGProgram) -> Void
    var onWatch: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onWatch) {
                HStack(spacing: AppSpacing.xs) {
                    ChannelLogoView(url: channel.logoURL, name: channel.name, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(channel.name)
                            .font(isPlaying ? AppTypography.bodyEmphasized : AppTypography.body)
                            .foregroundStyle(AppColors.textPrimary)
                            .lineLimit(1)
                        if let number = channel.number {
                            Text(number, format: .number.grouping(.never))
                                .font(AppTypography.metadata)
                                .foregroundStyle(AppColors.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if isPlaying {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(AppColors.accent).accessibilityLabel("Now playing")
                    }
                }
                .padding(.horizontal, AppSpacing.sm)
                .frame(width: channelColumn, height: height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Watch \(channel.name)")
            .accessibilityLabel("Watch \(channel.name)")
            .accessibilityIdentifier("guide.channel")
            ZStack(alignment: .topLeading) {
                Color.clear
                if programs.isEmpty {
                    Text("No programme information")
                        .font(AppTypography.secondary)
                        .foregroundStyle(AppColors.textTertiary)
                        .padding(.leading, AppSpacing.sm)
                        .frame(maxHeight: .infinity)
                }
                ForEach(programs) { program in
                    if let frame = timeline.frame(of: program, width: Double(width)), frame.width >= 2 {
                        ProgramBlock(program: program, channelName: channel.name, now: now,
                                     isSelected: selected == program, width: CGFloat(frame.width) - 2)
                            .frame(width: CGFloat(frame.width) - 2, height: height - 8)
                            .offset(x: CGFloat(frame.x) + 1, y: 4)
                            .onTapGesture { onSelect(program) }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { onSelect(program) }
                    }
                }
            }
            .frame(width: width, height: height)
            .clipped()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide.row")
    }
}

private struct ProgramBlock: View {
    let program: EPGProgram
    let channelName: String
    let now: Date
    let isSelected: Bool
    let width: CGFloat
    @State private var hovering = false

    private var isNow: Bool { program.contains(now) }
    private var isPast: Bool { program.end <= now }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(program.title)
                .font(isNow ? AppTypography.bodyEmphasized : AppTypography.body)
                .foregroundStyle(isPast ? AppColors.textSecondary : AppColors.textPrimary)
                .lineLimit(1)
            if width > 90 {
                Text(Self.timeRange(program))
                    .font(AppTypography.metadata)
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isNow {
                ProgressBar(value: program.progress(at: now)).frame(height: 3)
            }
        }
        .padding(.horizontal, AppSpacing.xs)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: AppRadius.control)
            .fill(isNow ? AppColors.selection : (hovering ? AppColors.hover : AppColors.surface)))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.control)
            .strokeBorder(isSelected ? AppColors.accent : AppColors.border, lineWidth: isSelected ? 2 : 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("\(program.title) · \(Self.timeRange(program))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(program.title), \(Self.timeRange(program)), \(channelName)\(isNow ? ", on now" : "")")
        .accessibilityIdentifier("guide.program")
    }

    static func timeRange(_ program: EPGProgram) -> String {
        "\(program.start.formatted(date: .omitted, time: .shortened))–\(program.end.formatted(date: .omitted, time: .shortened))"
    }
}

/// Thin progress bar (tokens only).
struct ProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AppColors.border)
                Capsule().fill(AppColors.accent).frame(width: proxy.size.width * CGFloat(min(1, max(0, value))))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}

/// Details of the selected programme.
private struct ProgramDetailPanel: View {
    let selection: TVGuideView.Selection
    let now: Date
    var onWatch: () -> Void
    var onClose: () -> Void

    var body: some View {
        let program = selection.program
        HStack(alignment: .top, spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                HStack(spacing: AppSpacing.xs) {
                    if program.contains(now) {
                        Text("ON NOW").font(AppTypography.badge).foregroundStyle(AppColors.onAccent)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(AppColors.live))
                    }
                    Text(program.title).font(AppTypography.panelTitle).foregroundStyle(AppColors.textPrimary)
                        .lineLimit(2)
                        .accessibilityIdentifier("guide.detail.title")
                }
                Text(subtitleLine(program))
                    .font(AppTypography.secondary)
                    .foregroundStyle(AppColors.textSecondary)
                if let summary = program.summary {
                    ScrollView {
                        Text(summary).font(AppTypography.body).foregroundStyle(AppColors.textPrimary)
                            .frame(maxWidth: AppSpacing.readableWidth, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 80)
                }
                if program.contains(now) {
                    ProgressBar(value: program.progress(at: now)).frame(width: 220, height: 4)
                }
            }
            Spacer(minLength: AppSpacing.md)
            VStack(spacing: AppSpacing.xs) {
                Button(program.end > now ? "Watch Channel" : "Watch Channel Now", action: onWatch)
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("guide.detail.watch")
                Button("Close", action: onClose)
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("guide.detail.close")
            }
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide.detail")
    }

    private func subtitleLine(_ program: EPGProgram) -> String {
        var parts = [selection.channel.name,
                     program.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()) + "–" + program.end.formatted(date: .omitted, time: .shortened),
                     "\(Int(program.duration / 60)) min"]
        if let subtitle = program.subtitle { parts.insert(subtitle, at: 0) }
        if let category = program.category { parts.append(category) }
        return parts.joined(separator: " · ")
    }
}
