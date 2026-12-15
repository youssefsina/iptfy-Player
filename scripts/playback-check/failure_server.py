"""Local server answering like a refusing or broken IPTV provider (synthetic,
127.0.0.1 only) for PLAYBACK_CHECK_MODE=errors. Prints its port first."""
import http.server, os, socketserver, sys, threading, time

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, status, body=b"", ctype="text/plain", length=True):
        self.send_response(status); self.send_header("Content-Type", ctype)
        if length: self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        p = self.path.split("?")[0]
        if p.startswith("/401"): self.reply(401, b"Unauthorized")
        elif p.startswith("/403"): self.reply(403, b"Forbidden")
        elif p.startswith("/404"): self.reply(404, b"Not found")
        elif p.startswith("/html"): self.reply(200, b"<html><body>Account expired</body></html>" * 20, "text/html")
        elif p.startswith("/empty"): self.reply(200, b"", "video/mp2t")
        elif p.startswith("/noise"): self.reply(200, os.urandom(2_000_000), "video/mp2t")
        elif p.startswith("/hang"): time.sleep(60)
        else: self.reply(404)

class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
srv = S(("127.0.0.1", 0), H)
print(srv.server_address[1], flush=True)
srv.serve_forever()
