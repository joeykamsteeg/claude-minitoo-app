#!/bin/zsh
# Renders docs/screenshots/menu-bar-window.png: the menu bar window with example sessions.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
cp Tools/MenuScreenshot.swift build/main.swift
swiftc -o build/menu-screenshot $(ls Sources/*.swift | grep -v main.swift) build/main.swift
rm build/main.swift
build/menu-screenshot docs/screenshots/menu-bar-window.png
echo "Saved docs/screenshots/menu-bar-window.png"
