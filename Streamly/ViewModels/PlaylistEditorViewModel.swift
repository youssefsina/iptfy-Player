import Foundation
import Observation

/// State for the Add / Edit Playlist sheet: validation, submission and
/// following the resulting import (progress, cancel, retry).
@MainActor
@Observable
final class PlaylistEditorViewModel {
    enum SourceType: String, CaseIterable, Identifiable {
        case url, file
        var id: String { rawValue }
        var title: String { self == .url ? "URL" : "File" }
    }

    enum Mode: Equatable {
        case add
        case edit(UUID)
    }

    let mode: Mode
    var name: String
    var sourceType: SourceType
    var urlText: String
    private(set) var fileURL: URL?
    /// Playlist whose import this sheet is following.
    private(set) var activePlaylistID: UUID?
    private(set) var submitError: String?
    /// True once the user pressed Import/Save (shows validation errors).
    private(set) var attemptedSubmit = false

    /// For Xtream-style `get.php?username=…&password=…` links: import through
    /// the provider's Xtream API (player_api.php) instead of downloading the
    /// M3U file. Many panels refuse the M3U export (e.g. HTTP 884) while the
    /// API works for the same account. On by default when adding.
    var useXtreamAPI = true

    /// Set while the "Test Connection" sheet is shown.
    var connectionTest: ConnectionTestViewModel?

    @ObservationIgnored private let library: PlaylistLibrary
    @ObservationIgnored private let connectionTester: ConnectionTesting?
    @ObservationIgnored private let originalURLText: String
    @ObservationIgnored private let originalName: String

    init(library: PlaylistLibrary, mode: Mode, prefillURL: URL? = nil, prefillFile: URL? = nil,
         connectionTester: ConnectionTesting? = nil) {
        self.library = library
        self.connectionTester = connectionTester
        self.mode = mode
        var name = ""
        var urlText = ""
        var fileURL: URL?
        var sourceType = SourceType.url
        switch mode {
        case .add:
            urlText = prefillURL?.absoluteString ?? ""
            fileURL = prefillFile
            if let prefillFile {
                sourceType = .file
                name = prefillFile.deletingPathExtension().lastPathComponent
            }
        case .edit(let id):
            let info = library.playlist(id)
            name = info?.name ?? ""
            sourceType = info?.kind == .m3uFile ? .file : .url
            urlText = library.remoteURL(for: id)?.absoluteString ?? ""
        }
        self.name = name
        self.urlText = urlText
        self.fileURL = fileURL
        self.sourceType = sourceType
        originalURLText = urlText
        originalName = name
        if case .edit(let id) = mode {
            // Editing: only switch a playlist that currently fails.
            useXtreamAPI = library.playlist(id)?.status == .failed
        }
    }

    /// The Xtream login hidden in an Xtream-style M3U link, if any.
    var xtreamLink: XtreamLogin? {
        guard sourceType == .url, case .valid(let url) = urlValidation,
              url.lastPathComponent.lowercased() == "get.php",
              case .success(let parsed) = XtreamServer.parse(urlText),
              let username = parsed.embeddedUsername, let password = parsed.embeddedPassword else { return nil }
        return XtreamLogin(server: parsed.server, credentials: XtreamCredentials(username: username, password: password))
    }

    /// The import will go through the Xtream API.
    var importsViaXtream: Bool { useXtreamAPI && xtreamLink != nil }

    /// After a failed M3U import of an Xtream-style link: offer the API.
    var canSwitchToXtream: Bool {
        guard let activePlaylistID, xtreamLink != nil, library.playlist(activePlaylistID)?.kind != .xtream else { return false }
        if case .failed = job?.state { return true }
        return false
    }

    func switchToXtream() {
        guard let activePlaylistID, let login = xtreamLink else { return }
        do {
            try library.convertToXtream(activePlaylistID, login: login)
            useXtreamAPI = true
            isEditingAgain = false
        } catch {
            submitError = PlaylistLibrary.message(for: error)
        }
    }

    var title: String { mode == .add ? "Add Playlist" : "Edit Playlist" }

    var job: ImportJob? { activePlaylistID.flatMap(library.job(for:)) }

    /// User chose "Edit Source" after a failure: show the form again.
    private(set) var isEditingAgain = false

    /// The job shown instead of the form (nil while editing).
    var visibleJob: ImportJob? { isEditingAgain ? nil : job }

    func backToForm() { isEditingAgain = true }

    var isImporting: Bool { job?.isRunning == true }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Validation

    enum URLValidation: Equatable {
        case valid(URL)
        case invalid(String)
    }

