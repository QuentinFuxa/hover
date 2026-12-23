#!/bin/bash
# Self-tests without XCTest (the Command Line Tools ship none): compiles Tests/SelfTest against
# a debug DiveKit and runs it. Offline by default. See bench/regression/README.md.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(scripts/compile.sh debug | tail -1)
SDK=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
swiftc -sdk "${SDK:-$(xcrun --show-sdk-path)}" -swift-version 5 -target "arm64-apple-macos${HOVER_MACOS:-14.0}" -Onone -j"$(sysctl -n hw.ncpu)" -module-name SelfTest \
  -I "$OUT/mods" -L "$OUT" -lDiveKit -o "$OUT/SelfTest" Tests/SelfTest/*.swift
"$OUT/SelfTest"
bench/regression/suite.sh "$@"
