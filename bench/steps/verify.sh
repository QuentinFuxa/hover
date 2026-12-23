#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ "${1:-}" != --live ]]; then
    echo "Use bench/steps/verify.sh --live for fourteen H model calls on synthetic screens."
    exit 2
fi
out=.build/swiftc/debug
sdk=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)}
if [[ ! -e "$out/libDiveKit.a" || -n $(find Sources/DiveKit -name '*.swift' -newer "$out/libDiveKit.a" -print -quit) ]]; then
    scripts/test.sh
fi
swiftc -sdk "${sdk:-$(xcrun --show-sdk-path)}" -swift-version 5 -target arm64-apple-macos26.0 -I "$out/mods" -L "$out" -lDiveKit -o "$out/VerifySteps" bench/steps/verify.swift
"$out/VerifySteps" --live
