#!/bin/bash
# Builds Pounce.app, signs it so macOS keeps its permissions across rebuilds, and runs it with the transcript in this terminal.
# Extra arguments go to the app, e.g. ./run.sh --check-devices
set -euo pipefail
cd "$(dirname "$0")"

swift build
APP=.build/Pounce.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/debug/Pounce "$APP/Contents/MacOS/Pounce"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/"
rm -rf "$APP/Contents/Resources/Pounce_Pounce.bundle"
cp -R .build/debug/Pounce_Pounce.bundle "$APP/Contents/Resources/" # the artwork
codesign --force --sign "${CODESIGN_IDENTITY:-Apple Development}" "$APP"

# Launched with `open` so macOS treats it as its own app with its own permissions, not as part of this terminal.
OUTPUT=$(tty 2>/dev/null) || OUTPUT="$PWD/.build/pounce.log"
trap 'pkill -INT -x Pounce || true' INT
open -W --stdout "$OUTPUT" --stderr "$OUTPUT" "$APP" --args "$@"
