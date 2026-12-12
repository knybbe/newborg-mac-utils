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
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"

ICONSET="$OUT/AppIcon.iconset"
if [ ! -f "$OUT/AppIcon.icns" ] || [ scripts/make-icon.swift -nt "$OUT/AppIcon.icns" ]; then
  rm -rf "$ICONSET"
  swift scripts/make-icon.swift "$ICONSET"
  iconutil -c icns "$ICONSET" -o "$OUT/AppIcon.icns"
fi
cp "$OUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Prefer an explicit SIGN_IDENTITY (Developer ID for notarized releases). Otherwise ensure and
# use the stable local self-signed identity so TCC grants survive rebuilds. Ad-hoc is last resort.
LOCAL_ID="Newborg Mac Utils Local"
KC="${HOME}/Library/Application Support/Newborg Mac Utils/signing.keychain-db"
if [ -z "${SIGN_IDENTITY:-}" ]; then
  if scripts/ensure-local-signing-identity.sh; then
    SIGN_IDENTITY="$LOCAL_ID"
  fi
fi
if [ -n "${SIGN_IDENTITY:-}" ]; then
  if [ "$SIGN_IDENTITY" = "$LOCAL_ID" ]; then
    # Sign by certificate SHA-1 from the private keychain (CN can be ambiguous).
    HASH=$(security find-identity -p codesigning "$KC" 2>/dev/null | awk -v n="$LOCAL_ID" '$0 ~ n {print $2; exit}')
    [ -n "$HASH" ] || { echo "error: local signing identity hash not found" >&2; exit 1; }
    security unlock-keychain -p "$(cat "${HOME}/Library/Application Support/Newborg Mac Utils/.signing-keychain-pass")" "$KC" >/dev/null
    HASH_LC=$(printf '%s' "$HASH" | tr 'A-F' 'a-f')
    REQ="designated => identifier \"fi.iki.kny.NewborgMacUtils\" and certificate leaf = H\"${HASH_LC}\""
    # -r FILE is a path; -r =TEXT is a literal requirement (codesign(1) "Specifying requirements").
    codesign --force --keychain "$KC" --sign "$HASH" -r "=$REQ" "$APP"
    GOT=$(codesign -d -r- "$APP" 2>&1)
    echo "$GOT" | grep -F 'fi.iki.kny.NewborgMacUtils' >/dev/null \
      || { echo "error: designated requirement missing identifier" >&2; exit 1; }
    echo "$GOT" | grep -F 'certificate leaf' >/dev/null \
      || { echo "error: designated requirement missing certificate leaf" >&2; exit 1; }
    echo "Signed with: $LOCAL_ID"
    echo "Designated requirement: $REQ"
  else
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
    echo "Signed with: $SIGN_IDENTITY"
  fi
else
  codesign --force --sign - "$APP"
  echo "NOTE: ad-hoc signature (local testing only). macOS ties permissions to the signature,"
  echo "      so Accessibility may need re-allowing after each local rebuild."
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
  if [ -n "${SIGN_IDENTITY:-}" ]; then
    if [ "$SIGN_IDENTITY" = "$LOCAL_ID" ]; then
      HASH=$(security find-identity -p codesigning "$KC" 2>/dev/null | awk -v n="$LOCAL_ID" '$0 ~ n {print $2; exit}')
      codesign --force --keychain "$KC" --sign "$HASH" "$DMG"
    else
      codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    fi
  fi
  shasum -a 256 "$DMG" | tee "$DMG.sha256"
fi
