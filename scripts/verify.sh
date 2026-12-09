#!/usr/bin/env bash
# Full verification: fetch VLCKit (if needed), build, run all tests, then
# launch the app and run the end-to-end playback and playlist self-tests.
set -euo pipefail
cd "$(dirname "$0")/.."

DD=build/DerivedData
APP="$DD/Build/Products/Debug/Streamly.app/Contents/MacOS/Streamly"

./scripts/fetch-vlckit.sh

echo "==> Build + test"
xcodebuild test -project Streamly.xcodeproj -scheme Streamly \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DD" -quiet

echo "==> Playback self-test"
OUT="$(mktemp)"
"$APP" --playback-self-test --exit-after-self-test >"$OUT" 2>&1 || true
grep STREAMLY_SELFTEST "$OUT"
grep -q "STREAMLY_SELFTEST PASS" "$OUT"

echo "==> Playlist self-test (import → browse → search → play → switch channel → favorite)"
OUT2="$(mktemp)"
"$APP" --playlist-self-test --exit-after-self-test >"$OUT2" 2>&1 || true
grep STREAMLY_PLAYLIST_SELFTEST "$OUT2"
grep -q "STREAMLY_PLAYLIST_SELFTEST PASS" "$OUT2"
echo "==> Xtream self-test (sign-in → sync → category → play via /live/ URL → switch → refresh keeps favorite)"
OUT3="$(mktemp)"; PORTFILE="$(mktemp)"
python3 -u scripts/http-integration/server.py >"$PORTFILE" & XSP=$!
for _ in $(seq 50); do [[ -s "$PORTFILE" ]] && break; sleep 0.1; done
"$APP" --xtream-self-test="$(head -1 "$PORTFILE")" --exit-after-self-test >"$OUT3" 2>&1 || true
kill "$XSP" 2>/dev/null || true
grep STREAMLY_XTREAM_SELFTEST "$OUT3"
grep -q "STREAMLY_XTREAM_SELFTEST PASS" "$OUT3"
echo "==> VOD self-test (browse/sort/search movies → details → play → seek → pause → Continue Watching → resume → series → auto next episode)"
OUT4="$(mktemp)"; PORTFILE2="$(mktemp)"
python3 -u scripts/http-integration/server.py >"$PORTFILE2" & VSP=$!
for _ in $(seq 50); do [[ -s "$PORTFILE2" ]] && break; sleep 0.1; done
"$APP" --vod-self-test="$(head -1 "$PORTFILE2")" --exit-after-self-test >"$OUT4" 2>&1 || true
kill "$VSP" 2>/dev/null || true
grep STREAMLY_VOD_SELFTEST "$OUT4" | grep -v START
grep -q "STREAMLY_VOD_SELFTEST PASS" "$OUT4"
echo "==> Real-HTTP integration check (884, gzip, redirects, large chunked playlist, connection test)"
./scripts/http-integration-check.sh | tail -1

echo "==> All checks passed"
