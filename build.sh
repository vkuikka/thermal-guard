#!/bin/sh
# Builds dist/Thermal Guard.app.
#   --install  also copies the app to ~/Applications and opens it.
#   --release  builds the app for Intel and Apple silicon, signs it with your Developer ID, has Apple notarize it and makes
#              dist/ThermalGuard-<version>.zip for a GitHub release and the Homebrew cask.
#              It needs the notarytool profile "thermal-guard", see docs/development.md.
#              scripts/release.sh calls this and publishes the zip.
set -e
cd "$(dirname "$0")"

VERSION=$(cat VERSION)
if [ "$1" = "--release" ] && ! xcrun notarytool history --keychain-profile "${NOTARY_PROFILE:-thermal-guard}" >/dev/null 2>&1; then
  echo "The notarytool profile \"${NOTARY_PROFILE:-thermal-guard}\" is missing or does not work. See docs/development.md."
  exit 1
fi

# A release has code for Intel and for Apple silicon. Other builds have only the code for this Mac.
ARCHS=""
if [ "$1" = "--release" ]; then ARCHS="--arch arm64 --arch x86_64"; fi
swift build -c release $ARCHS --product ThermalGuard
swift build -c release $ARCHS --product tg-helper
BIN=$(swift build -c release $ARCHS --show-bin-path)
APP="dist/Thermal Guard.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ThermalGuard" "$APP/Contents/MacOS/ThermalGuard"
cp "$BIN/tg-helper" "$APP/Contents/Resources/tg-helper"

# App icon. scripts/logo.swift draws it. It is drawn again only when the script changes.
ICON=.build/AppIcon.png
if [ ! -f "$ICON" ] || [ scripts/logo.swift -nt "$ICON" ]; then
  swiftc -O scripts/logo.swift -o .build/logo
  .build/logo icon "$ICON"
fi
ICONSET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICON" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$ICON" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Thermal Guard</string>
  <key>CFBundleDisplayName</key><string>Thermal Guard</string>
  <key>CFBundleIdentifier</key><string>com.vkuikka.thermalguard</string>
  <key>CFBundleExecutable</key><string>ThermalGuard</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Thermal Guard starts the music in Spotify when you press the play key.</string>
</dict>
</plist>
EOF

if [ "$1" != "--release" ]; then
  codesign --force --deep --sign - "$APP"
  echo "Built $APP"
fi

if [ "$1" = "--release" ]; then
  IDENTITY="${SIGN_IDENTITY:-Developer ID Application: VILLE KUIKKA (6NLK95X5V5)}"
  PROFILE="${NOTARY_PROFILE:-thermal-guard}"
  ZIP="dist/ThermalGuard-$VERSION.zip"
  for f in "$APP/Contents/MacOS/ThermalGuard" "$APP/Contents/Resources/tg-helper"; do
    # Newer versions of lipo take only one arch after -verify_arch, so each arch is checked by itself.
    { lipo "$f" -verify_arch arm64 && lipo "$f" -verify_arch x86_64; } \
      || { echo "$f does not have code for both Intel and Apple silicon."; exit 1; }
  done
  # The app sends Apple Events to Spotify. The hardened runtime blocks that without this entitlement.
  ENT=.build/release.entitlements
  cat > "$ENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.automation.apple-events</key><true/>
</dict>
</plist>
EOF
  # The helper is signed first, because the app's signature includes the helper file.
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    --identifier com.vkuikka.thermalguard.helper "$APP/Contents/Resources/tg-helper"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" --entitlements "$ENT" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
  # Stapling adds the notarization ticket to the app, so macOS can check it without the network.
  xcrun stapler staple "$APP"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  spctl --assess --type execute --verbose "$APP"
  echo "Built $ZIP"
  echo "sha256: $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
fi

if [ "$1" = "--install" ]; then
  pkill -x ThermalGuard 2>/dev/null || true
  # On quit the app sets the fans to Auto. Until it has quit, `open` fails with error -600.
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x ThermalGuard > /dev/null || break
    sleep 0.5
  done
  mkdir -p ~/Applications
  rm -rf ~/Applications/"Thermal Guard.app"
  cp -R "$APP" ~/Applications/
  open ~/Applications/"Thermal Guard.app"
  echo "Installed to ~/Applications/Thermal Guard.app"
fi
