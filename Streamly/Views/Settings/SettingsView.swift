import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, playback, appearance, storage, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .playback: "Playback"
        case .appearance: "Appearance"
        case .storage: "Storage"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .playback: "play.rectangle"
        case .appearance: "paintbrush"
        case .storage: "internaldrive"
        case .about: "info.circle"
        }
    }
}

/// Preferences: General, Playback, Appearance, Storage, About. Shown in the
/// Settings window (⌘,) as toolbar tabs and inline from the sidebar with a
/// segmented control. No account details or credentials appear here.
struct SettingsView: View {
    let model: AppModel
    var isInline = false
    @SceneStorage("settings.tab") private var inlineTab: SettingsTab = .general

    var body: some View {
        Group {
            if isInline {
                VStack(spacing: 0) {
                    Picker("Settings", selection: $inlineTab) {
                        ForEach(SettingsTab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .padding(.top, AppSpacing.lg)
                    .padding(.bottom, AppSpacing.xs)
                    .accessibilityIdentifier("settings.tabs")
                    page(inlineTab)
                        .frame(maxWidth: AppSpacing.readableWidth)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(AppColors.background)
            } else {
                TabView {
                    ForEach(SettingsTab.allCases) { tab in
                        page(tab).tabItem { Label(tab.title, systemImage: tab.symbol) }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings")
    }

    @ViewBuilder
    private func page(_ tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralSettingsView(settings: model.settings)
        case .playback: PlaybackSettingsView(model: model, settings: model.settings)
        case .appearance: AppearanceSettingsView(settings: model.settings)
        case .storage: StorageSettingsView(model: model, settings: model.settings)
        case .about: AboutSettingsView()
        }
    }
}

struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Picker("Open at Launch", selection: $settings.startupScreen) {
                ForEach(StartupScreen.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("settings.startup")
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

struct AppearanceSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearancePreference.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.appearance")
            }
            Section {
                Picker("Poster Size", selection: $settings.posterSize) {
                    ForEach(PosterSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.posterSize")
            } footer: {
                Text("Size of posters in the Movies, Series, Favorites and Search grids and on Home.")
                    .font(AppTypography.metadata).foregroundStyle(AppColors.textSecondary)
            }
            Section {
                Toggle("Reduce motion", isOn: $settings.reduceMotion)
                    .accessibilityIdentifier("settings.reduceMotion")
            } footer: {
                Text("Turns off hover zoom and screen transitions. iptfy Player also follows Reduce Motion in System Settings › Accessibility › Display.")
                    .font(AppTypography.metadata).foregroundStyle(AppColors.textSecondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

struct PlaybackSettingsView: View {
    let model: AppModel
    @Bindable var settings: AppSettings

    private var xtreamPlaylists: [PlaylistInfo] { model.library.playlists.filter { $0.kind == .xtream } }

    var body: some View {
        Form {
            Section {
                LabeledContent("Default Volume") {
                    HStack {
                        Slider(value: $settings.defaultVolume, in: 0...100, step: 5)
                            .frame(maxWidth: 220)
                            .accessibilityIdentifier("settings.volume")
                        Text("\(Int(settings.defaultVolume))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Picker("Skip Interval", selection: $settings.skipInterval) {
                    ForEach(AppSettings.skipChoices, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                .accessibilityIdentifier("settings.skip")
            }
            Section {
                Picker("Buffering", selection: $settings.buffering) {
                    ForEach(BufferingPreference.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("settings.buffering")
                Toggle("Reconnect automatically when a stream drops", isOn: $settings.autoReconnect)
                    .accessibilityIdentifier("settings.autoReconnect")
                Toggle("Show stream information button", isOn: $settings.showsDiagnostics)
                    .accessibilityIdentifier("settings.showsDiagnostics")
            } header: {
                Text("Streaming")
            } footer: {
                Text("A larger buffer rides out unstable connections; a smaller one switches channels faster. Reconnection tries up to \(ReconnectPolicy().maxAttempts) times with increasing pauses, only after a stream has started, and never opens a second connection. Changes apply to the next stream.")
                    .font(AppTypography.secondary).foregroundStyle(AppColors.textSecondary)
            }
            Section {
                LanguagePreferenceRow(title: "Audio Language", value: $settings.preferredAudioLanguage, allowsOff: false,
                                      identifier: "settings.audioLanguage")
                LanguagePreferenceRow(title: "Subtitles", value: $settings.preferredSubtitleLanguage, allowsOff: true,
                                      identifier: "settings.subtitleLanguage")
            } header: {
                Text("Tracks")
            } footer: {
                Text("Choosing a track in the player remembers its language for the next streams.")
                    .font(AppTypography.secondary).foregroundStyle(AppColors.textSecondary)
            }
            Section("TV Guide") {
                Picker("Update Guide", selection: $settings.guideRefresh) {
                    ForEach(GuideRefreshInterval.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("settings.guideRefresh")
                Toggle("Show the current programme in Live TV", isOn: $settings.showsProgramInfo)
                    .accessibilityIdentifier("settings.showsProgramInfo")
                LabeledContent("Status") {
                    HStack {
                        Text(guideStatus).foregroundStyle(AppColors.textSecondary)
                            .accessibilityIdentifier("settings.guideStatus")
                        Button("Update Now") { model.guide.refreshAll() }
                            .disabled(model.guide.isLoading)
                            .accessibilityIdentifier("settings.guideRefreshNow")
                    }
                }
            }
            Section("Movies & Series") {
                Picker("When a saved position exists", selection: $settings.resumePreference) {
                    ForEach(ResumePreference.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("settings.resume")
                Toggle("Play next episode automatically", isOn: $settings.autoPlayNextEpisode)
                    .accessibilityIdentifier("settings.autoNext")
                Picker("Countdown", selection: $settings.nextEpisodeCountdown) {
                    ForEach(AppSettings.countdownChoices, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                .disabled(!settings.autoPlayNextEpisode)
                .accessibilityIdentifier("settings.countdown")
            }
            Section {
                if xtreamPlaylists.isEmpty {
                    Text("Add an Xtream Codes account to choose its live stream format.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(xtreamPlaylists) { playlist in
                        Picker(playlist.name, selection: Binding(
                            get: { LiveOutputFormat(rawValue: playlist.liveOutputFormat) ?? .mpegTS },
                            set: { model.library.setLiveOutputFormat(playlist.id, $0.rawValue) }
                        )) {
                            ForEach(LiveOutputFormat.choices(reported: playlist.account?.outputFormats ?? [])) {
                                Text($0.title).tag($0)
                            }
                        }
                        .accessibilityIdentifier("settings.liveFormat")
                    }
                }
            } header: {
                Text("Live Stream Format")
            } footer: {
                Text("Only formats your provider reports are offered. A change applies the next time a channel starts. M3U playlists keep the addresses they contain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onChange(of: settings.defaultVolume) { _, volume in model.player.volume = volume }
    }
}

extension PlaybackSettingsView {
    var guideStatus: String {
        switch model.guide.overallStatus {
        case .loading: "Downloading…"
        case .noSource: "No guide in your playlists"
        case .failed(let message): message
        case .empty: "The guide has no programmes for your channels"
        case .loaded(let channels, let programs, let fetchedAt):
            "\(channels.formatted()) channels, \(programs.formatted()) programmes · updated \(fetchedAt.formatted(.relative(presentation: .named)))"
        }
    }
}

/// A remembered track language: Automatic, Off (subtitles), or the language
/// picked last in the player (shown as a token, e.g. "english").
struct LanguagePreferenceRow: View {
    let title: String
    @Binding var value: String
    let allowsOff: Bool
    let identifier: String

    var body: some View {
        Picker(title, selection: $value) {
            Text("Stream Default").tag(TrackLanguagePreference.automatic)
            if allowsOff { Text("Off").tag(TrackLanguagePreference.off) }
            if value != TrackLanguagePreference.automatic, value != TrackLanguagePreference.off {
                Text(value.capitalized).tag(value)
            }
        }
        .accessibilityIdentifier(identifier)
    }
}

struct StorageSettingsView: View {
    let model: AppModel
    @Bindable var settings: AppSettings
    @State private var cacheBytes: Int64?
    @State private var storeBytes: Int64?
    @State private var clearing = false

    var body: some View {
        Form {
            Section("Artwork Cache") {
                Picker("Maximum Size", selection: $settings.artworkCacheLimitMB) {
                    ForEach(ArtworkCacheConfiguration.diskLimitChoicesMB, id: \.self) { mb in
                        Text(mb >= 1000 ? "\(mb / 1000) GB" : "\(mb) MB").tag(mb)
                    }
                }
                .accessibilityIdentifier("settings.cacheSize")
                LabeledContent("In Use", value: cacheBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                    .accessibilityIdentifier("settings.cacheUsage")
                Button(clearing ? "Clearing…" : "Clear Artwork Cache") {
                    clearing = true
                    Task {
                        await ArtworkLoader.shared.clear()
                        cacheBytes = await ArtworkLoader.shared.diskUsage()
                        clearing = false
                    }
                }
                .disabled(clearing)
                .accessibilityIdentifier("settings.clearCache")
            }
            Section("Library") {
                LabeledContent("Playlists", value: model.library.playlists.count.formatted())
                LabeledContent("Live Channels", value: model.library.catalog.channels.count.formatted())
                LabeledContent("Movies", value: model.library.playlists.reduce(0) { $0 + $1.movieCount }.formatted())
                LabeledContent("Series", value: model.library.playlists.reduce(0) { $0 + $1.seriesCount }.formatted())
                LabeledContent("Database Size", value: storeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task {
            cacheBytes = await ArtworkLoader.shared.diskUsage()
            storeBytes = Self.storeSize(model.environment.modelContainer.configurations.first?.url)
        }
        .onChange(of: settings.artworkCacheLimitMB) { _, mb in
            Task {
                await ArtworkLoader.shared.setDiskLimit(Int64(mb) * 1024 * 1024)
                cacheBytes = await ArtworkLoader.shared.diskUsage()
            }
        }
    }

    static func storeSize(_ url: URL?) -> Int64? {
        guard let url, url.isFileURL else { return nil }
        return ["", "-wal", "-shm"].reduce(Int64(0)) { total, suffix in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path + suffix)[.size] as? NSNumber)?.int64Value ?? 0
            return total + size
        }
    }
}

struct AboutSettingsView: View {
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }

    var body: some View {
        Form {
            Section {
                HStack(spacing: AppSpacing.md) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("iptfy Player").font(AppTypography.panelTitle)
                        Text("Version \(version) (\(build))").font(AppTypography.secondary).foregroundStyle(AppColors.textSecondary)
                            .accessibilityIdentifier("settings.version")
                        Text("A native IPTV player for macOS").font(AppTypography.secondary).foregroundStyle(AppColors.textSecondary)
                    }
                }
                .padding(.vertical, AppSpacing.xxs)
                LabeledContent("Playback Engine", value: "VLCKit 3.7.3 (libVLC \(VLCPlaybackEngine.libraryVersion))")
                    .accessibilityIdentifier("settings.engineVersion")
            }
            Section("Acknowledgments") {
                Text("Playback is powered by VLCKit and libVLC from VideoLAN, used under the GNU Lesser General Public License v2.1 or later.")
                Link("VideoLAN — VLCKit", destination: URL(string: "https://code.videolan.org/videolan/VLCKit")!)
                Text("iptfy Player doesn't provide any channels, movies or series. It plays content from playlists and accounts you add.")
                    .foregroundStyle(AppColors.textSecondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
