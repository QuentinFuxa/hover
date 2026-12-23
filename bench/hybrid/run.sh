#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
case "${1:-}" in
    planner|evidence|ambiguity) test_name=$1 ;;
    *) echo "Usage: $0 planner|evidence|ambiguity --live" >&2; exit 2 ;;
esac
[[ "${2:-}" == "--live" ]] || { echo "Requires --live for Holo API calls" >&2; exit 2; }
out=.build/swiftc/debug
sdk=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk | sort -V | tail -1)}
if [[ ! -e "$out/libDiveKit.a" || -n $(find Sources/DiveKit -name '*.swift' -newer "$out/libDiveKit.a" -print -quit) ]]; then
    scripts/test.sh >&2
fi
root=$(mktemp -d "$PWD/.build/hybrid.XXXXXX")
trap 'rm -rf "$root"' EXIT
swiftc -sdk "$sdk" -swift-version 5 -target arm64-apple-macos26.0 -I "$out/mods" -L "$out" -lDiveKit \
    -o "$root/Check" "bench/hybrid/$test_name.swift"
if [[ -n "${HOLO_CREDENTIALS_DIR:-}" ]]; then cd "$HOLO_CREDENTIALS_DIR"; fi
"$root/Check" --live
