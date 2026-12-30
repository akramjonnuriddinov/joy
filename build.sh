#!/bin/bash
# Builds build/Joy.app. Run it with: ./build.sh && open build/Joy.app
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app=build/Joy.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Joy" "$app/Contents/MacOS/Joy"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Joy</string>
<key>CFBundleExecutable</key><string>Joy</string>
<key>CFBundleIdentifier</key><string>local.joy.app</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# macOS allows notifications only for properly signed apps. Without a certificate, Joy still runs but can't notify.
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app"
echo "Ready: $app"
