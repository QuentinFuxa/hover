#!/bin/bash
# Checks on a real screen that what is hidden from Holo stays out of its screenshots.
# With guardrails: that real clicks and keys with an effect wait for the user (Guardrails.swift).
#   Tests/Hidden/run.sh safari|chrome|firefox|notifications|guardrails
# It opens windows and edits /etc/hosts, so it runs only on a CI Mac.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ "${CI:-}" = true ] || { echo "Only on CI: it takes over the screen."; exit 1; }
OUT=build/Hidden; mkdir -p "$OUT" .build/hidden
echo "127.0.0.1 open.test hidden.test" | sudo tee -a /etc/hosts >/dev/null
sudo python3 Tests/Hidden/pages.py >/dev/null 2>&1 &
FLAGS=(-sdk "$(xcrun --show-sdk-path)" -swift-version 5 -target arm64-apple-macos14.0 -Onone -enable-testing)
swiftc "${FLAGS[@]}" -module-name DiveKit -parse-as-library -emit-module -emit-module-path .build/hidden/DiveKit.swiftmodule \
  -emit-library -static -o .build/hidden/libDiveKit.a $(find Sources/DiveKit -name '*.swift')
swiftc "${FLAGS[@]}" -module-name HiddenTest -I .build/hidden -L .build/hidden -lDiveKit -o .build/hidden/test Tests/Hidden/*.swift \
  Sources/Hover/InkOverlay.swift Sources/Hover/Style.swift  # the question beside the target
.build/hidden/test "$1" "$OUT"
