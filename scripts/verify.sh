#!/usr/bin/env bash
# Verification in three modes:
#   --quick [Suite …]  Debug build + targeted non-interactive unit tests
#                      (default suites: AppConfigurationTests DesignSystemTests).
#   --full             (default) Debug + Release builds, every unit/integration/
#                      performance test, the real-HTTP integration check, a
#                      hidden launch probe and the headless VLC playback check
#                      (dummy audio/video: no window, no sound).
#                      Nothing takes over the screen: the app only hosts the
#                      unit tests in the background (LaunchOptions.hostingUnitTests).
#   --ui               Interactive: UI tests and the four playback self-tests.
#                      They open windows, play media and drive the pointer, so
#                      they run only with the owner's permission (asks first;
#                      --ui --yes when permission was already given).
set -euo pipefail
cd "$(dirname "$0")/.."

MODE=full
case "${1:-}" in
  --quick) MODE=quick; shift ;;
  --full) MODE=full; shift ;;
  --ui) MODE=ui; shift ;;
  "") ;;
  *) echo "usage: $0 [--quick [Suite …] | --full | --ui [--yes]]" >&2; exit 2 ;;
esac

DD=build/DerivedData
APP="$DD/Build/Products/Debug/iptfy Player.app/Contents/MacOS/iptfy Player"
XB=(-project Streamly.xcodeproj -scheme Streamly -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DD")

./scripts/fetch-vlckit.sh

if [[ $MODE == quick ]]; then
  SUITES=("$@"); [[ ${#SUITES[@]} -eq 0 ]] && SUITES=(AppConfigurationTests DesignSystemTests)
  ONLY=(); for s in "${SUITES[@]}"; do ONLY+=("-only-testing:StreamlyTests/$s"); done
  echo "==> Debug build + ${SUITES[*]}"
  xcodebuild test "${XB[@]}" "${ONLY[@]}" -quiet
  echo "==> Quick checks passed"
  exit 0
fi

if [[ $MODE == full ]]; then
  echo "==> Debug build + all non-interactive tests (unit, integration, networking, security, performance)"
  LOG="$(mktemp)"
  xcodebuild test "${XB[@]}" -only-testing:StreamlyTests >"$LOG" 2>&1 || { grep -E "✘|error:|Test run with" "$LOG" | tail -40; exit 1; }
  grep -E "Test run with" "$LOG" | tail -1
  grep -E "^.*PERF " "$LOG" | sed 's/^.*PERF/PERF/' || true
  echo "==> Release build"
  xcodebuild build "${XB[@]}" -configuration Release -quiet
  echo "==> Real-HTTP integration check (884, gzip, redirects, large chunked playlist, connection test)"
  ./scripts/http-integration-check.sh | tail -1
  echo "==> Launch probe (Debug, hidden)"
  "$APP" --launch-probe | grep STREAMLY_LAUNCH_OK
  echo "==> Headless playback check (real VLCKit: play → seek → pause holds → resume)"
  ./scripts/playback-check.sh 3 | tail -1
echo "==> Headless failure check (refused/broken streams never show as playing)"
EPF="$(mktemp)"; python3 -u scripts/playback-check/failure_server.py >"$EPF" & EFS=$!
for _ in $(seq 50); do [[ -s "$EPF" ]] && break; sleep 0.1; done
PLAYBACK_CHECK_MODE=errors PLAYBACK_CHECK_BASE="http://127.0.0.1:$(head -1 "$EPF")" ./scripts/playback-check.sh | grep PLAYBACK_ERRORS || { kill "$EFS"; exit 1; }
kill "$EFS" 2>/dev/null || true
  echo "==> Headless stress check (formats, tracks, outage/stall reconnects, cut movie)"
  ./scripts/stress-check.sh formats,network | grep -E "^STRESS (FAIL|PASS)" | tail -1
  echo "==> Release signing/launch: ./scripts/release-check.sh (needs an Apple Development team)"
  echo "==> All non-interactive checks passed (UI tests and playback self-tests: ./scripts/verify.sh --ui)"
  exit 0
fi

# --ui
if [[ "${1:-}" != "--yes" ]]; then
  echo "UI tests and playback self-tests open the app, play media and move the pointer."
  read -r -p "Run them now? [y/N] " answer
  [[ $answer == [yY]* ]] || { echo "Skipped."; exit 0; }
fi
# Every step runs even if an earlier one fails; failures are listed at the end.
FAILED=()
echo "==> UI tests (macOS asks once to authenticate for Automation Mode)"
xcodebuild test "${XB[@]}" -only-testing:StreamlyUITests -quiet || FAILED+=("UI tests")

echo "==> Playback self-test"
OUT="$(mktemp)"
"$APP" --playback-self-test --exit-after-self-test >"$OUT" 2>&1 || true
grep STREAMLY_SELFTEST "$OUT" || true
grep -q "STREAMLY_SELFTEST PASS" "$OUT" || FAILED+=("STREAMLY_SELFTEST")

echo "==> Playlist self-test (import → browse → search → play → switch channel → favorite)"
OUT2="$(mktemp)"
"$APP" --playlist-self-test --exit-after-self-test >"$OUT2" 2>&1 || true
grep STREAMLY_PLAYLIST_SELFTEST "$OUT2" || true
grep -q "STREAMLY_PLAYLIST_SELFTEST PASS" "$OUT2" || FAILED+=("STREAMLY_PLAYLIST_SELFTEST")
echo "==> Xtream self-test (sign-in → sync → category → play via /live/ URL → switch → refresh keeps favorite)"
OUT3="$(mktemp)"; PORTFILE="$(mktemp)"
python3 -u scripts/http-integration/server.py >"$PORTFILE" & XSP=$!
for _ in $(seq 50); do [[ -s "$PORTFILE" ]] && break; sleep 0.1; done
"$APP" --xtream-self-test="$(head -1 "$PORTFILE")" --exit-after-self-test >"$OUT3" 2>&1 || true
kill "$XSP" 2>/dev/null || true
grep STREAMLY_XTREAM_SELFTEST "$OUT3" || true
grep -q "STREAMLY_XTREAM_SELFTEST PASS" "$OUT3" || FAILED+=("STREAMLY_XTREAM_SELFTEST")
echo "==> VOD self-test (browse/sort/search movies → details → play → seek → pause → Continue Watching → resume → series → auto next episode)"
OUT4="$(mktemp)"; PORTFILE2="$(mktemp)"
python3 -u scripts/http-integration/server.py >"$PORTFILE2" & VSP=$!
for _ in $(seq 50); do [[ -s "$PORTFILE2" ]] && break; sleep 0.1; done
"$APP" --vod-self-test="$(head -1 "$PORTFILE2")" --exit-after-self-test >"$OUT4" 2>&1 || true
kill "$VSP" 2>/dev/null || true
grep STREAMLY_VOD_SELFTEST "$OUT4" | grep -v START || true
grep -q "STREAMLY_VOD_SELFTEST PASS" "$OUT4" || FAILED+=("STREAMLY_VOD_SELFTEST")
if (( ${#FAILED[@]} )); then
  echo "==> FAILED: ${FAILED[*]}"
  exit 1
fi
echo "==> Interactive checks passed"
