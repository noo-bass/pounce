#!/bin/bash
# Builds Pounce.app, signs it so macOS keeps its permissions across rebuilds, and runs it with the transcript in this terminal.
# Extra arguments go to the app, e.g. ./run.sh --check-devices
set -euo pipefail
cd "$(dirname "$0")"

APP=.build/Pounce.app
scripts/make_app.sh debug "$APP"

# Launched with `open` so macOS treats it as its own app with its own permissions, not as part of this terminal.
OUTPUT=$(tty 2>/dev/null) || OUTPUT="$PWD/.build/pounce.log"
trap 'pkill -INT -x Pounce || true' INT
open -W --stdout "$OUTPUT" --stderr "$OUTPUT" "$APP" --args "$@"
