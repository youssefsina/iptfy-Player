// Driver for scripts/http-integration-check.sh: runs the app's real
// downloader, diagnostics and connection tester against server.py.
import Foundation

let port = CommandLine.arguments[1]
let user = "synthetic-user", pass = "synthetic-pass"
func url(_ path: String) -> URL {
    URL(string: "http://127.0.0.1:\(port)\(path)?username=\(user)&password=\(pass)&type=m3u_plus&output=ts")!
}
var failures = 0
@MainActor func check(_ ok: Bool, _ name: String) {
    print("\(ok ? "ok  " : "FAIL") \(name)")
    if !ok { failures += 1 }
}
func noSecrets(_ text: String) -> Bool { !text.contains(user) && !text.contains(pass) }

let downloader = URLSessionPlaylistDownloader()

func download(_ u: URL) async -> (Result<DownloadedPlaylist, Error>, ImportDiagnostics?) {
    let recorder = ImportDiagnosticsRecorder()
    let result: Result<DownloadedPlaylist, Error> = await ImportDiagnosticsRecorder.$current.withValue(recorder) {
        do { return .success(try await downloader.download(from: u) { _ in }) } catch { return .failure(error) }
    }
    return (result, recorder.diagnostics)
}

// 1. A real "HTTP/1.1 884 Unknown" response.
let (refused, d884) = await download(url("/refused/get.php"))
if case .failure(let e as PlaylistImportError) = refused { check(e == .httpStatus(884), "884 is reported as HTTP 884") } else { check(false, "884 fails") }
check(d884?.bodyKind == .html && d884?.bodyExcerpt?.contains("disabled") == true, "884 error body captured")
check(noSecrets(d884?.report ?? user), "884 diagnostics contain no credentials")

// 2. gzip body with a wrong Content-Type.
let (gz, _) = await download(url("/gzip/get.php"))
let gzText = (try? gz.get()).map { String(decoding: $0.data, as: UTF8.self) } ?? ""
check(gzText.hasPrefix("#EXTM3U") && gzText.contains("الجزيرة مباشر"), "gzip response decoded transparently")

// 3. Redirect.
let (redirected, dr) = await download(url("/redirect/get.php"))
check(((try? redirected.get())?.data.count ?? 0) > 0, "redirect followed")
check(dr?.redirects == ["http://127.0.0.1:\(port)"], "redirect origin recorded")

// 4. Large chunked download without Content-Length.
let started = ContinuousClock.now
let (big, _) = await download(url("/chunked/get.php"))
let bigData = (try? big.get())?.data ?? Data()
check(bigData.count > 10_000_000, "large chunked playlist downloaded (\(bigData.count / 1_000_000) MB in \(ContinuousClock.now - started))")
let parsed = M3UParser(options: .init(baseURL: nil, allowFileURLs: false)).parse(String(decoding: bigData, as: UTF8.self))
check(parsed.entries.count == 200_000, "200,000 channels parsed")

// 5. Connection test against the refusing panel.
let report = await URLSessionConnectionTester().testConnection(to: url("/refused/get.php"))
check(report.conclusion.contains("account is active") && report.conclusion.contains("884"), "connection test explains 884")
check(noSecrets(report.text), "connection report contains no credentials")

// Xtream API over real HTTP (gzip JSON, 401, 429, 503 → retry, large list).
func xtreamLogin(_ user: String) -> XtreamLogin {
    let parsed = try! XtreamServer.parse("http://127.0.0.1:\(port)/xtream/").get()
    return XtreamLogin(server: parsed.server, credentials: XtreamCredentials(username: user, password: "synthetic+pass/1"))
}
let fastRetry = RetryPolicy(maxAttempts: 3, baseDelay: .milliseconds(50))
let auth = XtreamAuthenticationService(transport: downloader, retry: fastRetry)
do {
    let account = try await auth.authenticate(xtreamLogin("synthetic-user"))
    check(account.status == "Active" && account.maxConnections == 1, "xtream: sign-in over gzip JSON")
} catch { check(false, "xtream: sign-in (\(error))") }
do { _ = try await auth.authenticate(xtreamLogin("someone-else")); check(false, "xtream: wrong user rejected") }
catch { check((error as? XtreamError) == .authenticationFailed, "xtream: auth 0 → authentication failed") }
do { _ = try await auth.authenticate(xtreamLogin("expired-user")); check(false, "xtream: expired rejected") }
catch { check((error as? XtreamError)?.category == .expired, "xtream: expired account reported as expired") }
do { _ = try await auth.authenticate(xtreamLogin("unauthorized")); check(false, "xtream: 401 rejected") }
catch { check((error as? XtreamError)?.category == .authentication, "xtream: HTTP 401 → authentication, not retried") }
do { _ = try await XtreamAPIClient(login: xtreamLogin("ratelimited"), transport: downloader, retry: fastRetry).liveStreams(); check(false, "xtream: 429") }
catch { check((error as? XtreamError) == .rateLimited, "xtream: HTTP 429 → rate limited after bounded retries") }
do {
    let list = try await XtreamAPIClient(login: xtreamLogin("flaky"), transport: downloader, retry: fastRetry).liveStreams()
    check(list.elements.count == 2, "xtream: 503 retried with backoff, then succeeded")
} catch { check(false, "xtream: flaky (\(error))") }
do {
    let start = ContinuousClock.now
    let list = try await XtreamAPIClient(login: xtreamLogin("big-user"), transport: downloader).liveStreams()
    check(list.elements.count == 10_000, "xtream: 10,000 live streams fetched + decoded in \(ContinuousClock.now - start)")
} catch { check(false, "xtream: big list (\(error))") }
do {
    let info = try await XtreamAPIClient(login: xtreamLogin("synthetic-user"), transport: downloader).seriesInfo(seriesID: 301)
    // The mock lists season 1 out of order (the app sorts it): check content, not position.
    let season1 = info.seasons.first { $0.number == 1 }?.episodes.map(\.title) ?? []
    check(Set(season1) == ["Pilot", "Second"] && info.seasons.count == 3, "xtream: series details on demand")
} catch { check(false, "xtream: series info (\(error))") }
check(noSecrets(XtreamError.transport(.httpStatus(403)).localizedDescription), "xtream: errors contain no credentials")

print(failures == 0 ? "HTTP_INTEGRATION PASS" : "HTTP_INTEGRATION FAIL (\(failures))")
exit(failures == 0 ? 0 : 1)
