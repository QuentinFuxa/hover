#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=.build/swiftc/debug
sdk=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk | sort -V | tail -1)
if [[ ! -e "$out/libDiveKit.a" || -n $(find Sources/DiveKit -name '*.swift' -newer "$out/libDiveKit.a" -print -quit) ]]; then
    scripts/test.sh
fi
root=$(mktemp -d "$PWD/.build/window.XXXXXX")
cleanup() {
    if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
    rm -rf "$root"
}
pid=''
trap cleanup EXIT
if [[ "${1:-}" == "--panel" ]]; then
    cp bench/hybrid/panel.swift "$root/main.swift"
    swiftc -sdk "$sdk" -swift-version 5 -target arm64-apple-macos26.0 -enable-testing -I "$out/mods" -L "$out" -lDiveKit \
        -o "$root/Review" "$root/main.swift" Sources/Hover/Orb/*.swift Sources/Hover/Style.swift
    "$root/Review"
    exit 0
fi
swiftc -sdk "$sdk" -swift-version 5 -target arm64-apple-macos26.0 -o "$root/Fixture" bench/hybrid/Fixture.swift
cp bench/hybrid/window.swift "$root/main.swift"
sources=("$root/main.swift")
if [[ "${1:-}" == "--compare" ]]; then
    # Compile only the pinned Foundation-only snapshot and comparator. No network or app code.
    head -n 46 "$2" > "$root/Baseline.swift"
    expect=05a01517bc13709a0bdb0a14a139fbce9819aff636d011be9a7f214ab0d1658b
    [[ $(shasum -a 256 "$root/Baseline.swift" | cut -d' ' -f1) == "$expect" ]] || { echo "Unexpected comparator version" >&2; exit 2; }
    sources+=(-D PAIRED "$root/Baseline.swift" bench/hybrid/revalidation.swift)
fi
swiftc -sdk "$sdk" -swift-version 5 -target arm64-apple-macos26.0 -I "$out/mods" -L "$out" -lDiveKit -o "$root/Check" "${sources[@]}"
"$root/Fixture" "$root" &
pid=$!
for i in {1..100}; do if [[ -e "$root/status.json" ]]; then break; fi; sleep .05; done
[[ -s "$root/status.json" ]] || { echo "Test fixture did not publish its status" >&2; exit 1; }
if [[ -n "${HOLO_CREDENTIALS_DIR:-}" ]]; then cd "$HOLO_CREDENTIALS_DIR"; fi
"$root/Check" "$root" "$pid" "$@"
