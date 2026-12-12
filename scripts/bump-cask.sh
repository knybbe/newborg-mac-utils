#!/bin/bash
# Updates the Homebrew cask in knybbe/homebrew-tap to a published Newborg Mac Utils release.
#
#   scripts/bump-cask.sh <version> [--dry-run] [--tap-dir <dir>]
#
# Run it after the GitHub release <version> (with NewborgMacUtils-<version>.dmg and its .sha256)
# is published. The script:
#   1. downloads the release DMG and checks it against the release's .sha256 file,
#   2. clones (or reuses) the tap, sets version and sha256 in Casks/newborg-mac-utils.rb,
#   3. runs brew style / brew audit on the cask when brew is available,
#   4. commits as the current git identity and pushes to the tap (unless --dry-run).
# Needs: gh (logged in, or a public release), git, curl, shasum or sha256sum.
set -euo pipefail

VERSION=""
DRY_RUN=0
TAP_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --tap-dir) TAP_DIR="$2"; TAP_DIR_GIVEN=1; shift ;;
    -h|--help) sed -n 2,12p "$0"; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
    *) VERSION="$1" ;;
  esac
  shift
done
[ -n "$VERSION" ] || { echo "usage: $0 <version> [--dry-run] [--tap-dir <dir>]" >&2; exit 2; }
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: version must look like 0.1.16" >&2; exit 2; }

REPO="knybbe/newborg-mac-utils"
TAP_REPO="https://github.com/knybbe/homebrew-tap.git"
DMG="NewborgMacUtils-$VERSION.dmg"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "Downloading $DMG from $REPO release $VERSION ..."
if command -v gh >/dev/null 2>&1 && gh release view "$VERSION" -R "$REPO" >/dev/null 2>&1; then
  gh release download "$VERSION" -R "$REPO" -p "$DMG" -p "$DMG.sha256" -D "$WORK"
else
  BASE="https://github.com/$REPO/releases/download/$VERSION"
  curl -fsSL -o "$WORK/$DMG" "$BASE/$DMG"
  curl -fsSL -o "$WORK/$DMG.sha256" "$BASE/$DMG.sha256"
fi

if command -v shasum >/dev/null 2>&1; then
  ACTUAL=$(shasum -a 256 "$WORK/$DMG" | awk '{print $1}')
else
  ACTUAL=$(sha256sum "$WORK/$DMG" | awk '{print $1}')
fi
PUBLISHED=$(awk '{print $1}' "$WORK/$DMG.sha256" | tr 'A-F' 'a-f')
if [ "$ACTUAL" != "$PUBLISHED" ]; then
  echo "error: DMG sha256 $ACTUAL does not match the published $PUBLISHED" >&2
  exit 1
fi
echo "SHA-256 verified: $ACTUAL"

if [ -z "$TAP_DIR" ]; then
  TAP_DIR="$WORK/tap"
  git clone -q "$TAP_REPO" "$TAP_DIR"
else
  git -C "$TAP_DIR" pull -q --ff-only
fi
CASK="$TAP_DIR/Casks/newborg-mac-utils.rb"
[ -f "$CASK" ] || { echo "error: $CASK not found" >&2; exit 1; }

OLD_VERSION=$(sed -n 's/^  version "\(.*\)"$/\1/p' "$CASK")
if [ "$OLD_VERSION" = "$VERSION" ] && grep -q "sha256 \"$ACTUAL\"" "$CASK"; then
  echo "Cask is already at $VERSION with this sha256. Nothing to do."
  exit 0
fi

sed -i.bak -E "s/^  version \"[^\"]*\"$/  version \"$VERSION\"/" "$CASK"
sed -i.bak -E "s/^  sha256 \"[0-9a-f]*\"$/  sha256 \"$ACTUAL\"/" "$CASK"
rm -f "$CASK.bak"
grep -q "version \"$VERSION\"" "$CASK" && grep -q "sha256 \"$ACTUAL\"" "$CASK" || { echo "error: cask update failed" >&2; exit 1; }
git -C "$TAP_DIR" --no-pager diff -- Casks/newborg-mac-utils.rb

if command -v brew >/dev/null 2>&1; then
  brew style --cask "$CASK" || { echo "error: brew style failed" >&2; exit 1; }
  echo "(brew audit of a tap cask needs the tap installed; run: brew audit --cask knybbe/tap/newborg-mac-utils)"
fi

if [ "$DRY_RUN" = 1 ]; then
  echo "Dry run: not committing or pushing."
  if [ -z "${TAP_DIR_GIVEN:-}" ]; then
    echo "Dry run: the temporary tap clone is deleted on exit; pass --tap-dir to keep the edited cask."
  fi
  exit 0
fi

git -C "$TAP_DIR" add Casks/newborg-mac-utils.rb
git -C "$TAP_DIR" commit -q -m "newborg-mac-utils $VERSION"
git -C "$TAP_DIR" push -q origin HEAD:main
echo "Pushed cask $VERSION to knybbe/homebrew-tap."
