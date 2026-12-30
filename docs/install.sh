#!/bin/bash
# Installs Joy, or updates it: curl -fsSL https://joyap.netlify.app/install.sh | bash
# It downloads Joy.dmg, copies Joy to Applications and opens it. It never asks for a password.
set -euo pipefail

main() {
  [ "$(uname)" = Darwin ] || { echo "Joy is only for Mac."; exit 1; }
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "Joy needs macOS 14 or newer."; exit 1; }

  apps="${JOY_FOLDER:-/Applications}"
  [ -w "$apps" ] || apps="$HOME/Applications" # accounts that aren't administrators
  mkdir -p "$apps"
  work=$(mktemp -d)
  trap 'hdiutil detach -quiet "$work/disk" 2>/dev/null || true; rm -rf "$work"' EXIT

  echo "Downloading Joy..."
  curl -fsSL "${JOY_DMG:-https://joyap.netlify.app/Joy.dmg}" -o "$work/Joy.dmg"
  mkdir "$work/disk"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/disk" "$work/Joy.dmg"
  ditto "$work/disk/Joy.app" "$work/Joy.app"
  codesign --verify --strict "$work/Joy.app" # stops here if the download is damaged

  pkill -f "^$apps/Joy.app/Contents/MacOS/Joy" || true
  rm -rf "$apps/Joy.app"
  mv "$work/Joy.app" "$apps/Joy.app"
  open "$apps/Joy.app"
  echo "Done. Joy is in your menu bar, at the top right of the screen."
}

main # only runs when the whole script has arrived
