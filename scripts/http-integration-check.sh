#!/usr/bin/env bash
# Real-HTTP integration check for playlist downloading: compiles the app's
# networking sources with a small driver and runs them against a local mock
# panel (scripts/http-integration/server.py). Covers what URLProtocol stubs
# can't: real status lines (HTTP 884), gzip decoding, redirects and chunked
# transfer. Synthetic data only; prints HTTP_INTEGRATION PASS on success.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
cleanup() {
  { kill "${SERVER_PID:-0}" && wait "${SERVER_PID:-0}"; } 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

python3 -u scripts/http-integration/server.py >"$WORK/port" &
SERVER_PID=$!
for _ in $(seq 50); do [[ -s "$WORK/port" ]] && break; sleep 0.1; done
PORT="$(head -1 "$WORK/port")"

if ! xcrun swiftc -O -swift-version 6 -o "$WORK/check" \
  Streamly/Services/Playlists/PlaylistDownloader.swift \
  Streamly/Services/Playlists/ImportDiagnostics.swift \
  Streamly/Services/Playlists/ConnectionTester.swift \
  Streamly/Services/Playlists/M3UParser.swift \
  Streamly/Services/Playlists/SearchNormalizer.swift \
  Streamly/Services/Security/PlaylistSecrets.swift \
  Streamly/Services/Security/KeychainService.swift \
  Streamly/Services/Xtream/LenientDecoding.swift \
  Streamly/Services/Xtream/XtreamModels.swift \
  Streamly/Services/Xtream/XtreamAPIClient.swift \
  scripts/http-integration/main.swift >"$WORK/compile.log" 2>&1; then
  grep -E "error" "$WORK/compile.log" | head -20
  echo "HTTP_INTEGRATION FAIL (compile)"
  exit 1
fi
"$WORK/check" "$PORT"
