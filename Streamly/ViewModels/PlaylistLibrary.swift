import Foundation
import Observation
import os
import SwiftData

/// Value snapshot of a `Playlist` for views (views never hold model objects,
/// so a playlist deleted mid-render can't crash them).
struct PlaylistInfo: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var kind: PlaylistKind
    var sourceHint: String
    var isEnabled: Bool
    var status: PlaylistStatus
    var lastErrorMessage: String?
    var lastRefreshedAt: Date?
    var channelCount: Int
    var groupCount: Int
    var skippedCount: Int
    var duplicateCount: Int
    var hasEPGSource: Bool
    var currentGeneration: Int
    var createdAt: Date
    /// Xtream account snapshot, as reported by the provider (nil = not supplied).
    var account: AccountSnapshot?
    var movieCount: Int
    var seriesCount: Int
    var movieCategoryCount: Int
    var seriesCategoryCount: Int
    var liveOutputFormat: String

    struct AccountSnapshot: Equatable, Sendable {
        var status: String?
        var expiresAt: Date?
        var createdAt: Date?
        var isTrial: Bool?
        var maxConnections: Int?
        var activeConnections: Int?
        var outputFormats: [String]
        var timezone: String?
        var checkedAt: Date?
        var capabilities: XtreamCapabilities

        var isExpired: Bool {
            if status?.caseInsensitiveCompare("Expired") == .orderedSame { return true }
            return expiresAt.map { $0 < .now } ?? false
        }
    }

    init(_ playlist: Playlist) {
        id = playlist.id
        name = playlist.name
        kind = playlist.kind
        sourceHint = playlist.sourceHint
        isEnabled = playlist.isEnabled
        status = playlist.status
        lastErrorMessage = playlist.lastErrorMessage
        lastRefreshedAt = playlist.lastRefreshedAt
        channelCount = playlist.channelCount
        groupCount = playlist.groupCount
        skippedCount = playlist.lastSkippedCount
        duplicateCount = playlist.lastDuplicateCount
        hasEPGSource = playlist.hasEPGSource
        currentGeneration = playlist.currentGeneration
        createdAt = playlist.createdAt
        movieCount = playlist.movieCount
        seriesCount = playlist.seriesCount
        movieCategoryCount = playlist.movieCategoryCount
        seriesCategoryCount = playlist.seriesCategoryCount
        liveOutputFormat = playlist.liveOutputFormat
        if playlist.kind == .xtream, playlist.accountCheckedAt != nil {
            account = AccountSnapshot(
                status: playlist.accountStatus, expiresAt: playlist.accountExpiresAt, createdAt: playlist.accountCreatedAt,
                isTrial: playlist.accountIsTrial, maxConnections: playlist.accountMaxConnections,
                activeConnections: playlist.accountActiveConnections,
                outputFormats: (playlist.accountOutputFormats ?? "").split(separator: ",").map(String.init),
                timezone: playlist.serverTimezone, checkedAt: playlist.accountCheckedAt,
                capabilities: XtreamCapabilities(raw: playlist.xtreamCapabilities)
            )
        }
    }
}

/// Progress/result of one import, observed by the UI.
@MainActor
@Observable
final class ImportJob {
    enum State: Equatable {
        case running(ImportPhase)
        case finished(ImportSummary)
        case failed(message: String, retryable: Bool)
        case cancelled
    }

    let playlistID: UUID
    private(set) var state: State = .running(.connecting)
    /// Sanitized request details of the last attempt (kept in memory only).
    private(set) var diagnostics: ImportDiagnostics?
    /// Set when an Xtream sync failed (lets the login form tell an expired
    /// account from a wrong password or a network problem).
    private(set) var xtreamError: XtreamError?
    @ObservationIgnored fileprivate(set) var task: Task<Void, Never>?

    init(playlistID: UUID) { self.playlistID = playlistID }

    var isRunning: Bool { if case .running = state { true } else { false } }

    fileprivate func update(_ phase: ImportPhase) {
        guard isRunning else { return }
        state = .running(phase)
    }

