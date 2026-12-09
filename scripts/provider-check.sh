#!/usr/bin/env bash
# Manual check of YOUR provider link, run by you (never by automated tests).
# Asks for the M3U link with hidden input, keeps it in memory only, and
# prints status codes and account status — never the URL or credentials.
#   ./scripts/provider-check.sh
set -euo pipefail
read -rsp "Paste your M3U link (hidden): " LINK; echo
printf '%s' "$LINK" | python3 -I -c '
import json, sys, urllib.request, urllib.parse
src = sys.stdin.read().strip()
u = urllib.parse.urlparse(src)
q = urllib.parse.parse_qs(u.query)
if u.scheme not in ("http", "https") or not u.hostname:
    sys.exit("Not an http(s) link.")
print("Scheme:", u.scheme, "(not encrypted)" if u.scheme == "http" else "")
UA = {"User-Agent": "Streamly/1.0 (Macintosh; macOS)", "Accept": "*/*"}
def fetch(url, limit):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30) as r:
            return r.status, r.headers.get("Content-Type"), r.read(limit)
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get("Content-Type"), b""
    except Exception as e:
        return None, type(e).__name__, b""
st, ct, body = fetch(src, 1 << 16)
print("M3U download:   HTTP", st, "|", ct, "|", "starts with #EXTM3U" if body.lstrip(b"\xef\xbb\xbf").startswith(b"#EXTM3U") else "not an M3U")
if "username" in q and "password" in q:
    base = src.split("/get.php")[0]
    api = base + "/player_api.php?" + urllib.parse.urlencode({"username": q["username"][0], "password": q["password"][0]})
    st, ct, body = fetch(api, 1 << 20)
    print("Xtream API:     HTTP", st)
    try:
        ui = json.loads(body).get("user_info") or {}
        print("  auth:", ui.get("auth"), "| status:", ui.get("status"), "| max connections:", ui.get("max_connections"),
              "| formats:", ui.get("allowed_output_formats"))
        for action in ("get_live_streams", "get_vod_streams", "get_series"):
            st, _, b = fetch(api + "&action=" + action, 64 << 20)
            try: n = len(json.loads(b))
            except Exception: n = "unreadable"
            print("  %-17s HTTP %s, %s items" % (action, st, n))
    except Exception:
        print("  answer is not Xtream JSON")
'
unset LINK
