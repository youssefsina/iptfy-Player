#!/usr/bin/env bash
# Downloads the official, prebuilt VLCKit binary from VideoLAN, verifies its
# pinned SHA-256, and installs VLCKit.xcframework into the local SwiftPM
# wrapper package (Packages/VLCKitBinary). Safe to re-run.
set -euo pipefail

VLCKIT_VERSION="3.7.3"
ARCHIVE="VLCKit-3.7.3-319ed2c0-79128878.tar.xz"
URL="https://download.videolan.org/pub/cocoapods/prod/${ARCHIVE}"
SHA256="019afdae4e2e2d0f3ac325fac8f7ba0af25dca70b9d157df7d60db88e0be8e5d"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${ROOT}/Packages/VLCKitBinary/VLCKit.xcframework"
STAMP="${ROOT}/Packages/VLCKitBinary/.vlckit-version"

if [[ -d "$DEST" && -f "$STAMP" && "$(cat "$STAMP")" == "$VLCKIT_VERSION" && "${1:-}" != "--force" ]]; then
  echo "VLCKit ${VLCKIT_VERSION} already installed at ${DEST}"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Downloading VLCKit ${VLCKIT_VERSION} from VideoLAN…"
curl --fail --location --progress-bar -o "${WORK}/${ARCHIVE}" "$URL"

echo "Verifying SHA-256…"
ACTUAL="$(shasum -a 256 "${WORK}/${ARCHIVE}" | awk '{print $1}')"
if [[ "$ACTUAL" != "$SHA256" ]]; then
  echo "Checksum mismatch! expected ${SHA256}, got ${ACTUAL}" >&2
  exit 1
fi

mkdir "${WORK}/x"
tar -xJf "${WORK}/${ARCHIVE}" -C "${WORK}/x"
SRC="${WORK}/x/VLCKit - binary package/VLCKit.xcframework"
[[ -d "$SRC" ]] || { echo "VLCKit.xcframework not found in archive" >&2; exit 1; }

rm -rf "$DEST"
# ditto preserves the framework's symlinks and code signature.
ditto "$SRC" "$DEST"
echo "$VLCKIT_VERSION" > "$STAMP"
echo "Installed VLCKit ${VLCKIT_VERSION} → ${DEST}"
