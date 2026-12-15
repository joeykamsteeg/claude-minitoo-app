#!/bin/zsh
# Builds build/claude-minitoo as one universal binary (Apple silicon + Intel) you can copy to any Mac.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13" \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Support/Info.plist \
    -o "build/claude-minitoo-$arch" Sources/*.swift
done
lipo -create -output build/claude-minitoo build/claude-minitoo-arm64 build/claude-minitoo-x86_64
rm build/claude-minitoo-arm64 build/claude-minitoo-x86_64

# macOS asks Bluetooth permission per app, so the program ships as an app bundle:
# double-click it, or run it with `open` (see README). Ad-hoc signed so the Info.plist is bound to it.
app="build/claude-minitoo.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Support/Info.plist "$app/Contents/Info.plist"
cp Support/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp build/claude-minitoo "$app/Contents/MacOS/claude-minitoo"
codesign --force --sign - "$app"
echo "Built build/claude-minitoo and $app ($(lipo -archs build/claude-minitoo))"
