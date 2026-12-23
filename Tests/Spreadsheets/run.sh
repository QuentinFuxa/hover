#!/bin/bash
# The spreadsheet tools in the real apps, on new documents closed without saving. macOS asks once to let the terminal control them.
#   Tests/Spreadsheets/run.sh numbers|excel
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT=$(scripts/compile.sh debug | tail -1)
SDK=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
swiftc -sdk "${SDK:-$(xcrun --show-sdk-path)}" -swift-version 5 -target "arm64-apple-macos${HOVER_MACOS:-14.0}" -Onone \
  -I "$OUT/mods" -L "$OUT" -lDiveKit -o "$OUT/Spreadsheets" Tests/Spreadsheets/main.swift
[ "${1:-}" = build ] || "$OUT/Spreadsheets" "${1:-numbers}"
