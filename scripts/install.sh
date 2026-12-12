#!/bin/bash
# Builds the app, installs it to ~/Applications and (re)starts it.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-app.sh
DEST="$HOME/Applications/Screen Recorder.app"
AGENT="gui/$(id -u)/local.screen-recorder"

# Sync into the existing bundle instead of replacing it: the launch agent's registration refers to it.
mkdir -p "$DEST"
rsync -a --delete "build/Screen Recorder.app/" "$DEST/"

if launchctl print "$AGENT" 2>/dev/null | grep -q "state = running"; then
    # Running under its launch agent: restart it there with the new build.
    launchctl kickstart -k "$AGENT"
else
    # First install, or opened by hand: start it; it loads the agent, which then takes over.
    pkill -x ScreenRecorder 2>/dev/null || true
    sleep 0.5
    open "$DEST"
fi
echo "Installed $DEST"
