#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:-.build/swiftc/debug}
sdk=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
sdk=${sdk:-$(xcrun --show-sdk-path)}
shift 2>/dev/null || true
swiftc -sdk "$sdk" -swift-version 5 -target arm64-apple-macos26.0 -I "$out/mods" -L "$out" -lDiveKit \
  -o "$out/Regression" "$@" bench/regression/*.swift
