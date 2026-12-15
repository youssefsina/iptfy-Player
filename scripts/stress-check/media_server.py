"""Local media server for the stress check (127.0.0.1 only, synthetic media).
Prints its port first. Routes:
  /vod/<file>        file with Range support (seeking)
  /flaky/<file>      like /vod, but the first request is cut after ~30% of the file
  /live.ts           the TS file looped forever, paced at its own bitrate (a live channel)
  /cut?s=N           network outage: drops every open stream and refuses
                     connections for N seconds
  /stall?s=N         open live streams stop sending (connection kept) for N seconds
"""
import http.server, os, socketserver, sys, threading, time

ROOT = sys.argv[1]
state = {"down_until": 0.0, "stall_until": 0.0, "flaky_cut": set(), "epoch": 0}
lock = threading.Lock()

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def outage(self):
        if time.time() < state["down_until"]:
            # Like a dead route: close without answering.
            self.close_connection = True
            try: self.connection.shutdown(2)
            except OSError: pass
            return True
        return False

    def do_GET(self):
        path, _, query = self.path.partition("?")
        params = dict(p.split("=", 1) for p in query.split("&") if "=" in p)
        if path == "/cut":
            with lock:
                state["down_until"] = time.time() + float(params.get("s", "5")); state["epoch"] += 1
            return self.small(200, b"ok")
        if path == "/stall":
            state["stall_until"] = time.time() + float(params.get("s", "20"))
            return self.small(200, b"ok")
        if self.outage(): return
        if path == "/live.ts": return self.live()
        if path.startswith("/vod/") or path.startswith("/flaky/"):
            return self.file(path.split("/", 2)[2], flaky=path.startswith("/flaky/"))
        self.small(404, b"not found")

    def small(self, status, body):
        self.send_response(status); self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Type", "text/plain"); self.end_headers(); self.wfile.write(body)

    def file(self, name, flaky):
        full = os.path.join(ROOT, os.path.basename(name))
        if not os.path.isfile(full): return self.small(404, b"not found")
        size = os.path.getsize(full)
        start, end = 0, size - 1
        rng = self.headers.get("Range")
        if rng and rng.startswith("bytes="):
            a, _, b = rng[6:].partition("-")
            start = int(a) if a else 0
            end = int(b) if b else size - 1
        ctype = {"mp4": "video/mp4", "mkv": "video/x-matroska", "ts": "video/mp2t"}.get(name.rsplit(".", 1)[-1], "application/octet-stream")
        self.send_response(206 if rng else 200)
        self.send_header("Content-Type", ctype); self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if rng: self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        # The flaky route drops the first long read once, ~30% into the file.
        cut_at = None
        with lock:
            if flaky and name not in state["flaky_cut"]:
                state["flaky_cut"].add(name); cut_at = int(size * 0.3)
        epoch = state["epoch"]
        with open(full, "rb") as f:
            f.seek(start); pos = start
            while pos <= end:
                if state["epoch"] != epoch or (cut_at is not None and pos >= cut_at):
                    self.close_connection = True; self.connection.shutdown(2); return
                chunk = f.read(min(64 * 1024, end - pos + 1))
                if not chunk: break
                try: self.wfile.write(chunk)
                except OSError: return
                pos += len(chunk)
                if cut_at is not None: time.sleep(0.02)  # slow enough to be cut mid-playback

    def live(self):
        full = os.path.join(ROOT, "movie.ts")
        data = open(full, "rb").read()
        rate = len(data) / float(os.environ.get("LIVE_SECONDS", "120"))  # bytes per second
        self.send_response(200); self.send_header("Content-Type", "video/mp2t")
        self.send_header("Connection", "close"); self.end_headers()
        self.close_connection = True
        epoch, sent, t0 = state["epoch"], 0, time.time()
        # A 2 s head start fills the player's buffer, then real-time pace.
        head = int(rate * 2)
        while True:
            if state["epoch"] != epoch:
                try: self.connection.shutdown(2)
                except OSError: pass
                return
            if time.time() < state["stall_until"]:
                time.sleep(0.1); t0 += 0.1; continue
            due = head + int((time.time() - t0) * rate)
            if sent >= due: time.sleep(0.02); continue
            off = sent % len(data)
            chunk = data[off:off + min(188 * 200, due - sent, len(data) - off)]
            try: self.wfile.write(chunk)
            except OSError: return
            sent += len(chunk)

class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
srv = S(("127.0.0.1", 0), H)
print(srv.server_address[1], flush=True)
srv.serve_forever()
