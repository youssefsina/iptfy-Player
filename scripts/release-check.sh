#!/usr/bin/env bash
# Builds Release, checks its code signatures and verifies it launches, without
# showing anything (--launch-probe exits before any window appears).
#
# Hardened Runtime's library validation only loads non-Apple code signed by
# the same team as the app. Ad-hoc signatures have no team, so an ad-hoc
# Release build can't load the embedded VLCKit. Sign with your (free) Apple
# Development identity instead; the team ID stays out of Git:
#   echo "TEAM_ID=ABCDE12345" > Config/Signing.local     (or export STREAMLY_TEAM_ID)
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM="${STREAMLY_TEAM_ID:-}"
if [[ -z "$TEAM" && -f Config/Signing.local ]]; then
  TEAM="$(sed -n 's/^TEAM_ID=//p' Config/Signing.local | head -1)"
fi
DD=build/DerivedData
APP="$DD/Build/Products/Release/iptfy Player.app"
ARGS=(-project Streamly.xcodeproj -scheme Streamly -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DD")
if [[ -n "$TEAM" ]]; then
  echo "==> Release build signed with Apple Development (team from local config)"
  xcodebuild build "${ARGS[@]}" -quiet -allowProvisioningUpdates \
    CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM="$TEAM"
else
  echo "==> Release build, ad-hoc signed (no team configured)"
  xcodebuild build "${ARGS[@]}" -quiet
fi

echo "==> Signatures"
codesign --verify --deep --strict "$APP" && echo "codesign verify: OK"
team_of() { codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
flags_of() { codesign -dv "$1" 2>&1 | sed -n 's/.*flags=0x[0-9a-f]*(\(.*\)).*/\1/p'; }
APP_TEAM="$(team_of "$APP")"; VLC_TEAM="$(team_of "$APP/Contents/Frameworks/VLCKit.framework")"
echo "app: team=${APP_TEAM} flags=$(flags_of "$APP")"
echo "VLCKit: team=${VLC_TEAM} flags=$(flags_of "$APP/Contents/Frameworks/VLCKit.framework")"

echo "==> Launch probe (hidden)"
if OUT="$("$APP/Contents/MacOS/iptfy Player" --launch-probe 2>&1)" && grep -q STREAMLY_LAUNCH_OK <<<"$OUT"; then
  grep STREAMLY_LAUNCH_OK <<<"$OUT"
  echo "RELEASE_CHECK PASS"
else
  grep -m1 -E "Library not loaded|Reason|Team" <<<"$OUT" | sed 's|/Users/[^ ]*|<path>|g' || true
  if [[ "$APP_TEAM" == "not set" ]]; then
    echo "Ad-hoc signatures have no team ID; Hardened Runtime rejects the embedded VLCKit."
    echo "Configure an Apple Development team (see the top of this script)."
  fi
  echo "RELEASE_CHECK FAIL"
  exit 1
fi
