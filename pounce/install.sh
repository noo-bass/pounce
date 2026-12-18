#!/bin/bash
# Builds an optimised "Pounce Dev" from this checkout, puts it in your Applications folder and opens it. It is kept
# separate from the released Pounce (its own name, permissions and saved key), so the two never get in each other's way.
# The transcript is written to ~/Library/Logs/Pounce/transcript.log.
set -euo pipefail
cd "$(dirname "$0")"
DESTINATION=/Applications
[ -w "$DESTINATION" ] || DESTINATION="$HOME/Applications"
mkdir -p "$DESTINATION"
pkill -f "Pounce Dev.app/Contents/MacOS/Pounce" || true # an open copy would keep running the old build
DEVELOPMENT=1 scripts/make_app.sh release "$DESTINATION/Pounce Dev.app"
echo "Installed $DESTINATION/Pounce Dev.app"
open "$DESTINATION/Pounce Dev.app"
