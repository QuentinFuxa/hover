#!/bin/bash
# Background mode in real Mac apps, on a real screen, with scripted answers in place of Holo's (no key, no network).
# It opens apps, types and changes the app in front, so it runs only on a CI Mac.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ "${CI:-}" = true ] || { echo "Only on CI: it takes over the screen."; exit 1; }
OUT=build/Background; mkdir -p "$OUT" .build/background
python3 bench/background/serve.py >/dev/null 2>&1 &
trap 'kill $! 2>/dev/null || true' EXIT
FLAGS=(-sdk "$(xcrun --show-sdk-path)" -swift-version 5 -target arm64-apple-macos14.0 -Onone -enable-testing)
swiftc bench/background/Fixture.swift -o .build/background/Desk
swiftc "${FLAGS[@]}" -module-name DiveKit -parse-as-library -emit-module -emit-module-path .build/background/DiveKit.swiftmodule \
  -emit-library -static -o .build/background/libDiveKit.a $(find Sources/DiveKit -name '*.swift')
swiftc "${FLAGS[@]}" -module-name BackgroundTest -I .build/background -L .build/background -lDiveKit \
  -o .build/background/test Tests/Background/*.swift
.build/background/test "$OUT" -baseURL http://127.0.0.1:18244/v1 -logLevel debug "$@"
