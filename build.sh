#!/bin/bash
# ./build.sh        builds build/Joy.app for this Mac
# ./build.sh share  builds docs/Joy.dmg, the website's download: Apple and Intel Macs, no personal certificate, no company logos
set -euo pipefail
version=0.6.1 # change this for every release
cd "$(dirname "$0")"
app=build/Joy.app
flags=(-c release)
if [ "${1:-}" = share ]; then
  app=build/share/Joy.app
  flags+=(--arch arm64 --arch x86_64 -Xswiftc -DSHARE --scratch-path .build/share)
fi
swift build "${flags[@]}" --product Joy
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build "${flags[@]}" --show-bin-path)/Joy" "$app/Contents/MacOS/Joy"
cp Tools/Joy.icns "$app/Contents/Resources/Joy.icns"
cp -R Languages/*.lproj "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleName</key><string>Joy</string>
<key>CFBundleExecutable</key><string>Joy</string>
<key>CFBundleIconFile</key><string>Joy</string>
<key>CFBundleIdentifier</key><string>local.joy.app</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
if [ "${1:-}" = share ]; then
  strip -Sx "$app/Contents/MacOS/Joy" # removes paths and names from this Mac
  codesign --force --sign - "$app"
  # The window people see after opening the download: Joy next to a link to Applications.
  ln -sfn /Applications build/share/Applications
  hdiutil create -quiet -ov -volname Joy -srcfolder build/share -fs HFS+ -format UDZO docs/Joy.dmg
  swift Tools/sign.swift docs/Joy.dmg "$version" > build/update.json && mv build/update.json docs/update.json
  echo "Ready to share: docs/Joy.dmg and docs/update.json, version $version"
else
  # The same certificate each time, so macOS keeps Joy's permissions after a rebuild.
  identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
  codesign --force --sign "${identity:--}" "$app"
  echo "Ready: $app"
fi
