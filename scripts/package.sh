#!/usr/bin/env bash
# Builds, signs, verifies and packages iptfy Player for personal installation.
#
#   scripts/package.sh                → dist/iptfy Player.app, dist/iptfy Player-<version>.dmg/.zip
#   scripts/package.sh --design-dmg   → also lays out the DMG window with Finder (opens a Finder
#                                        window for a few seconds; only needed when the layout
#                                        changes) and saves it to scripts/dmg/DS_Store
#
# Signing: the Apple Development identity of the team in Config/Signing.local (git-ignored),
# Hardened Runtime and App Sandbox on, no get-task-allow. Not notarized (needs a paid
# Developer ID); see docs/packaging.md for what that means.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="iptfy Player"
BUNDLE_ID="dev.streamly.Streamly"
DESIGN_DMG=0; [[ "${1:-}" == "--design-dmg" ]] && DESIGN_DMG=1

TEAM="${STREAMLY_TEAM_ID:-}"
[[ -z "$TEAM" && -f Config/Signing.local ]] && TEAM="$(sed -n 's/^TEAM_ID=//p' Config/Signing.local | head -1)"
[[ -n "$TEAM" ]] || { echo "No team: echo \"TEAM_ID=<team id>\" > Config/Signing.local"; exit 1; }
[[ -d Packages/VLCKitBinary/VLCKit.xcframework ]] || { echo "VLCKit missing: run scripts/fetch-vlckit.sh"; exit 1; }

DD=build/PackageDerivedData
WORK="$(mktemp -d)"; trap 'hdiutil detach -quiet "$WORK/mnt" 2>/dev/null || true; rm -rf "$WORK"' EXIT
fail() { echo "PACKAGE FAIL: $*"; exit 1; }

echo "==> Clean Release build (Apple Development, team from local config)"
rm -rf "$DD"
xcodebuild build -project Streamly.xcodeproj -scheme Streamly -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DD" -quiet -allowProvisioningUpdates \
  CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM="$TEAM" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
BUILT="$DD/Build/Products/Release/$NAME.app"
PLIST="$BUILT/Contents/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$PLIST")"

mkdir -p dist
APP="dist/$NAME.app"; DMG="dist/$NAME-$VERSION.dmg"; ZIP="dist/$NAME-$VERSION.zip"
rm -rf "$APP" "$DMG" "$ZIP"
ditto "$BUILT" "$APP"

echo "==> Verify app $VERSION ($BUILD)"
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")" == "$BUNDLE_ID" ]] || fail "bundle id"
codesign --verify --deep --strict "$APP" || fail "codesign verify"
echo "codesign --deep --strict: OK"
# Every Mach-O in the bundle: signed by the team, Hardened Runtime on the executables.
COUNT=0
while IFS= read -r -d '' f; do
  [[ "$(file -b "$f")" == *Mach-O* ]] || continue
  team="$(codesign -dv "$f" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
  [[ "$team" == "$TEAM" ]] || fail "not signed by the team: ${f#"$APP/"}"
  COUNT=$((COUNT + 1))
done < <(find "$APP" -type f -print0)
echo "Mach-O files signed by the team: $COUNT"
for f in "$APP" "$APP/Contents/Frameworks/VLCKit.framework"; do
  [[ "$(codesign -dv "$f" 2>&1)" == *"(runtime)"* ]] || fail "Hardened Runtime missing: ${f#dist/}"
