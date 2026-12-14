#!/bin/bash
# Makes the download for other people: build/release/ClipPill-<version>.dmg, with the app
# for Apple silicon and Intel Macs and a shortcut to Applications.
#   ./scripts/make-dmg.sh
# The app in build/ClipPill.app isn't touched. Signed ad-hoc, so macOS warns the first time
# it's opened (see README). With an Apple Developer ID: SIGN_IDENTITY="Developer ID
# Application: ..." ./scripts/make-dmg.sh, then notarise the .dmg.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
OUT="$PWD/build/release"
DMG="$OUT/ClipPill-$VERSION.dmg"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/clippill-dmg.XXXXXX")"
trap 'rm -rf "${STAGE:?}"' EXIT

UNIVERSAL=1 SIGN_IDENTITY="${SIGN_IDENTITY:--}" APP_PATH="$STAGE/ClipPill.app" ./scripts/build-app.sh
codesign --verify --strict "$STAGE/ClipPill.app"
if LC_ALL=C /usr/bin/grep -rqaF -e "$HOME" -e "$(id -un)" "$STAGE/ClipPill.app"; then
  echo "error: the app contains your user name or home folder; not making the download" >&2
  exit 1
fi
ln -s /Applications "$STAGE/Applications"

mkdir -p "$OUT"
hdiutil create -quiet -ov -volname "ClipPill $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
hdiutil verify -quiet "$DMG"
echo "Made $DMG"
shasum -a 256 "$DMG"
