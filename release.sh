#!/bin/zsh
# Builds the download for GitHub Releases: build/claude-minitoo-<version>.zip with the app in it.
# The version comes from Support/Info.plist (CFBundleShortVersionString).
set -euo pipefail
cd "$(dirname "$0")"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Support/Info.plist)
./test.sh
./build.sh
zip="build/claude-minitoo-$version.zip"
rm -f "$zip"
# ditto keeps the app bundle's signature and extended attributes intact, unlike plain zip.
ditto -c -k --keepParent build/claude-minitoo.app "$zip"
echo "Built $zip ($(du -h "$zip" | cut -f1 | tr -d ' '))"
echo "SHA-256: $(shasum -a 256 "$zip" | cut -d' ' -f1)"
