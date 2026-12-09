import SwiftUI

/// Preferences: General, Playback, Storage, About. Shown in the Settings
/// window (⌘,) and inline from the sidebar. No account details or
/// credentials appear here.
struct SettingsView: View {
    let model: AppModel
    var isInline = false

    var body: some View {
        TabView {
            GeneralSettingsView(settings: model.settings)
                .tabItem { Label("General", systemImage: "gearshape") }
            PlaybackSettingsView(model: model, settings: model.settings)
                .tabItem { Label("Playback", systemImage: "play.rectangle") }
            StorageSettingsView(model: model, settings: model.settings)
                .tabItem { Label("Storage", systemImage: "internaldrive") }
            AboutSettingsView()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .padding(isInline ? 24 : 0)
        .frame(maxWidth: isInline ? 720 : nil, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("settings")
    }
}

struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(AppearancePreference.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.appearance")
            Picker("Open at Launch", selection: $settings.startupScreen) {
                ForEach(StartupScreen.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("settings.startup")
        }
        .formStyle(.grouped)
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
        .onChange(of: settings.defaultVolume) { _, volume in model.player.volume = volume }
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
                LabeledContent("Version", value: version).accessibilityIdentifier("settings.version")
                LabeledContent("Build", value: build)
                LabeledContent("VLCKit", value: "3.7.3 (libVLC \(VLCPlaybackEngine.libraryVersion))")
            }
            Section("Acknowledgments") {
                Text("Playback is powered by VLCKit and libVLC from VideoLAN, used under the GNU Lesser General Public License v2.1 or later.")
                Link("VideoLAN — VLCKit", destination: URL(string: "https://code.videolan.org/videolan/VLCKit")!)
                Text("Streamly doesn't provide any channels, movies or series. It plays content from playlists and accounts you add.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
