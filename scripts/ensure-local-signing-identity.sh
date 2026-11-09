#!/bin/bash
# Ensures a stable self-signed codesigning identity in a private keychain under
# ~/Library/Application Support/Newborg Mac Utils/. TCC grants then survive rebuilds
# because the designated requirement anchors on the certificate hash, not the ad-hoc
# cdhash. Never prints or exports the private key. Safe to re-run.
set -euo pipefail
NAME="Newborg Mac Utils Local"
KC_DIR="${HOME}/Library/Application Support/Newborg Mac Utils"
KC="${KC_DIR}/signing.keychain-db"
PASS_FILE="${KC_DIR}/.signing-keychain-pass"

mkdir -p "$KC_DIR"
chmod 700 "$KC_DIR"

if [ ! -f "$PASS_FILE" ]; then
  umask 077
  openssl rand -base64 32 > "$PASS_FILE"
  chmod 600 "$PASS_FILE"
fi
# shellcheck disable=SC2155
KPASS=$(cat "$PASS_FILE")

if [ ! -f "$KC" ]; then
  security create-keychain -p "$KPASS" "$KC" >/dev/null
  security set-keychain-settings -lut 21600 "$KC"
fi
security unlock-keychain -p "$KPASS" "$KC" >/dev/null

# Keep login + system on the search list; put ours first for codesign lookup.
security list-keychains -d user -s "$KC" \
  "${HOME}/Library/Keychains/login.keychain-db" \
  /Library/Keychains/System.keychain >/dev/null

if security find-identity -p codesigning "$KC" 2>/dev/null | grep -F "$NAME" >/dev/null; then
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KPASS" "$KC" >/dev/null 2>&1 || true
  echo "Local signing identity ready: $NAME"
  exit 0
fi

TMP=$(mktemp -d /tmp/nmu-sign.XXXXXX)
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

openssl genrsa -out "$TMP/key.pem" 2048 2>/dev/null
openssl req -new -x509 -key "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 \
  -subj "/CN=${NAME}/O=Newborg Labs/C=FI" \
  -addext "extendedKeyUsage=codeSigning" \
  -addext "keyUsage=digitalSignature" \
  -addext "basicConstraints=critical,CA:FALSE" 2>/dev/null
PP=$(openssl rand -base64 24)
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" \
  -passout "pass:${PP}" -name "$NAME" 2>/dev/null
security import "$TMP/id.p12" -k "$KC" -P "$PP" -f pkcs12 -x -A >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KPASS" "$KC" >/dev/null 2>&1 || true

if ! security find-identity -p codesigning "$KC" 2>/dev/null | grep -F "$NAME" >/dev/null; then
  echo "error: failed to create local signing identity '$NAME'" >&2
  exit 1
fi
echo "Created local signing identity: $NAME"