    static func validate(_ text: String) -> URLValidation {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid("Enter the playlist's URL.") }
        guard !trimmed.contains(where: \.isWhitespace) else { return .invalid("The URL can't contain spaces.") }
        guard let url = URL(string: trimmed) else { return .invalid("This isn't a valid URL.") }
        guard let scheme = url.scheme?.lowercased(), trimmed.contains("://") else {
            return .invalid("Include http:// or https:// at the start of the address.")
        }
        guard scheme == "http" || scheme == "https" else {
            return trimmed.contains("://")
                ? .invalid("Only http:// and https:// addresses are supported.")
                : .invalid("Include http:// or https:// at the start of the address.")
        }
        guard let host = url.host(percentEncoded: false), !host.isEmpty else {
            return .invalid("The URL is missing a server name.")
        }
        return .valid(url)
    }

    var urlValidation: URLValidation { Self.validate(urlText) }

    /// Shown under the URL field (after the first submit attempt, or as soon
    /// as the user has typed something that's clearly wrong).
    var urlMessage: String? {
        guard sourceType == .url else { return nil }
        if case .invalid(let message) = urlValidation, attemptedSubmit || urlText.count > 8 { return message }
        if case .valid(let url) = urlValidation, url.scheme?.lowercased() == "http" {
            return "This connection isn't encrypted (http://): your provider credentials are sent in clear text. Use https:// if your provider supports it."
        }
        return nil
    }

    var urlIsInsecureWarning: Bool {
        if case .valid(let url) = urlValidation { return url.scheme?.lowercased() == "http" }
        return false
    }

    var canSubmit: Bool {
        guard !isImporting else { return false }
        switch sourceType {
        case .url:
            if case .valid = urlValidation { return true }
            return false
        case .file:
            return fileURL != nil || (mode != .add && library.playlist(editID ?? UUID())?.kind == .m3uFile)
        }
    }

    private var editID: UUID? { if case .edit(let id) = mode { id } else { nil } }

    func chooseFile(_ url: URL) {
        guard PlaylistImportService.playlistExtensions.contains(url.pathExtension.lowercased()) else {
            submitError = PlaylistImportError.unsupportedFileType.localizedDescription
            return
        }
        submitError = nil
        fileURL = url
        sourceType = .file
        if trimmedName.isEmpty { name = url.deletingPathExtension().lastPathComponent }
    }

    // MARK: Actions

    /// Returns `true` when the sheet can close immediately (nothing to import).
    @discardableResult
    func submit() -> Bool {
        attemptedSubmit = true
        submitError = nil
        guard canSubmit else { return false }
        isEditingAgain = false
        do {
            switch mode {
            case .add:
                if let existing = activePlaylistID {
                    // Retrying after a failure with a corrected source.
                    try applySource(to: existing)
                    library.rename(existing, to: resolvedName)
                } else if importsViaXtream, let login = xtreamLink {
                    activePlaylistID = try library.addXtreamPlaylist(name: resolvedName, login: login)
                } else {
                    switch sourceType {
                    case .url:
                        guard case .valid(let url) = urlValidation else { return false }
                        activePlaylistID = try library.addRemotePlaylist(name: resolvedName, url: url)
                    case .file:
                        guard let fileURL else { return false }
                        activePlaylistID = try library.addLocalPlaylist(name: resolvedName, fileURL: fileURL)
                    }
                }
                return false
            case .edit(let id):
                if trimmedName != originalName, !trimmedName.isEmpty { library.rename(id, to: trimmedName) }
                let sourceChanged = sourceType == .url ? urlText != originalURLText : fileURL != nil
                if importsViaXtream, let login = xtreamLink, library.playlist(id)?.kind != .xtream,
                   sourceChanged || library.playlist(id)?.status == .failed {
                    try library.convertToXtream(id, login: login)
                    activePlaylistID = id
                    return false
                }
                guard sourceChanged else { return true }
                try applySource(to: id)
                activePlaylistID = id
                return false
            }
        } catch {
            submitError = PlaylistLibrary.message(for: error)
            return false
        }
    }

    private func applySource(to id: UUID) throws {
        if let login = xtreamLink, importsViaXtream || library.playlist(id)?.kind == .xtream {
            if library.playlist(id)?.kind == .xtream { try library.updateXtreamLogin(id, login: login) }
            else { try library.convertToXtream(id, login: login) }
            return
        }
        switch sourceType {
        case .url:
            guard case .valid(let url) = urlValidation else { return }
            try library.updateSource(id, remoteURL: url)
        case .file:
            if let fileURL { try library.updateSource(id, fileURL: fileURL) } else { library.refresh(id) }
        }
    }

    var resolvedName: String {
        if !trimmedName.isEmpty { return trimmedName }
        switch sourceType {
        case .url:
            if case .valid(let url) = urlValidation { return url.host(percentEncoded: false) ?? "Playlist" }
            return "Playlist"
        case .file:
            return fileURL?.deletingPathExtension().lastPathComponent ?? "Playlist"
        }
    }

    func cancelImport() {
        guard let activePlaylistID else { return }
        library.cancelImport(activePlaylistID)
    }

    /// The remote URL the last import used (or the one in the form).
    private var testableURL: URL? {
        if let activePlaylistID, let stored = library.remoteURL(for: activePlaylistID), !isEditingAgain {
            return stored
        }
        if sourceType == .url, case .valid(let url) = urlValidation { return url }
        return nil
    }

    var canTestConnection: Bool { connectionTester != nil && testableURL != nil }

    func testConnection() {
        guard let connectionTester, let url = testableURL else { return }
        connectionTest = ConnectionTestViewModel(url: url, tester: connectionTester)
    }

    func retry() {
        guard let activePlaylistID else { return }
        library.refresh(activePlaylistID)
    }

    /// Called when the sheet closes. A playlist added in this sheet that never
    /// imported successfully is removed rather than left half-created.
    func dismiss() async {
        guard mode == .add, let id = activePlaylistID else { return }
        if let job = library.job(for: id), job.isRunning {
            library.cancelImport(id)
            await job.wait()
        }
        if (library.playlist(id)?.currentGeneration ?? 0) == 0 {
            await library.delete(id)
        }
    }
}
