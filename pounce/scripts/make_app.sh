#!/bin/bash
# Builds Pounce and wraps it in a signed Pounce.app. Signing with your Apple Development certificate means macOS keeps
# its permissions across rebuilds. Usage: scripts/make_app.sh <debug|release> <path/to/Pounce.app>
# DEVELOPMENT=1 makes "Pounce Dev" (com.noo-bass.pounce.dev): macOS ties permissions and Keychain access to the exact
# signature, so a development copy sharing the released app's name would steal its permissions and its saved key.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION=$1
APP=$2

swift build -c "$CONFIGURATION"
BUILT=.build/$CONFIGURATION
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILT/Pounce" "$APP/Contents/MacOS/Pounce"
cp Info.plist "$APP/Contents/Info.plist"
if [ -n "${DEVELOPMENT:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.noo-bass.pounce.dev" -c "Set :CFBundleName Pounce Dev" "$APP/Contents/Info.plist"
fi
cp AppIcon.icns "$APP/Contents/Resources/"
rm -rf "$APP/Contents/Resources/Pounce_Pounce.bundle"
cp -R "$BUILT/Pounce_Pounce.bundle" "$APP/Contents/Resources/" # the artwork
# Hardened runtime with the app's entitlements on every build, as notarization requires, so a debug build fails the
# same way a release would. CODESIGN_TIMESTAMP=1 adds Apple's secure timestamp, which notarization also requires.
codesign --force --options runtime --entitlements Pounce.entitlements ${CODESIGN_TIMESTAMP:+--timestamp} \
  --sign "${CODESIGN_IDENTITY:-Apple Development}" "$APP"
