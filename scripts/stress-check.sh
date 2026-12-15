#!/usr/bin/env bash
# Headless stress check (no window, no sound): the real PlayerViewModel on the
# real VLC engine against synthetic local media (generated here, served on
# 127.0.0.1 by media_server.py) and a few public test streams. Phases: formats
# (mp4/mkv/ts/HLS: start, seek, pause, resume, audio track), switch (many
# switches + bursts, memory/threads/descriptors), network (outage, stall,
# long outage, cut movie), long (prolonged live playback).
# Usage: scripts/stress-check.sh [phases]   env: STRESS_SWITCHES, STRESS_LONG_SECONDS,
# STRESS_LEAKS=1 (run under leaks(1)).
set -euo pipefail
cd "$(dirname "$0")/.."
FW="Packages/VLCKitBinary/VLCKit.xcframework/macos-arm64_x86_64"
WORK="$(mktemp -d)"; SRV=""
trap '[[ -n "$SRV" ]] && kill "$SRV" 2>/dev/null; rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/Frameworks" "$WORK/media"; ln -s "$PWD/$FW/VLCKit.framework" "$WORK/Frameworks/VLCKit.framework"
compile() { xcrun swiftc -O "$@" >"$WORK/compile.log" 2>&1 || { grep error "$WORK/compile.log" | head -20; echo "STRESS FAIL (compile)"; exit 1; }; }
compile -swift-version 5 -o "$WORK/bin/make_media" scripts/stress-check/make_media.swift
compile -swift-version 5 -F "$FW" -framework VLCKit -o "$WORK/bin/remux" scripts/stress-check/remux.swift
compile -swift-version 6 -F "$FW" -framework VLCKit -o "$WORK/bin/stress" \
  Streamly/Services/Playback/PlaybackEngine.swift Streamly/Services/Playback/VLCPlaybackEngine.swift \
  Streamly/ViewModels/PlayerViewModel.swift Streamly/ViewModels/PlaybackRecovery.swift Streamly/Models/TestStream.swift \
  scripts/stress-check/main.swift
"$WORK/bin/make_media" "$WORK/media/movie.mp4" 120 >/dev/null
"$WORK/bin/remux" "$WORK/media/movie.mkv" "$WORK/media/movie.ts" ts >/dev/null 2>&1
python3 -u scripts/stress-check/media_server.py "$WORK/media" >"$WORK/port" & SRV=$!
for _ in $(seq 50); do [[ -s "$WORK/port" ]] && break; sleep 0.1; done
STRESS_BASE="http://127.0.0.1:$(head -1 "$WORK/port")" STRESS_PHASES="${1:-formats,switch,network,long}" \
  ${STRESS_LEAKS:+leaks --atExit --} "$WORK/bin/stress" 2>"$WORK/err" || { tail -5 "$WORK/err"; exit 1; }
