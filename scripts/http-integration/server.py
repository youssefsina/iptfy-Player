"""Local mock IPTV panel for scripts/http-integration-check.sh.

Serves synthetic data only (example.invalid hosts, fake credentials):
real HTTP status lines (including the non-standard 884), gzip encoding,
redirects, chunked transfer and an Xtream-style player_api.php.
"""
import gzip
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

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
