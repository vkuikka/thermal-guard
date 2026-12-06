#!/bin/sh
# Publishes the version in the file VERSION:
#   1. builds the signed and notarized zip with build.sh --release,
#   2. makes the GitHub release v<version> with the zip,
#   3. writes the cask with the new version and sha256 to the tap repo and pushes it.
# The tap repo is cloned to $TAP_DIR, by default ~/homebrew-tap.
set -e
cd "$(dirname "$0")/.."

VERSION=$(cat VERSION)
TAG="v$VERSION"
TAP="${TAP_DIR:-$HOME/homebrew-tap}"
ZIP="dist/ThermalGuard-$VERSION.zip"

stop() { echo "$1"; exit 1; }
[ "$(git branch --show-current)" = main ] || stop "Switch to main first."
[ -z "$(git status --porcelain)" ] || stop "Commit the changes first."
git fetch -q origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || stop "Local main and GitHub main are not the same. Push or pull first."
! gh release view "$TAG" >/dev/null 2>&1 || stop "The release $TAG exists already. Change VERSION."
[ -d "$TAP/.git" ] || git clone -q https://github.com/vkuikka/homebrew-tap.git "$TAP"
# A new tap repo is empty and has nothing to pull.
if git -C "$TAP" ls-remote --exit-code --heads origin >/dev/null; then git -C "$TAP" pull -q; fi

./build.sh --release
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

gh release create "$TAG" "$ZIP" --target main --title "Thermal Guard $VERSION" --generate-notes

CASK="$TAP/Casks/thermal-guard.rb"
mkdir -p "$TAP/Casks"
sed -e '/^# /d' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" \
  scripts/thermal-guard.rb > "$CASK"
git -C "$TAP" add Casks/thermal-guard.rb
git -C "$TAP" commit -q -m "Thermal Guard $VERSION"
git -C "$TAP" push -q origin HEAD

echo "Published $TAG"
echo "Install with: brew install --cask vkuikka/tap/thermal-guard"