done
echo "Hardened Runtime: app + VLCKit"
ENT="$(codesign -d --entitlements :- "$APP" 2>/dev/null)"
grep -q "com.apple.security.app-sandbox" <<<"$ENT" || fail "App Sandbox missing"
grep -q "get-task-allow" <<<"$ENT" && fail "get-task-allow present (debuggable build)"
KEYS="$(plutil -convert json -o - - <<<"$ENT" | python3 -c 'import json,sys; print(" ".join(sorted(json.load(sys.stdin))))')"
echo "Entitlements: $KEYS"
[[ "$KEYS" == "com.apple.security.app-sandbox com.apple.security.files.bookmarks.app-scope com.apple.security.files.user-selected.read-only com.apple.security.network.client" ]] || fail "unexpected entitlements"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/$NAME")"
[[ "$ARCHS" == *arm64* ]] || fail "no arm64 slice"
echo "Architectures: $ARCHS (VLCKit: $(lipo -archs "$APP/Contents/Frameworks/VLCKit.framework/VLCKit"))"
[[ -z "$(find "$APP" -name '*.xctest' -o -name '*.dSYM' -o -name 'Signing.local')" ]] || fail "test or debug files in bundle"
STRS="$(strings -a "$APP/Contents/MacOS/$NAME")"
for needle in "/Users/" "showcase.invalid" "test-streams.mux.dev" "devstreaming-cdn.apple.com" "--playback-self-test"; do
  if grep -qF -- "$needle" <<<"$STRS"; then
    [[ "$needle" == "--playback-self-test" ]] && { echo "note: self-test switch names remain as inert strings"; continue; }
    fail "development string in app binary: $needle"
  fi
done
echo "No developer paths, sample streams or showcase data in the binary"

echo "==> Launch probe from a copy outside the project"
OUTSIDE="$WORK/elsewhere"; mkdir -p "$OUTSIDE"; ditto "$APP" "$OUTSIDE/$NAME.app"
PROBE="$(cd / && "$OUTSIDE/$NAME.app/Contents/MacOS/$NAME" --launch-probe 2>&1)" || true
grep -q STREAMLY_LAUNCH_OK <<<"$PROBE" || { grep -m2 -E "Library not loaded|Reason" <<<"$PROBE" || true; fail "launch probe"; }
grep STREAMLY_LAUNCH_OK <<<"$PROBE"

echo "==> ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "==> DMG"
STAGE="$WORK/stage"; mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
swiftc -O scripts/dmg/background.swift -o "$WORK/bg" 2>/dev/null && "$WORK/bg" "$WORK"
tiffutil -cathidpicheck "$WORK/background.png" "$WORK/background@2x.png" -out "$STAGE/.background/background.tiff" >/dev/null 2>&1
if (( DESIGN_DMG )); then
  # One-time layout with Finder (visible for a few seconds), saved as a template.
  hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
  hdiutil attach -quiet -readwrite -noautoopen "$WORK/rw.dmg"
  osascript scripts/dmg/layout.applescript "$NAME"
  sync; sleep 1
  cp "/Volumes/$NAME/.DS_Store" scripts/dmg/DS_Store
  hdiutil detach -quiet "/Volumes/$NAME"
  echo "Saved the window layout to scripts/dmg/DS_Store"
fi
[[ -f scripts/dmg/DS_Store ]] && cp scripts/dmg/DS_Store "$STAGE/.DS_Store" || echo "note: no DS_Store template; the DMG opens with Finder's default layout"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG"
IDENTITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Apple Development: .*\)$/\1/p' | head -1)"
codesign --sign "$IDENTITY" "$DMG"
hdiutil verify -quiet "$DMG" || fail "hdiutil verify"
mkdir -p "$WORK/mnt"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$WORK/mnt" "$DMG"
codesign --verify --deep --strict "$WORK/mnt/$NAME.app" || fail "app inside the DMG"
[[ -L "$WORK/mnt/Applications" ]] || fail "Applications link"
hdiutil detach -quiet "$WORK/mnt"
echo "DMG: signed, verified, app signature intact, Applications link present"

( cd dist && shasum -a 256 "$NAME-$VERSION.dmg" "$NAME-$VERSION.zip" > "SHA256SUMS-$VERSION.txt" )
echo "==> Packages"
du -sh "$APP" "$DMG" "$ZIP" | sed 's/^/  /'
echo "PACKAGE PASS version=$VERSION build=$BUILD"
