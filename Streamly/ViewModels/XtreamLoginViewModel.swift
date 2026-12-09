import Foundation
import Observation

/// State for the Xtream Codes login sheet: validation, Test Connection,
/// adding the account and following its first sync. Credentials stay in
/// memory here and go to the Keychain through `PlaylistLibrary`.
@MainActor
@Observable
final class XtreamLoginViewModel {
    enum Phase: Equatable {
        case idle
        case connecting
        case authenticating
        case synchronizing(String)
        case success(String)
        case authenticationFailed(String)
        case accountExpired(String)
        case accountDisabled(String)
        case serverUnavailable(String)
        case timeout(String)
        case failed(String)
        case cancelled

        var isBusy: Bool {
            switch self {
            case .connecting, .authenticating, .synchronizing: true
            default: false
            }
        }

        var isError: Bool {
            switch self {
            case .authenticationFailed, .accountExpired, .accountDisabled, .serverUnavailable, .timeout, .failed: true
            default: false
            }
        }

        var title: String {
            switch self {
            case .idle: ""
            case .connecting: "Connecting…"
            case .authenticating: "Signing in…"
            case .synchronizing: "Synchronizing…"
            case .success: "Connected"
            case .authenticationFailed: "Authentication failed"
            case .accountExpired: "Account expired"
            case .accountDisabled: "Account disabled"
            case .serverUnavailable: "Server unavailable"
            case .timeout: "Connection timed out"
            case .failed: "Couldn't connect"
            case .cancelled: "Cancelled"
            }
        }

        var detail: String? {
            switch self {
            case .synchronizing(let text), .success(let text), .authenticationFailed(let text), .accountExpired(let text),
                 .accountDisabled(let text), .serverUnavailable(let text), .timeout(let text), .failed(let text): text
            default: nil
            }
        }

        static func from(_ error: XtreamError) -> Phase {
            let message = error.localizedDescription
            switch error.category {
            case .authentication: return .authenticationFailed(message)
            case .expired: return .accountExpired(message)
            case .disabled: return .accountDisabled(message)
            case .timeout: return .timeout(message)
            case .unavailable: return .serverUnavailable(message)
            case .other: return .failed(message)
            }
        }
    }

    /// nil = adding a new account.
    let playlistID: UUID?
    var name: String
    var serverText: String
    var username: String
    var password: String
    var showsPassword = false
    private(set) var phase: Phase = .idle
    /// Account summary after a successful Test Connection.
    private(set) var testedAccount: XtreamAccount?
    /// Playlist whose first sync this sheet follows.
    private(set) var activePlaylistID: UUID?
    private(set) var attemptedSubmit = false
    /// The sheet can close (sync finished, or edit saved).
    private(set) var isFinished = false

    @ObservationIgnored private let library: PlaylistLibrary
    @ObservationIgnored private let authenticator: XtreamAuthenticating
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var followTask: Task<Void, Never>?

    init(library: PlaylistLibrary, playlistID: UUID? = nil, authenticator: XtreamAuthenticating? = nil) {
        self.library = library
        self.playlistID = playlistID
        self.authenticator = authenticator ?? library.xtreamAuthenticator
        if let playlistID, let login = library.xtreamLogin(for: playlistID) {
            name = library.playlist(playlistID)?.name ?? ""
            var server = login.server.baseURL.absoluteString
            while server.hasSuffix("/") { server.removeLast() }
            serverText = server
            username = login.credentials.username
            password = login.credentials.password
        } else {
            name = library.playlist(playlistID ?? UUID())?.name ?? ""
            serverText = ""
            username = ""
            password = ""
        }
    }

    var title: String { playlistID == nil ? "Add Xtream Codes Account" : "Edit Xtream Codes Account" }
    var submitTitle: String { playlistID == nil ? "Add Playlist" : "Save & Reconnect" }

    // MARK: Validation

    var parsedServer: Result<XtreamServer.Parsed, XtreamServer.ParseError> { XtreamServer.parse(serverText) }

    var serverMessage: String? {
        switch parsedServer {
        case .failure(let error):
            return attemptedSubmit || serverText.count > 10 ? error.localizedDescription : nil
        case .success(let parsed):
            if parsed.server.isSecure { return nil }
            return "This connection isn't encrypted (http://): your username and password are sent in clear text. Use https:// if your provider supports it."
        }
    }

    var serverIsInsecure: Bool {
        if case .success(let parsed) = parsedServer { return !parsed.server.isSecure }
        return false
    }

    var credentialsMessage: String? {
        guard attemptedSubmit else { return nil }
        if username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty {
            return XtreamError.missingCredentials.localizedDescription
        }
        return nil
    }

    var isBusy: Bool { phase.isBusy }

