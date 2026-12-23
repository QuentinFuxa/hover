#!/bin/bash
# The Finder tools in the real Finder, on a new folder of their own. macOS asks once to let the terminal control it.
#   Tests/Finder/run.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT=$(scripts/compile.sh debug | tail -1)
SDK=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
swiftc -sdk "${SDK:-$(xcrun --show-sdk-path)}" -swift-version 5 -target "arm64-apple-macos${HOVER_MACOS:-14.0}" -Onone \
  -I "$OUT/mods" -L "$OUT" -lDiveKit -o "$OUT/FinderFiles" Tests/Finder/main.swift
[ "${1:-}" = build ] || "$OUT/FinderFiles"
