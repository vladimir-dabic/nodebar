#!/bin/sh
# Packs build/Nodebar.app into a drag-to-install DMG (unsigned).
#   ./scripts/make-dmg.sh [output.dmg]     default: build/Nodebar.dmg
set -e
cd "$(dirname "$0")/.."
APP="build/Nodebar.app"
OUT="${1:-build/Nodebar.dmg}"
[ -d "$APP" ] || { echo "Missing $APP; run ./scripts/build-app.sh first" >&2; exit 1; }

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"   # drag target in the DMG window

rm -f "$OUT"
hdiutil create -volname "Nodebar" -srcfolder "$STAGING" -ov -format UDZO -fs HFS+ "$OUT" >/dev/null
echo "Built $OUT"