    var canSubmit: Bool {
        guard !isBusy, !isFinished else { return false }
        guard case .success = parsedServer else { return false }
        return !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    /// A pasted get.php / player_api.php link fills the username and password.
    func serverTextChanged() {
        guard case .success(let parsed) = parsedServer,
              parsed.embeddedUsername != nil || parsed.embeddedPassword != nil else { return }
        if let user = parsed.embeddedUsername { username = user }
        if let pass = parsed.embeddedPassword { password = pass }
        var base = parsed.server.baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        serverText = base
    }

    private var login: XtreamLogin? {
        guard case .success(let parsed) = parsedServer else { return nil }
        return XtreamLogin(server: parsed.server,
                           credentials: XtreamCredentials(username: username.trimmingCharacters(in: .whitespaces), password: password))
    }

    var resolvedName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if case .success(let parsed) = parsedServer { return parsed.server.baseURL.host() ?? "Xtream" }
        return "Xtream"
    }

    // MARK: Actions

    /// Signs in without adding anything and shows the account summary.
    func testConnection() {
        attemptedSubmit = true
        guard canSubmit, let login else { return }
        testedAccount = nil
        phase = .connecting
        task = Task {
            do {
                let account = try await authenticator.authenticate(login)
                guard !Task.isCancelled else { return }
                testedAccount = account
                phase = .success(Self.summary(of: account))
            } catch {
                handle(error)
            }
        }
    }

    /// Checks the account, then adds it (or saves the new credentials) and
    /// follows the sync. Ignored while busy (no duplicate submissions).
    func submit() {
        attemptedSubmit = true
        guard canSubmit, let login else { return }
        testedAccount = nil
        phase = .connecting
        let name = resolvedName
        task = Task {
            do {
                // Check first: a wrong password never creates a playlist.
                _ = try await authenticator.authenticate(login)
                try Task.checkCancellation()
                let id: UUID
                if let playlistID {
                    if name != library.playlist(playlistID)?.name { library.rename(playlistID, to: name) }
                    try library.updateXtreamLogin(playlistID, login: login)
                    id = playlistID
                } else if let existing = activePlaylistID {
                    // Retrying after a failed first sync with corrected details.
                    try library.updateXtreamLogin(existing, login: login)
                    library.rename(existing, to: name)
                    id = existing
                } else {
                    id = try library.addXtreamPlaylist(name: name, login: login)
                }
                activePlaylistID = id
                phase = .authenticating
                follow(id)
            } catch {
                handle(error)
            }
        }
    }

    private func follow(_ id: UUID) {
        followTask?.cancel()
        followTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                guard let job = self.library.job(for: id) else { return }
                switch job.state {
                case .running(let phase):
                    if case .authenticating = phase { self.phase = .authenticating }
                    else if case .connecting = phase { self.phase = .authenticating }
                    else { self.phase = .synchronizing(phase.label) }
                case .finished(let summary):
                    self.phase = .success(summary.description)
                    self.isFinished = true
                    return
                case .failed(let message, _):
                    self.phase = job.xtreamError.map(Phase.from) ?? .failed(message)
                    return
                case .cancelled:
                    self.phase = .cancelled
                    return
                }
                await withCheckedContinuation { continuation in
                    withObservationTracking { _ = job.state } onChange: { continuation.resume() }
                }
            }
        }
    }

    private func handle(_ error: Error) {
        if error is CancellationError || Task.isCancelled {
            phase = .cancelled
            return
        }
        let wrapped = XtreamError.wrap(error)
        if wrapped is CancellationError { phase = .cancelled; return }
        if let xtream = wrapped as? XtreamError {
            phase = .from(xtream)
        } else {
            phase = .failed(PlaylistLibrary.message(for: error))
        }
    }

    /// Stops a running check or sync. The sheet stays open.
    func cancel() {
        task?.cancel()
        if let activePlaylistID, library.job(for: activePlaylistID)?.isRunning == true {
            library.cancelImport(activePlaylistID)
        } else if phase.isBusy {
            phase = .cancelled
        }
    }

    /// Called when the sheet closes: an account added here that never synced
    /// is removed (with its Keychain item) rather than left half-created.
    func dismiss() async {
        task?.cancel()
        followTask?.cancel()
        guard playlistID == nil, let id = activePlaylistID else { return }
        if let job = library.job(for: id), job.isRunning {
            library.cancelImport(id)
            await job.wait()
        }
        if (library.playlist(id)?.currentGeneration ?? 0) == 0 {
            await library.delete(id)
        }
    }

    static func summary(of account: XtreamAccount) -> String {
        var parts: [String] = []
        if let status = account.status { parts.append("Status: \(status)") }
        if let expires = account.expiresAt {
            parts.append("Expires \(expires.formatted(date: .abbreviated, time: .omitted))")
        }
        if let max = account.maxConnections {
            if let active = account.activeConnections { parts.append("\(active) of \(max) connections in use") }
            else { parts.append("Up to \(max) connections") }
        }
        return parts.joined(separator: " · ")
    }
}
