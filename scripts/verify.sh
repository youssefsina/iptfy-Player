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
echo "==> Real-HTTP integration check (884, gzip, redirects, large chunked playlist, connection test)"
./scripts/http-integration-check.sh | tail -1

echo "==> All checks passed"
