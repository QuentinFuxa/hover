#!/bin/bash
# Sparkle, which installs the updates (https://sparkle-project.org): the official build, downloaded once and checked.
#   scripts/sparkle.sh             → the folder that holds Sparkle.framework
#   scripts/sparkle.sh CONTENTS    also puts it in the app; scripts/build.sh signs it
# Keep the version and the digest the same as in Package.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.10.1
digest=4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a
folder=.build/sparkle-$version
frameworks=$folder/Sparkle.xcframework/macos-arm64_x86_64
if [ ! -d "$folder" ]; then
  mkdir -p .build
  temp=$(mktemp -d .build/sparkle-XXXXXX)
  trap 'rm -rf "$temp"' EXIT
  curl --proto '=https' -fsSL --retry 2 --max-time 120 -o "$temp/sparkle.zip" \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-for-Swift-Package-Manager.zip"
  echo "$digest  $temp/sparkle.zip" | shasum -a 256 -c - >&2
  ditto -x -k "$temp/sparkle.zip" "$temp/unpacked"
  mv "$temp/unpacked" "$folder"
fi
if [ -n "${1:-}" ]; then
  mkdir -p "$1/Frameworks" "$1/Resources"
  ditto "$frameworks/Sparkle.framework" "$1/Frameworks/Sparkle.framework"
  # Its XPC services are for sandboxed apps, its headers for compiling.
  for extra in XPCServices Headers PrivateHeaders Modules; do
    rm -rf "$1/Frameworks/Sparkle.framework/$extra" "$1/Frameworks/Sparkle.framework/Versions/B/$extra"
  done
  cp "$folder/LICENSE" "$1/Resources/Sparkle-LICENSE.txt"
fi
echo "$frameworks"
