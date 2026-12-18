#!/bin/bash
# Builds Pounce Dev.app, signs it so macOS keeps its permissions across rebuilds, and runs it with the transcript in this terminal.
# Extra arguments go to the app, e.g. ./run.sh --check-devices
set -euo pipefail
cd "$(dirname "$0")"

APP=".build/Pounce Dev.app"
DEVELOPMENT=1 scripts/make_app.sh debug "$APP"

# A copy still running would just be brought forward by `open`, and the new build would never start.
pkill -f "Pounce Dev.app/Contents/MacOS/Pounce" && sleep 1 || true

# Launched with `open` so macOS treats it as its own app with its own permissions, not as part of this terminal.
OUTPUT=$(tty 2>/dev/null) || OUTPUT="$PWD/.build/pounce.log"
trap 'pkill -INT -f "Pounce Dev.app/Contents/MacOS/Pounce" || true' INT
open -W --stdout "$OUTPUT" --stderr "$OUTPUT" "$APP" --args "$@"
