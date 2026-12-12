#!/bin/bash
# Builds the app, installs it to ~/Applications and starts it.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-app.sh
DEST="$HOME/Applications/Screen Recorder.app"
pkill -x ScreenRecorder 2>/dev/null || true
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
cp -R "build/Screen Recorder.app" "$DEST"
open "$DEST"
echo "Installed $DEST"
