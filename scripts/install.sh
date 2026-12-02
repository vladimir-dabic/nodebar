#!/bin/sh
# Builds the app, replaces /Applications/Nodebar.app and restarts it.
set -e
cd "$(dirname "$0")/.."
./scripts/build-app.sh
DEST="/Applications/Nodebar.app"
pkill -x Nodebar 2>/dev/null || true
# Earlier builds were called "CPU Tracker"; remove that copy so only one runs.
pkill -x CPUTracker 2>/dev/null || true
rm -rf "/Applications/CPU Tracker.app"
rm -rf "$DEST"
cp -R "build/Nodebar.app" "$DEST"
open "$DEST"
echo "Installed and started $DEST"