    fileprivate func complete(_ state: State, diagnostics: ImportDiagnostics? = nil, xtreamError: XtreamError? = nil) {
        self.state = state
        self.diagnostics = diagnostics
        self.xtreamError = xtreamError
    }

    /// Waits for the import (including cleanup) to finish.
    func wait() async { await task?.value }
}

/// Owns the user's library: playlists, imports, the in-memory channel
/// catalog, favorites and history. Main-actor; heavy work is delegated to
/// `PlaylistImporting` and `PlaylistDatabase`, which run off the main actor.
@MainActor
@Observable
final class PlaylistLibrary {
    private(set) var playlists: [PlaylistInfo] = []
    private(set) var catalog = ChannelCatalog.empty
    /// Increments whenever `catalog` is replaced.
    private(set) var catalogRevision = 0
    private(set) var isLoadingCatalog = false
    private(set) var hasBootstrapped = false
    /// Live TV channel favorites, newest first.
    private(set) var favorites: [ChannelRef] = []
    /// Every favorite (channels, movies, series, episodes).
    private(set) var favoriteSet: Set<ChannelRef> = []
    /// Every favorite with its display information, newest first.
    var favoriteItems: [LibraryEntry] = []
    /// Recently watched channels, most recent first.
    private(set) var recents: [ChannelRef] = []
    /// Recently watched channels, movies and episodes, most recent first.
    var historyItems: [LibraryEntry] = []
    /// Unfinished movies and episodes, most recent first.
    var continueWatching: [ProgressEntry] = []
    /// Increments whenever playback progress is written.
    var progressRevision = 0
    /// Resume and completion thresholds (see `ProgressPolicy`).
    @ObservationIgnored var progressPolicy = ProgressPolicy.standard
    /// Fetch-on-demand Xtream client (details); injectable for tests.
    @ObservationIgnored var makeXtreamClient: (XtreamLogin) -> any XtreamAPI = {
        XtreamAPIClient(login: $0, transport: URLSessionPlaylistDownloader())
    }
    /// Movie/series details cache.
    @ObservationIgnored let details = VODDetailsCache()
    private(set) var jobs: [UUID: ImportJob] = [:]
    /// Last non-import error (delete/save failures…), user-facing.
    var lastError: String?

    @ObservationIgnored var onCatalogChange: (@MainActor () -> Void)?
    @ObservationIgnored var onPlaylistRemoved: (@MainActor (UUID) -> Void)?

    @ObservationIgnored let database: PlaylistDatabase
    @ObservationIgnored let secrets: PlaylistSecretsStore
    @ObservationIgnored private let importer: PlaylistImporting
    @ObservationIgnored let xtreamAuthenticator: XtreamAuthenticating
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored private var catalogTask: Task<ChannelCatalog, Error>?
    /// Highest generation handed out per playlist in this session; ensures a
    /// cancelled import's cleanup can never delete a newer import's rows.
    @ObservationIgnored private var issuedGenerations: [UUID: Int] = [:]
    @ObservationIgnored private let log = Logger(subsystem: "dev.streamly.Streamly", category: "Library")

    static let historyLimit = 500
    static let recentsShown = 50
    static let historyShown = 200

    init(container: ModelContainer, secrets: PlaylistSecretsStore, importer: PlaylistImporting,
         xtreamAuthenticator: XtreamAuthenticating? = nil) {
        self.database = PlaylistDatabase(container: container)
        self.secrets = secrets
        self.importer = importer
        self.xtreamAuthenticator = xtreamAuthenticator ?? XtreamAuthenticationService(transport: URLSessionPlaylistDownloader())
        self.context = container.mainContext
        context.autosaveEnabled = false
    }

    // MARK: - Loading

