#!/bin/sh
# Builds build/Nodebar.app (release, ad-hoc signed).
#   UNIVERSAL=1  build for Apple Silicon and Intel (used for GitHub releases)
#   VERSION=1.2.3  version written to Info.plist (default 0.1.0)
set -e
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.1.0}"
if [ "$UNIVERSAL" = "1" ]; then
    swift build -c release --product Nodebar --arch arm64 --arch x86_64
    BIN=".build/apple/Products/Release/Nodebar"
else
    swift build -c release --product Nodebar
    BIN=".build/release/Nodebar"
fi
APP="build/Nodebar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Nodebar"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Nodebar</string>
    <key>CFBundleDisplayName</key><string>Nodebar</string>
    <key>CFBundleIdentifier</key><string>dev.nodebar.Nodebar</string>
    <key>CFBundleExecutable</key><string>Nodebar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"
