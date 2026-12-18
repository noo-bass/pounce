#!/bin/bash
# Builds an optimised Pounce.app, puts it in your Applications folder and opens it. After this, open Pounce like any app.
# The transcript is written to ~/Library/Logs/Pounce/transcript.log.
set -euo pipefail
cd "$(dirname "$0")"
DESTINATION=/Applications
[ -w "$DESTINATION" ] || DESTINATION="$HOME/Applications"
mkdir -p "$DESTINATION"
pkill -x Pounce || true # an open copy would keep running the old build
scripts/make_app.sh release "$DESTINATION/Pounce.app"
echo "Installed $DESTINATION/Pounce.app"
open "$DESTINATION/Pounce.app"
