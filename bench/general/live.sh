#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=.build/swiftc/debug
if [[ ! -e "$out/libDiveKit.a" || -n $(find Sources/DiveKit -name '*.swift' -newer "$out/libDiveKit.a" -print -quit) ]]; then
    scripts/compile.sh debug
fi
sdk=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
swiftc -sdk "${sdk:-$(xcrun --show-sdk-path)}" -swift-version 5 -target arm64-apple-macos26.0 \
  -I "$out/mods" -L "$out" -lDiveKit -o "$out/GeneralBench" bench/general/main.swift
if [[ "${1:-}" == --check-tools ]]; then
    "$out/GeneralBench" --translate < bench/general/reference.jsonl > "$out/general-commands.jsonl"
    node bench/general/contracts.mjs "$out/general-commands.jsonl"
elif [[ "${1:-}" != --build-only ]]; then
    cd bench/general
    exec node run.mjs --live "$@"
fi
