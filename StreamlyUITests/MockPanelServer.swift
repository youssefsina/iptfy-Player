import Foundation
import Network

/// A tiny HTTP/1.1 server on 127.0.0.1 that imitates an IPTV panel, for UI
/// tests that need the app to talk real HTTP. Synthetic data only.
///
/// Routes (query strings are ignored except for echoing the username, so
/// tests can prove it is scrubbed):
/// - `/refused/get.php`: `HTTP/1.1 884 Unknown` with an HTML explanation
/// - `/refused/player_api.php`: an active Xtream account (JSON)
/// - `/ok/get.php`: a small M3U Plus playlist
/// - `/xtream/player_api.php`: an Xtream-compatible API. Username `good` is
///   active, `expired` is expired, `slow` is active but its channel list takes
///   `slowDelay` seconds; anything else gets `auth: 0`.
final class MockPanelServer: @unchecked Sendable {
    static let playlist = """
    #EXTM3U
    #EXTINF:-1 tvg-id="news" tvg-chno="101" group-title="News",Mock News HD
    http://stream.example.invalid/u/p/1001
    #EXTINF:-1 tvg-id="aj" group-title="عربي",الجزيرة مباشر
    http://stream.example.invalid/u/p/1002.ts
    #EXTINF:-1 tvg-id="f2" group-title="France",France 2 Télé
    http://stream.example.invalid/u/p/1003.m3u8

    """

    private let listener: NWListener
    private let queue = DispatchQueue(label: "MockPanelServer")

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the port.
    func start() throws -> UInt16 {
        let ready = DispatchSemaphore(value: 0)
        let failure = LockedBox<Error?>(nil)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed(let error): failure.value = error; ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
        if let error = failure.value { throw error }
        return listener.port?.rawValue ?? 0
    }

    func stop() { listener.cancel() }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                self.respond(to: head, on: connection)
            } else if done || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private func respond(to head: String, on connection: NWConnection) {
        let target = head.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let components = URLComponents(string: target)
        let path = components?.path ?? target
        let user = components?.queryItems?.first { $0.name == "username" }?.value ?? ""
        let action = components?.queryItems?.first { $0.name == "action" }?.value

        let (status, reason, type, body): (Int, String, String, String)
        switch path {
        case "/refused/get.php":
            (status, reason, type, body) = (884, "Unknown", "text/html",
                "<html><body><h1>Error</h1>Playlist download disabled for \(user)</body></html>")
        case "/refused/player_api.php":
            (status, reason, type, body) = (200, "OK", "application/json", """
            {"user_info":{"username":"\(user)","auth":1,"status":"Active","exp_date":"4102444800","active_cons":"0","max_connections":"1","allowed_output_formats":["m3u8","ts"]}}
            """)
        case "/ok/get.php":
            (status, reason, type, body) = (200, "OK", "application/octet-stream", Self.playlist)
        case "/xtream/player_api.php":
            (status, reason, type, body) = (200, "OK", "application/json", Self.xtream(user: user, action: action))
            if user == "slow", action == "get_live_streams" {
                let payload = Data(body.utf8)
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
                queue.asyncAfter(deadline: .now() + Self.slowDelay) {
                    connection.send(content: Data(header.utf8) + payload, completion: .contentProcessed { _ in connection.cancel() })
                }
                return
            }
        default:
            (status, reason, type, body) = (404, "Not Found", "text/plain", "not found")
        }
        let payload = Data(body.utf8)
        let header = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8) + payload, completion: .contentProcessed { _ in connection.cancel() })
    }
}

extension MockPanelServer {
    static let slowDelay: TimeInterval = 20

    static func xtream(user: String, action: String?) -> String {
        guard ["good", "expired", "slow"].contains(user) else {
            return #"{"user_info":{"auth":0}}"#
        }
        switch action {
        case nil:
            let (status, exp) = user == "expired" ? ("Expired", "1600000000") : ("Active", "4102444800")
            return """
            {"user_info":{"username":"\(user)","auth":1,"status":"\(status)","exp_date":"\(exp)","is_trial":"0","active_cons":"0",
             "created_at":"1600000000","max_connections":"2","allowed_output_formats":["m3u8","ts"]},
             "server_info":{"url":"127.0.0.1","port":"80","server_protocol":"http","timezone":"UTC","timestamp_now":1700000000}}
            """
        case "get_live_categories":
            return #"[{"category_id":"1","category_name":"Mock News","parent_id":0},{"category_id":"2","category_name":"Mock Sports","parent_id":0}]"#
        case "get_live_streams":
            return #"""
            [{"num":1,"name":"Xtream News One","stream_id":101,"stream_icon":"","epg_channel_id":"n1","category_id":"1"},
             {"num":"2","name":"Xtream News Two","stream_id":"102","category_id":"1"},
             {"num":3,"name":"Xtream Sports","stream_id":103,"category_id":"2"}]
            """#
        case "get_vod_categories":
            return #"[{"category_id":"10","category_name":"Mock Movies"}]"#
        case "get_vod_streams":
            return #"[{"name":"Mock Movie","stream_id":201,"category_id":"10","container_extension":"mp4"},{"name":"Mock Movie 2","stream_id":202,"category_id":"10","container_extension":"mkv"}]"#
        case "get_series_categories":
            return #"[{"category_id":"20","category_name":"Mock Shows"}]"#
        case "get_series":
            return #"[{"name":"Mock Show","series_id":301,"category_id":"20","plot":"A synthetic show.","genre":"Drama","releaseDate":"2021-01-01"}]"#
        case "get_vod_info":
            return #"""
            {"info":{"name":"Mock Movie","o_name":"Mock Movie Original","plot":"A synthetic movie for UI tests.","genre":"Comedy",
             "director":"Mock Director","cast":"Mock Actor","releasedate":"2020-02-02","duration_secs":5400,"duration":"01:30:00","country":"Nowhere"},
             "movie_data":{"stream_id":201,"container_extension":"mp4"}}
            """#
        case "get_series_info":
            return #"""
            {"info":{"name":"Mock Show","plot":"A synthetic show."},
             "seasons":[{"season_number":1,"name":"Season 1"},{"season_number":2,"name":"Season 2"}],
             "episodes":{"1":[{"id":"401","episode_num":1,"title":"Mock Pilot","container_extension":"mp4","info":{"duration_secs":1800,"plot":"First."}},
                              {"id":"402","episode_num":2,"title":"Mock Second","container_extension":"mp4"}],
                         "2":[{"id":"403","episode_num":1,"title":"Mock Season Two","container_extension":"mp4"}]}}
            """#
        default:
            return "[]"
        }
    }
}

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
