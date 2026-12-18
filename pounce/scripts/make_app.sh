#!/bin/bash
# Builds Pounce and wraps it in a signed Pounce.app. Signing with your Apple Development certificate means macOS keeps
# its permissions across rebuilds. Usage: scripts/make_app.sh <debug|release> <path/to/Pounce.app>
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION=$1
APP=$2

swift build -c "$CONFIGURATION"
BUILT=.build/$CONFIGURATION
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILT/Pounce" "$APP/Contents/MacOS/Pounce"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/"
rm -rf "$APP/Contents/Resources/Pounce_Pounce.bundle"
cp -R "$BUILT/Pounce_Pounce.bundle" "$APP/Contents/Resources/" # the artwork
codesign --force --sign "${CODESIGN_IDENTITY:-Apple Development}" "$APP"
