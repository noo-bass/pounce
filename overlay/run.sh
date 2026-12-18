#!/bin/bash
# Builds Overlay.app, signs it so macOS keeps its permissions across rebuilds, and runs it with the transcript in this terminal.
# Extra arguments go to the app, e.g. ./run.sh --check-devices
set -euo pipefail
cd "$(dirname "$0")"

swift build
APP=.build/Overlay.app
mkdir -p "$APP/Contents/MacOS"
cp .build/debug/Overlay "$APP/Contents/MacOS/Overlay"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign "${CODESIGN_IDENTITY:-Apple Development}" "$APP"

# Launched with `open` so macOS treats it as its own app with its own permissions, not as part of this terminal.
OUTPUT=$(tty 2>/dev/null) || OUTPUT="$PWD/.build/overlay.log"
trap 'pkill -INT -x Overlay || true' INT
open -W --stdout "$OUTPUT" --stderr "$OUTPUT" "$APP" --args "$@"
