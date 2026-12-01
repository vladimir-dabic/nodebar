#!/bin/sh
# Builds the app, replaces /Applications/CPU Tracker.app and restarts it.
set -e
cd "$(dirname "$0")/.."
./scripts/build-app.sh
DEST="/Applications/CPU Tracker.app"
pkill -x CPUTracker 2>/dev/null || true
rm -rf "$DEST"
cp -R "build/CPU Tracker.app" "$DEST"
open "$DEST"
echo "Installed and started $DEST"
