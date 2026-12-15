#!/bin/zsh
# Draws the app icon (Tools/AppIcon/main.swift) and saves it as Support/AppIcon.icns.
# Only needed after changing the drawing: build.sh uses the .icns that is checked in.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -O -o build/app-icon Tools/AppIcon/main.swift
build/app-icon build/AppIcon.png
iconset=build/AppIcon.iconset
rm -rf "$iconset" && mkdir -p "$iconset"
for points in 16 32 128 256 512; do
  sips -z $points $points build/AppIcon.png --out "$iconset/icon_${points}x${points}.png" >/dev/null
  sips -z $((points * 2)) $((points * 2)) build/AppIcon.png --out "$iconset/icon_${points}x${points}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o Support/AppIcon.icns
echo "Saved Support/AppIcon.icns"
