#!/bin/bash
# Builds ClipPill.app into ./build. Needs Xcode or the Xcode Command Line Tools.
#   ./scripts/build-app.sh            # signed with "ClipPill Local Signing" if you made it
#                                     # (scripts/make-signing-cert.sh), else ad-hoc
#   UNIVERSAL=1 ./scripts/build-app.sh   # runs on both Apple silicon and Intel Macs
#   SIGN_IDENTITY="Developer ID Application: ..." ./scripts/build-app.sh   # for sharing
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -n "${UNIVERSAL:-}" ]]; then
  # One build per chip, joined below (SwiftPM's own way to do this needs full Xcode).
  BINS=()
  for ARCH in arm64 x86_64; do
    swift build -c release --arch "$ARCH"
    BINS+=("$(swift build -c release --arch "$ARCH" --show-bin-path)/ClipPill")
  done
else
  swift build -c release
  BINS=("$(swift build -c release --show-bin-path)/ClipPill")
fi

APP="${APP_PATH:-build/ClipPill.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/ClipPill"
# Takes out debugging names, which include the folder this was built in.
strip -S -x "$APP/Contents/MacOS/ClipPill"
cp Resources/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

LOCAL_IDENTITY="ClipPill Local Signing"
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
  if [[ "$IDENTITIES" == *"\"$LOCAL_IDENTITY\""* ]]; then
    SIGN_IDENTITY="$LOCAL_IDENTITY"
  else
    SIGN_IDENTITY="-"
    echo "warning: signing ad-hoc. macOS will ask for Accessibility again after every rebuild."
    echo "         Run ./scripts/make-signing-cert.sh once to keep the permission across rebuilds."
  fi
fi
codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP"
echo "Signed with: $SIGN_IDENTITY"
echo "Built $APP"
echo "Run it with: open $APP"