    func bootstrap() async {
        guard !hasBootstrapped else { return }
        do {
            try LegacySecretsMigrator.run(context: context, secrets: secrets)
        } catch {
            log.error("Legacy secrets migration failed: \(String(describing: type(of: error)), privacy: .public)")
        }
        // A playlist being added whose first import never succeeded (the app
        // quit mid-import, or while the failure was on screen) has no data:
        // remove it and its Keychain item instead of leaving a broken record.
        // Migrated Phase 0 playlists are `.idle` and are kept.
        let orphans = fetchPlaylists().filter { $0.currentGeneration == 0 && ($0.status == .importing || $0.status == .failed) }
        for orphan in orphans { await delete(orphan.id) }
        // Imports that were running when the app quit can't be resumed.
        for playlist in fetchPlaylists() where playlist.status == .importing {
            playlist.status = playlist.currentGeneration > 0 ? .ready : .failed
            playlist.lastErrorMessage = "The last import was interrupted. Refresh to try again."
        }
        save()
        reloadPlaylists()
        reloadFavoritesAndHistory()
        let valid = Dictionary(uniqueKeysWithValues: playlists.map { ($0.id, $0.currentGeneration) })
        do {
            try await database.purgeStaleRows(valid: valid)
        } catch {
            log.error("Purging stale rows failed")
        }
        await reloadCatalog()
        hasBootstrapped = true
    }

    func reloadPlaylists() {
        playlists = fetchPlaylists().map(PlaylistInfo.init)
    }

    func reloadCatalog() async {
        let inputs = playlists
            .filter { $0.isEnabled && $0.currentGeneration > 0 }
            .map { CatalogPlaylist(id: $0.id, name: $0.name, generation: $0.currentGeneration) }
        catalogTask?.cancel()
        isLoadingCatalog = true
        let database = database
        let task = Task { try await database.loadCatalog(inputs) }
        catalogTask = task
        do {
            let loaded = try await task.value
            guard catalogTask == task else { return } // superseded
            catalog = loaded
            catalogRevision += 1
            isLoadingCatalog = false
            onCatalogChange?()
        } catch {
            if catalogTask == task {
                isLoadingCatalog = false
                if !(error is CancellationError) { lastError = "Couldn't load channels from the library." }
            }
        }
    }

    func reloadFavoritesAndHistory() {
        reloadFavorites()
        reloadHistory()
        reloadContinueWatching()
    }

