#!/bin/bash
# Replay only. Link the same harness against the original DiveKit. Never check out a user's tree.
set -euo pipefail
cd "$(dirname "$0")/../.."
ref=5059690
mkdir -p .build
tmp=$(mktemp -d "$PWD/.build/old-divekit.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
git archive "$ref" Sources/DiveKit | tar -xf - -C "$tmp"
mkdir -p "$tmp/mods"
sdk=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
swiftc -sdk "${sdk:-$(xcrun --show-sdk-path)}" -swift-version 5 -target arm64-apple-macos26.0 -Onone -enable-testing \
  -module-name DiveKit -parse-as-library -emit-module -emit-module-path "$tmp/mods/DiveKit.swiftmodule" \
  -emit-library -static -o "$tmp/libDiveKit.a" "$tmp"/Sources/DiveKit/*/*.swift
bench/regression/build.sh "$tmp" -D CLASSIC
"$tmp/Regression" --replay bench/regression/tasks.tsv "${1:-bench/regression/reference.jsonl}"
