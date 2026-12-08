#!/usr/bin/env bash
# Full verification: fetch VLCKit (if needed), build, run all tests, then
# launch the app and run the end-to-end playback self-test.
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
echo "==> All checks passed"
