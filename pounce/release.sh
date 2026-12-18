#!/bin/bash
# Builds a Pounce download anyone can open: an optimised app signed with your Developer ID, inside a disk image that
# Apple has notarized (scanned and approved), so macOS opens it without a warning.
# Usage: pounce/release.sh 0.2
# Needs, once: a "Developer ID Application" certificate in your keychain, and notarization login saved with
#   xcrun notarytool store-credentials pounce --apple-id <your Apple ID> --team-id 48LE94555L
set -euo pipefail
cd "$(dirname "$0")"
VERSION=${1:?give a version, e.g. pounce/release.sh 0.2}
IDENTITY="Developer ID Application"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD)" Info.plist # always goes up

DIST=.build/dist
rm -rf "$DIST" && mkdir -p "$DIST/staging"
CODESIGN_IDENTITY=$IDENTITY CODESIGN_TIMESTAMP=1 scripts/make_app.sh release "$DIST/staging/Pounce.app"
ln -s /Applications "$DIST/staging/Applications" # so the disk image shows "drag Pounce to Applications"

DMG="$DIST/Pounce-$VERSION.dmg"
hdiutil create -volname Pounce -srcfolder "$DIST/staging" -ov -format UDZO "$DMG"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

echo "Sending to Apple for notarization (usually a few minutes)..."
xcrun notarytool submit "$DMG" --keychain-profile pounce --wait
xcrun stapler staple "$DMG" # attaches Apple's approval, so it opens even offline
spctl --assess --type open --context context:primary-signature -vv "$DMG"
echo "Ready: $PWD/$DMG"
