#!/bin/sh
# Builds build/CPU Tracker.app (release, ad-hoc signed).
set -e
cd "$(dirname "$0")/.."
swift build -c release --product CPUTracker
APP="build/CPU Tracker.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/CPUTracker "$APP/Contents/MacOS/CPUTracker"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>CPU Tracker</string>
    <key>CFBundleDisplayName</key><string>CPU Tracker</string>
    <key>CFBundleIdentifier</key><string>local.cpu-tracker</string>
    <key>CFBundleExecutable</key><string>CPUTracker</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"
