"""Local mock IPTV panel for scripts/http-integration-check.sh.

Serves synthetic data only (example.invalid hosts, fake credentials):
real HTTP status lines (including the non-standard 884), gzip encoding,
redirects, chunked transfer and an Xtream-style player_api.php.
"""
import gzip
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import threading
from urllib.parse import urlparse, parse_qs, unquote

# Xtream mock: synthetic accounts only.
XTREAM_PASS = "synthetic+pass/1"
TEST_STREAMS = {  # public test streams (same as TestStream.catalog)
    "101": "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8",
    "102": "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
}
FLAKY = {"count": 0}
FLAKY_LOCK = threading.Lock()


def xtream(user, action, q):
    """Returns (status, payload or None, extra headers)."""
    if user == "unauthorized":
        return 401, None, {}
    if user == "ratelimited":
        return 429, None, {"Retry-After": "1"}
    if user == "flaky":
        with FLAKY_LOCK:
            FLAKY["count"] += 1
            if FLAKY["count"] % 2 == 1:
                return 503, None, {}
        user = "synthetic-user"
    if user not in ("synthetic-user", "expired-user", "big-user"):
        return 200, {"user_info": {"auth": 0}}, {}
    if action is None:
        expired = user == "expired-user"
        return 200, {
            "user_info": {"username": user, "auth": 1, "status": "Expired" if expired else "Active",
                          "exp_date": "1600000000" if expired else "4102444800", "is_trial": "0",
                          "active_cons": "0", "created_at": "1600000000", "max_connections": "1",
                          "allowed_output_formats": ["m3u8", "ts"]},
            "server_info": {"url": "127.0.0.1", "port": "0", "server_protocol": "http", "timezone": "UTC",
                            "timestamp_now": 1700000000}}, {}
    if action == "get_live_categories":
        return 200, [{"category_id": "1", "category_name": "Self-Test Demo", "parent_id": 0}], {}
    if action == "get_live_streams":
        if user == "big-user":
            return 200, [{"num": i + 1, "name": f"Live {i}", "stream_id": i + 1, "category_id": str(i % 20)}
                         for i in range(10_000)], {}
        return 200, [{"num": 1, "name": "Demo BipBop", "stream_id": "101", "category_id": "1"},
                     {"num": "2", "name": "Demo Big Buck Bunny", "stream_id": 102, "category_id": 1}], {}
    if action == "get_vod_categories":
        return 200, [{"category_id": "10", "category_name": "Demo Movies"}], {}
    if action == "get_vod_streams":
        return 200, [{"name": "Demo Movie", "stream_id": 201, "category_id": "10", "container_extension": "m3u8",
                      "rating": "7.5", "added": "1700000000", "stream_icon": ""},
                     {"name": "Demo Movie 2", "stream_id": "202", "category_id": "10", "container_extension": "mkv"}], {}
    if action == "get_vod_info":
        return 200, {"info": {"name": "Demo Movie", "o_name": "Demo Movie (Original)", "duration_secs": 596,
                              "releasedate": "2008-05-20", "genre": "Animation", "director": "Demo Director",
                              "cast": "Demo Cast", "plot": "A synthetic movie for the self-test."},
                     "movie_data": {"stream_id": int(q.get("vod_id", ["0"])[0]), "container_extension": "m3u8"}}, {}
    if action == "get_series_categories":
        return 200, [{"category_id": "20", "category_name": "Demo Shows"}], {}
    if action == "get_series":
        return 200, [{"name": "Demo Show", "series_id": 301, "category_id": "20"}], {}
    if action == "get_series_info":
        # Two seasons and specials; season 1 lists its episodes out of order.
        return 200, {"info": {"name": "Demo Show", "plot": "A synthetic series."},
                     "seasons": [{"season_number": 1, "name": "Season 1"}, {"season_number": 2, "name": "Season 2"},
                                 {"season_number": 0, "name": "Specials"}],
                     "episodes": {"1": [{"id": "9002", "episode_num": 2, "title": "Second", "container_extension": "m3u8"},
                                        {"id": "9001", "episode_num": 1, "title": "Pilot", "container_extension": "m3u8",
                                         "info": {"duration_secs": 596}}],
                                  "2": [{"id": "9003", "episode_num": 1, "title": "Season Two Opener", "container_extension": "m3u8"}],
                                  "0": [{"id": "9100", "episode_num": 1, "title": "Behind the Scenes", "container_extension": "m3u8"}]}}, {}
    return 200, [], {}

