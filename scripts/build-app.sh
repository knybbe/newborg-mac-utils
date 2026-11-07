#!/bin/bash
# Builds "Newborg Mac Utils.app" (and optionally a DMG) into ./build. Never installs, never resets
# permissions, never strips quarantine. Usage: scripts/build-app.sh [--dmg]
#   SIGN_IDENTITY="Developer ID Application: …"  sign with hardened runtime (release)
#   (unset)                                       ad-hoc signature for local testing only
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
OUT="$ROOT/build"
APP="$OUT/Newborg Mac Utils.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)

swift build -c release --arch arm64
BIN=$(swift build -c release --arch arm64 --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/NewborgMacUtils" "$APP/Contents/MacOS/NewborgMacUtils"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp LICENSE NOTICE.md "$APP/Contents/Resources/"

ICONSET="$OUT/AppIcon.iconset"
if [ ! -f "$OUT/AppIcon.icns" ] || [ scripts/make-icon.swift -nt "$OUT/AppIcon.icns" ]; then
  rm -rf "$ICONSET"
  swift scripts/make-icon.swift "$ICONSET"
  iconutil -c icns "$ICONSET" -o "$OUT/AppIcon.icns"
fi
cp "$OUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
  echo "Signed with: $SIGN_IDENTITY"
else
  codesign --force --sign - "$APP"
  echo "NOTE: ad-hoc signature (local testing only). macOS ties permissions to the signature,"
  echo "      so Accessibility may need re-allowing after each local rebuild. Releases need SIGN_IDENTITY."
fi
codesign --verify --strict "$APP"
echo "Built $APP ($VERSION)"

if [ "${1:-}" = "--dmg" ]; then
  STAGE="$OUT/dmg-stage"
  DMG="$OUT/NewborgMacUtils-$VERSION.dmg"
  rm -rf "$STAGE" "$DMG"
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Newborg Mac Utils" -srcfolder "$STAGE" -format UDZO -fs HFS+ "$DMG" >/dev/null
  rm -rf "$STAGE"
  [ -n "${SIGN_IDENTITY:-}" ] && codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  shasum -a 256 "$DMG" | tee "$DMG.sha256"
fi
