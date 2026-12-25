#!/bin/bash
# Holo in front of pages that go on by themselves (bench/live/pages), in a Chrome without a window. See main.swift.
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ -n "${HOVER_BUILT:-}" ]] || scripts/compile.sh debug >/dev/null
OUT=.build/swiftc/debug
SDK=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
[[ -n "${HOVER_BUILT:-}" ]] || swiftc -sdk "${SDK:-$(xcrun --show-sdk-path)}" -swift-version 5 -target "arm64-apple-macos${HOVER_MACOS:-14.0}" -Onone \
    -module-name LiveBench -I "$OUT/mods" -L "$OUT" -lDiveKit -o "$OUT/LiveBench" bench/live/main.swift
"$OUT/LiveBench" "$@" "$PWD/bench/live"