PLAYLIST = """#EXTM3U url-tvg="http://epg.example.invalid/xmltv.php"
#EXTINF:-1 tvg-id="a" tvg-logo="http://logos.example.invalid/a.png" group-title="AR | NEWS",الجزيرة مباشر
http://line.example.invalid:8080/u/p/1001
#EXTINF:-1 tvg-id="b" group-title="FR | GÉNÉRALISTES",France 2 Télé
http://line.example.invalid:8080/u/p/1002.ts
"""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):  # keep output quiet (and free of URLs)
        pass

    def send(self, status, body=b"", headers=None, reason=None):
        self.send_response(status, reason)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urlparse(self.path)
        q = parse_qs(url.query)
        user = q.get("username", [""])[0]
        if url.path == "/refused/get.php":
            body = f"<html><body><h1>Error</h1>Playlist download disabled for {user}</body></html>".encode()
            self.send(884, body, {"Content-Type": "text/html"}, reason="Unknown")
        elif url.path == "/refused/player_api.php":
            account = {"user_info": {"username": user, "auth": 1, "status": "Active", "exp_date": "4102444800",
                                     "active_cons": "0", "max_connections": "1", "allowed_output_formats": ["m3u8", "ts"]},
                       "server_info": {"url": "127.0.0.1", "port": "0"}}
            self.send(200, json.dumps(account).encode(), {"Content-Type": "application/json"})
        elif url.path == "/xtream/player_api.php":
            status, payload, headers = xtream(user, q.get("action", [None])[0], q)
            body = json.dumps(payload).encode() if payload is not None else b"error"
            headers = dict(headers, **{"Content-Type": "application/json" if payload is not None else "text/plain"})
            if "gzip" in (self.headers.get("Accept-Encoding") or ""):
                body = gzip.compress(body)
                headers["Content-Encoding"] = "gzip"
            self.send(status, body, headers)
        elif url.path.startswith("/xtream/live/"):
            # /xtream/live/<user>/<pass>/<id>.<ext>: only the right credentials get the stream.
            parts = url.path.split("/")
            if len(parts) == 6 and unquote(parts[3]) == "synthetic-user" and unquote(parts[4]) == XTREAM_PASS:
                target = TEST_STREAMS.get(parts[5].split(".")[0])
                if target:
                    self.send(302, b"", {"Location": target})
                    return
            self.send(403, b"forbidden", {"Content-Type": "text/plain"})
        elif url.path.startswith("/xtream/movie/") or url.path.startswith("/xtream/series/"):
            # Movies and episodes: the public Big Buck Bunny VOD stream (seekable, ~10 min).
            parts = url.path.split("/")
            if len(parts) == 6 and unquote(parts[3]) == "synthetic-user" and unquote(parts[4]) == XTREAM_PASS:
                if parts[5].split(".")[0] == "203":
                    # Like a refusing provider: an HTML page instead of video.
                    self.send(200, b"<html><body>Account expired</body></html>", {"Content-Type": "text/html"})
                    return
                self.send(302, b"", {"Location": TEST_STREAMS["102"]})
                return
            self.send(403, b"forbidden", {"Content-Type": "text/plain"})
        elif url.path == "/gzip/get.php":
            # Content-Type deliberately wrong: validation is by content.
            self.send(200, gzip.compress(PLAYLIST.encode()), {"Content-Type": "text/html", "Content-Encoding": "gzip"})
        elif url.path == "/redirect/get.php":
            self.send(302, b"", {"Location": f"/gzip/get.php?{url.query}"})
        elif url.path == "/chunked/get.php":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            entry = "#EXTINF:-1 group-title=\"G{g}\",Channel {i}\nhttp://line.example.invalid/u/p/{i}\n"
            chunk = []
            self.wfile.write(b"8\r\n#EXTM3U\n\r\n")
            for i in range(200_000):
                chunk.append(entry.format(g=i % 40, i=i))
                if len(chunk) == 5000:
                    data = "".join(chunk).encode()
                    self.wfile.write(f"{len(data):x}\r\n".encode() + data + b"\r\n")
                    chunk = []
            self.wfile.write(b"0\r\n\r\n")
        else:
            self.send(404, b"not found", {"Content-Type": "text/plain"})


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    print(server.server_address[1], flush=True)
    server.serve_forever()