    /// Only favorites (a favorite toggle doesn't need history or progress).
    func reloadFavorites() {
        let favoriteRows = (try? context.fetch(FetchDescriptor<Favorite>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
        favoriteItems = favoriteRows.map(LibraryEntry.init)
        favorites = favoriteItems.filter { $0.kind == .channel }.map(\.ref)
        favoriteSet = Set(favoriteItems.map(\.ref))
    }

    /// Updates the in-memory lists after adding a favorite (newest first),
    /// instead of refetching every favorite on each click.
    func applyFavoriteInsertion(_ entry: LibraryEntry) {
        favoriteItems.removeAll { $0.ref == entry.ref }
        favoriteItems.insert(entry, at: 0)
        favoriteSet.insert(entry.ref)
        if entry.kind == .channel {
            favorites.removeAll { $0 == entry.ref }
            favorites.insert(entry.ref, at: 0)
        }
    }

    func applyFavoriteRemoval(_ ref: ChannelRef) {
        favoriteItems.removeAll { $0.ref == ref }
        favorites.removeAll { $0 == ref }
        favoriteSet.remove(ref)
    }

    /// Only the newest history entries shown in the UI.
    func reloadHistory() {
        var historyDescriptor = FetchDescriptor<PlaybackHistory>(sortBy: [SortDescriptor(\.lastWatchedAt, order: .reverse)])
        historyDescriptor.fetchLimit = Self.historyShown
        historyItems = ((try? context.fetch(historyDescriptor)) ?? []).map(LibraryEntry.init)
        recents = Array(historyItems.lazy.filter { $0.kind == .channel }.map(\.ref).prefix(Self.recentsShown))
    }

    func playlist(_ id: UUID) -> PlaylistInfo? { playlists.first { $0.id == id } }

    /// The provider's last answer about the account, when it explains a
    /// playback failure (expired or not active). Provider data only.
    func accountNotice(for id: UUID) -> String? {
        guard let account = playlist(id)?.account else { return nil }
        if account.isExpired {
            let date = account.expiresAt.map { " on \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
            return "Your provider reports that this account expired\(date). Renew it, or enter a new account in Playlists."
        }
        if let status = account.status, !status.isEmpty, status.caseInsensitiveCompare("Active") != .orderedSame {
            return "Your provider reports this account as \(ProviderText.clean(status, limit: 40) ?? "inactive"). Check it in Playlists."
        }
        return nil
    }

    func job(for id: UUID) -> ImportJob? { jobs[id] }

    var isEmpty: Bool { playlists.isEmpty }

    // MARK: - Adding & editing

    @discardableResult
    func addRemotePlaylist(name: String, url: URL) throws -> UUID {
        let playlist = Playlist(name: name, kind: .m3uURL, sourceHint: Redactor.describe(url))
        try insert(playlist, secrets: .make(sourceURL: url))
        startImport(id: playlist.id, source: .remote(url))
        return playlist.id
    }

    @discardableResult
    func addLocalPlaylist(name: String, fileURL: URL) throws -> UUID {
        let playlist = Playlist(name: name, kind: .m3uFile, sourceHint: fileURL.lastPathComponent)
        playlist.localFileBookmark = Self.makeBookmark(for: fileURL)
        try insert(playlist, secrets: .make(sourceURL: nil))
        startImport(id: playlist.id, source: .localFile(fileURL))
        return playlist.id
    }

    /// Adds an Xtream Codes–compatible account and starts its first sync.
    /// Credentials go to the Keychain; the store only gets the server name.
    @discardableResult
    func addXtreamPlaylist(name: String, login: XtreamLogin) throws -> UUID {
        let playlist = Playlist(name: name, kind: .xtream, sourceHint: login.server.displayName)
        try insert(playlist, secrets: .make(xtream: login))
        startImport(id: playlist.id, source: .xtream(login))
        return playlist.id
    }

    /// Server and credentials of an Xtream playlist (for the edit form and
    /// for building stream URLs). Kept out of snapshots.
    func xtreamLogin(for id: UUID) -> XtreamLogin? {
        (try? secrets.secrets(for: id))??.xtream
    }

    /// Replaces the server/credentials of an Xtream playlist and re-syncs.
    /// Favorites and history survive: they're keyed by stream id.
    func updateXtreamLogin(_ id: UUID, login: XtreamLogin) throws {
        guard let playlist = model(id) else { return }
        var stored = try loadSecrets(id)
        stored.xtream = login
        do { try secrets.save(stored, for: id) } catch { throw PlaylistImportError.secureStorage }
        playlist.sourceHint = login.server.displayName
        save()
        reloadPlaylists()
        startImport(id: id, source: .xtream(login))
    }

    /// Switches an M3U-URL playlist whose link is an Xtream `get.php` link to
    /// the provider's Xtream API (same account, same server) and syncs. The
    /// stored M3U URL is dropped; only the Xtream login is kept.
    func convertToXtream(_ id: UUID, login: XtreamLogin) throws {
        guard let playlist = model(id) else { return }
        var stored = try loadSecrets(id)
        stored.xtream = login
        stored.sourceURL = nil
        do { try secrets.save(stored, for: id) } catch { throw PlaylistImportError.secureStorage }
        playlist.kind = .xtream
        playlist.sourceHint = login.server.displayName
        save()
        reloadPlaylists()
        startImport(id: id, source: .xtream(login))
    }

    /// Re-checks the account (sign-in only, no catalog download) and stores
    /// the provider's answer. Returns the error, if any, for the UI.
    @discardableResult
    func reconnect(_ id: UUID) async -> XtreamError? {
        guard let login = xtreamLogin(for: id) else { return .missingCredentials }
        do {
            let account = try await xtreamAuthenticator.authenticate(login)
            if let playlist = model(id) {
                Self.apply(account, capabilities: nil, to: playlist)
                if playlist.status == .failed, playlist.currentGeneration > 0 {
                    playlist.status = .ready
                    playlist.lastErrorMessage = nil
                }
                save()
                reloadPlaylists()
            }
            return nil
        } catch {
            let xtream = (XtreamError.wrap(error) as? XtreamError) ?? .transport(.network(code: (error as NSError).code))
            if let playlist = model(id) {
                // An account problem is the provider's current answer: record it.
                switch xtream.category {
                case .expired, .disabled, .authentication:
                    playlist.accountCheckedAt = .now
                    if case .accountExpired = xtream { playlist.accountStatus = "Expired" }
                    if case .accountDisabled(let status) = xtream { playlist.accountStatus = status }
                default: break
                }
                playlist.lastErrorMessage = xtream.localizedDescription
                save()
                reloadPlaylists()
            }
            return xtream
        }
    }

    /// "ts" or "m3u8" for live streams of an Xtream playlist.
    func setLiveOutputFormat(_ id: UUID, _ format: String) {
        guard let playlist = model(id), LiveOutputFormat(rawValue: format) != nil else { return }
        playlist.liveOutputFormat = format
        save()
        reloadPlaylists()
    }

    private static func apply(_ account: XtreamAccount, capabilities: XtreamCapabilities?, to playlist: Playlist) {
        playlist.accountStatus = account.status
        playlist.accountExpiresAt = account.expiresAt
        playlist.accountCreatedAt = account.createdAt
        playlist.accountIsTrial = account.isTrial
        playlist.accountMaxConnections = account.maxConnections
        playlist.accountActiveConnections = account.activeConnections
        playlist.accountOutputFormats = account.allowedOutputFormats.isEmpty ? nil : account.allowedOutputFormats.joined(separator: ",")
        playlist.serverTimezone = account.timezone
        playlist.accountCheckedAt = .now
        if let capabilities { playlist.xtreamCapabilities = capabilities.raw }
    }

    /// In-memory M3U text (UI tests, self-test). Not refreshable.
    @discardableResult
    func addTextPlaylist(name: String, text: String) throws -> UUID {
        let playlist = Playlist(name: name, kind: .m3uFile, sourceHint: "Imported text")
        try insert(playlist, secrets: .make(sourceURL: nil))
        startImport(id: playlist.id, source: .text(text, baseURL: nil))
        return playlist.id
    }

    /// Remote URL of a playlist (for the edit form). Kept out of snapshots.
    func remoteURL(for id: UUID) -> URL? {
        (try? secrets.secrets(for: id))??.resolvedSourceURL
    }

    func rename(_ id: UUID, to name: String) {
        guard let playlist = model(id) else { return }
        playlist.name = name
        save()
        reloadPlaylists()
        Task { await reloadCatalog() } // playlist name is part of search text
    }

    /// Changes the source of a playlist and re-imports it.
    func updateSource(_ id: UUID, remoteURL: URL? = nil, fileURL: URL? = nil) throws {
        guard let playlist = model(id) else { return }
        if let remoteURL {
            var stored = try loadSecrets(id)
            stored.sourceURL = remoteURL.absoluteString
            do { try secrets.save(stored, for: id) } catch { throw PlaylistImportError.secureStorage }
            playlist.kind = .m3uURL
            playlist.sourceHint = Redactor.describe(remoteURL)
            save()
            reloadPlaylists()
            startImport(id: id, source: .remote(remoteURL))
        } else if let fileURL {
            playlist.kind = .m3uFile
            playlist.sourceHint = fileURL.lastPathComponent
            playlist.localFileBookmark = Self.makeBookmark(for: fileURL)
            save()
            reloadPlaylists()
            startImport(id: id, source: .localFile(fileURL))
        }
    }

    func refresh(_ id: UUID) {
        guard let playlist = model(id) else { return }
        switch playlist.kind {
        case .m3uURL, .directStream:
            guard let url = remoteURL(for: id) else {
                fail(id, message: PlaylistImportError.secureStorage.localizedDescription)
                return
            }
            startImport(id: id, source: .remote(url))
        case .xtream:
            guard let login = xtreamLogin(for: id) else {
                fail(id, message: PlaylistImportError.secureStorage.localizedDescription)
                return
            }
            startImport(id: id, source: .xtream(login))
        case .m3uFile:
            guard let bookmark = playlist.localFileBookmark else {
                fail(id, message: "This playlist was imported without file access. Edit it and choose the file again.")
                return
            }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else {
                fail(id, message: PlaylistImportError.fileNotFound.localizedDescription)
                return
            }
            if stale, let renewed = Self.makeBookmark(for: url) { playlist.localFileBookmark = renewed }
            startImport(id: id, source: .localFile(url))
        }
    }

    func refreshAll() {
        for playlist in playlists where playlist.isEnabled && jobs[playlist.id]?.isRunning != true {
            refresh(playlist.id)
        }
    }

    func cancelImport(_ id: UUID) {
        jobs[id]?.task?.cancel()
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) async {
        guard let playlist = model(id), playlist.isEnabled != enabled else { return }
        playlist.isEnabled = enabled
        save()
        reloadPlaylists()
        if !enabled { onPlaylistRemoved?(id) }
        await reloadCatalog()
    }

    func delete(_ id: UUID) async {
        if let job = jobs[id] {
            job.task?.cancel()
            await job.wait()
        }
        await details.invalidate(playlistID: id)
        jobs[id] = nil
        onPlaylistRemoved?(id)
        do {
            try context.delete(model: Favorite.self, where: #Predicate { $0.playlistID == id })
            try context.delete(model: PlaybackHistory.self, where: #Predicate { $0.playlistID == id })
            try context.delete(model: PlaybackProgress.self, where: #Predicate { $0.playlistID == id })
            if let playlist = model(id) { context.delete(playlist) }
            try context.save()
        } catch {
            lastError = "Couldn't delete the playlist."
            return
        }
        try? secrets.remove(for: id)
        reloadPlaylists()
        reloadFavoritesAndHistory()
        do {
            try await database.deleteAll(playlistID: id)
        } catch {
            log.error("Deleting channel rows failed; they will be purged at next launch")
        }
        await reloadCatalog()
    }

    // MARK: - Channels, favorites, history

    /// The URL to play. M3U: unsealed from the store. Xtream: built now from
    /// the Keychain credentials (never stored, never logged).
    func streamURL(for channel: ChannelSummary) throws -> URL {
        guard let stored = try secrets.secrets(for: channel.playlistID) else {
            throw PlaylistImportError.secureStorage
        }
        if let streamID = channel.xtreamStreamID {
            guard let login = stored.xtream else { throw PlaylistImportError.secureStorage }
            let format = channel.streamExtension ?? resolvedLiveFormat(channel.playlistID)
            return login.server.liveStreamURL(login.credentials, streamID: streamID, format: format)
        }
        return try stored.cipher.open(channel.encryptedStreamURL)
    }

    func isFavorite(_ ref: ChannelRef) -> Bool { favoriteSet.contains(ref) }

    func toggleFavorite(_ channel: ChannelSummary) {
        let playlistID = channel.playlistID, key = channel.key
        if favoriteSet.contains(channel.ref) {
            try? context.delete(model: Favorite.self, where: #Predicate { $0.playlistID == playlistID && $0.channelKey == key })
            save()
            applyFavoriteRemoval(channel.ref)
        } else {
            let row = Favorite(playlistID: playlistID, channelKey: key, channelName: channel.name)
            context.insert(row)
            save()
            applyFavoriteInsertion(LibraryEntry(row))
        }
    }

    func recordPlayback(_ channel: ChannelSummary) {
        let playlistID = channel.playlistID, key = channel.key
        var descriptor = FetchDescriptor<PlaybackHistory>(predicate: #Predicate { $0.playlistID == playlistID && $0.channelKey == key })
        descriptor.fetchLimit = 1
        if let existing = try? context.fetch(descriptor).first {
            existing.lastWatchedAt = .now
            existing.playCount += 1
            existing.channelName = channel.name
        } else {
            context.insert(PlaybackHistory(playlistID: playlistID, channelKey: key, channelName: channel.name))
        }
        save()
        trimHistory()
        reloadHistory()
    }

    func clearHistory() {
        try? context.delete(model: PlaybackHistory.self)
        save()
        reloadHistory()
    }

    /// Keeps the newest `historyLimit` entries. Runs on saved data only:
    /// `fetchOffset` is not applied to unsaved inserts.
    func trimHistory() {
        guard let count = try? context.fetchCount(FetchDescriptor<PlaybackHistory>()), count > Self.historyLimit else { return }
        var descriptor = FetchDescriptor<PlaybackHistory>(sortBy: [SortDescriptor(\.lastWatchedAt, order: .forward)])
        descriptor.fetchLimit = count - Self.historyLimit
        descriptor.includePendingChanges = false
        for old in (try? context.fetch(descriptor)) ?? [] { context.delete(old) }
        save()
    }

    // MARK: - Import pipeline

    private func startImport(id: UUID, source: PlaylistSource) {
        guard let playlist = model(id) else { return }
        jobs[id]?.task?.cancel()

        let generation = max(playlist.currentGeneration, issuedGenerations[id] ?? 0) + 1
        issuedGenerations[id] = generation

        let cipher: StreamURLCipher
        do {
            cipher = try loadSecrets(id).cipher
        } catch {
            fail(id, message: PlaylistImportError.secureStorage.localizedDescription)
            return
        }

        playlist.status = .importing
        playlist.lastErrorMessage = nil
        save()
        reloadPlaylists()

        let job = ImportJob(playlistID: id)
        jobs[id] = job
        let importer = importer, database = database, name = playlist.name

        let recorder = ImportDiagnosticsRecorder()
        job.task = Task { [weak self] in
            do {
                let summary = try await ImportDiagnosticsRecorder.$current.withValue(recorder) {
                    try await importer.importPlaylist(
                        from: source, playlistID: id, playlistName: name, generation: generation, cipher: cipher
                    ) { phase in
                        Task { @MainActor in job.update(phase) }
                    }
                }
                try Task.checkCancellation()
                try await database.activateGeneration(generation, playlistID: id)
                await self?.finishImport(id: id, generation: generation, summary: summary, job: job)
            } catch {
                try? await database.discardGeneration(generation, playlistID: id)
                self?.failImport(id: id, error: error, job: job, diagnostics: recorder.diagnostics)
            }
        }
    }

    private func finishImport(id: UUID, generation: Int, summary: ImportSummary, job: ImportJob) async {
        guard let playlist = model(id) else {
            try? await database.deleteAll(playlistID: id)
            return
        }
        // New catalog: cached details may describe removed or changed titles.
        await details.invalidate(playlistID: id)
        playlist.currentGeneration = generation
        playlist.status = .ready
        playlist.lastErrorMessage = nil
        playlist.lastRefreshedAt = .now
        playlist.channelCount = summary.channelCount
        playlist.groupCount = summary.groupCount
        playlist.lastSkippedCount = summary.skippedCount
        playlist.lastDuplicateCount = summary.duplicateCount
        playlist.hasEPGSource = !summary.epgURLs.isEmpty
        if summary.isDirectStream, playlist.kind == .m3uURL { playlist.kind = .directStream }
        if !summary.isDirectStream, playlist.kind == .directStream { playlist.kind = .m3uURL }
        if summary.xtream == nil {
            playlist.movieCount = summary.m3uMovieCount
            playlist.movieCategoryCount = summary.m3uMovieCategoryCount
            playlist.seriesCount = 0
            playlist.seriesCategoryCount = 0
        }
        if let xtream = summary.xtream {
            Self.apply(xtream.account, capabilities: xtream.capabilities, to: playlist)
            playlist.movieCount = xtream.movieCount
            playlist.seriesCount = xtream.seriesCount
            playlist.movieCategoryCount = xtream.movieCategoryCount
            playlist.seriesCategoryCount = xtream.seriesCategoryCount
            // Keep a format the user picked if the account still allows it.
            let allowed = xtream.account.allowedOutputFormats.map { $0.lowercased() }
            if !allowed.isEmpty, playlist.liveOutputFormat != LiveOutputFormat.automatic.rawValue,
               !allowed.contains(playlist.liveOutputFormat) { playlist.liveOutputFormat = xtream.liveFormat }
        }
        if var stored = try? secrets.secrets(for: id) {
            stored.epgURLs = summary.epgURLs.map(\.absoluteString)
            try? secrets.save(stored, for: id)
        }
        save()
        reloadPlaylists()
        log.info("Imported playlist: \(summary.channelCount) channels, \(summary.groupCount) groups, \(summary.skippedCount) skipped, \(summary.duplicateCount) duplicates")
        await reloadCatalog()
        job.complete(.finished(summary))
    }

    private func failImport(id: UUID, error: Error, job: ImportJob, diagnostics: ImportDiagnostics? = nil) {
        let cancelled = error is CancellationError
        if let playlist = model(id) {
            if cancelled {
                playlist.status = playlist.currentGeneration > 0 ? .ready : .idle
                playlist.lastErrorMessage = playlist.currentGeneration > 0 ? nil : "Import was cancelled."
            } else {
                playlist.status = .failed
                playlist.lastErrorMessage = Self.message(for: error)
                if let xtream = error as? XtreamError {
                    switch xtream {
                    case .accountExpired: playlist.accountStatus = "Expired"; playlist.accountCheckedAt = .now
                    case .accountDisabled(let status): playlist.accountStatus = status; playlist.accountCheckedAt = .now
                    default: break
                    }
                }
            }
            save()
            reloadPlaylists()
        }
        if cancelled {
            job.complete(.cancelled)
        } else {
            let retryable = (error as? PlaylistImportError)?.isRetryable ?? (error as? XtreamError)?.isRetryable ?? true
            job.complete(.failed(message: Self.message(for: error), retryable: retryable), diagnostics: diagnostics,
                         xtreamError: error as? XtreamError)
            let status = diagnostics?.httpStatus.map { " status=\($0)" } ?? ""
            log.error("Import failed\(status, privacy: .public): \(Self.message(for: error), privacy: .public)")
        }
    }

    private func fail(_ id: UUID, message: String) {
        guard let playlist = model(id) else { return }
        playlist.status = .failed
        playlist.lastErrorMessage = message
        save()
        reloadPlaylists()
        let job = ImportJob(playlistID: id)
        job.complete(.failed(message: message, retryable: false))
        jobs[id] = job
    }

    static func message(for error: Error) -> String {
        if let importError = error as? PlaylistImportError {
            return importError.localizedDescription
        }
        if let xtreamError = error as? XtreamError {
            return xtreamError.localizedDescription
        }
        // Never echo arbitrary error text verbatim: it may contain URLs.
        return Redactor.scrub("An unexpected error occurred: \(error.localizedDescription)")
    }

    // MARK: - Helpers

    private func insert(_ playlist: Playlist, secrets newSecrets: PlaylistSecrets) throws {
        playlist.sortOrder = (fetchPlaylists().map(\.sortOrder).max() ?? -1) + 1
        do {
            try secrets.save(newSecrets, for: playlist.id)
        } catch {
            throw PlaylistImportError.secureStorage
        }
        context.insert(playlist)
        do {
            try context.save()
        } catch {
            try? secrets.remove(for: playlist.id)
            throw PlaylistImportError.persistence
        }
        reloadPlaylists()
    }

    private func loadSecrets(_ id: UUID) throws -> PlaylistSecrets {
        guard let stored = try secrets.secrets(for: id) else { throw PlaylistImportError.secureStorage }
        return stored
    }

    func model(_ id: UUID) -> Playlist? {
        var descriptor = FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func fetchPlaylists() -> [Playlist] {
        let descriptor = FetchDescriptor<Playlist>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    func save() {
        do {
            try context.save()
        } catch {
            lastError = "Couldn't save changes to the library."
            log.error("Save failed")
        }
    }

    /// Security-scoped, read-only bookmark so the file can be re-read on refresh.
    static func makeBookmark(for fileURL: URL) -> Data? {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }
        return try? fileURL.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil, relativeTo: nil
        )
    }
}
