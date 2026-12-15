#!/bin/zsh
# Runs the protocol and rendering tests (no MiniToo needed).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
cp Tests/ProtocolTests.swift build/main.swift
swiftc -O -o build/tests Sources/MiniTooProtocol.swift Sources/TextRenderer.swift \
  Sources/ClaudeStatus.swift Sources/StatusScreen.swift Sources/HookInstaller.swift Sources/SoundCue.swift Sources/Battery.swift build/main.swift
rm build/main.swift
build/tests
