#!/usr/bin/env bash
# Non-interactive check of the real VLC engine (dummy audio/video outputs: no
# window, no sound): play → seek → pause (must hold) → resume on the public
# VOD test stream. Usage: scripts/playback-check.sh [rounds]
# PLAYBACK_CHECK_LEAKS=1 runs it under leaks(1) and reports leaked memory at exit.
set -euo pipefail
cd "$(dirname "$0")/.."
FW="Packages/VLCKitBinary/VLCKit.xcframework/macos-arm64_x86_64"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
# VLCKit's install name is @loader_path/../Frameworks/…: mirror that layout.
mkdir -p "$WORK/bin" "$WORK/Frameworks"; ln -s "$PWD/$FW/VLCKit.framework" "$WORK/Frameworks/VLCKit.framework"
if ! xcrun swiftc -O -swift-version 6 -F "$FW" -framework VLCKit \
  -o "$WORK/bin/check" Streamly/Services/Playback/PlaybackEngine.swift Streamly/Services/Playback/VLCPlaybackEngine.swift \
  scripts/playback-check/main.swift >"$WORK/compile.log" 2>&1; then
  grep -E "error" "$WORK/compile.log" | head -20; echo "PLAYBACK_CHECK FAIL (compile)"; exit 1
fi
${PLAYBACK_CHECK_LEAKS:+leaks --atExit --} "$WORK/bin/check" "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8" "${1:-3}" 2>"$WORK/err" || { tail -5 "$WORK/err"; exit 1; }
