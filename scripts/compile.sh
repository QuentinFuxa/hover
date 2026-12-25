#!/bin/bash
# Compile DiveKit, Hover and hover-bench with swiftc, without SwiftPM.
#   scripts/compile.sh [release|debug]  → .build/swiftc/<config>/{Hover,HoverBench,libDiveKit.a}
# The SDK must match the compiler: HOVER_SDK if set, else the newest MacOSX26*.sdk of the
# Command Line Tools (a MacOSX27 SDK needs Swift 6.4), else xcrun's default. The app runs on macOS 14 and
# later (HOVER_MACOS overrides); what needs macOS 26 is behind `#available` checks.
# A debug build recompiles only what changed since the last one; a release build always starts from scratch.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
OUT=.build/swiftc/$CONFIG
SDK=${HOVER_SDK:-$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1 || true)}
SDK=${SDK:-$(xcrun --show-sdk-path)}
OPT=$([ "$CONFIG" = release ] && echo "-O" || echo "-Onone -g -enable-testing")
MACOS=${HOVER_MACOS:-14.0}
FLAGS=(-sdk "$SDK" -swift-version 5 -target "arm64-apple-macos$MACOS" $OPT -j"$(sysctl -n hw.ncpu)")
mkdir -p "$OUT/mods"

# Where swiftc keeps each file's object and dependencies between two debug builds.
file_map() {
  local dir=$1 name source; shift
  printf '{"": {"swift-dependencies": "%s/module.swiftdeps"}' "$dir"
  for source in "$@"; do
    name=${source//\//_}; name=${name%.swift}
    printf ',\n"%s": {"object": "%s/%s.o", "swift-dependencies": "%s/%s.swiftdeps"}' "$source" "$dir" "$name" "$dir" "$name"
  done
  echo '}'
}

# compile MODULE [swiftc arguments]
compile() {
  local module=$1 sources source; shift
  sources=()
  while IFS= read -r source; do sources+=("$source"); done < <(find "Sources/$module" -name '*.swift' | sort)
  if [ "$CONFIG" != release ]; then
    mkdir -p "$OUT/$module.build"
    file_map "$OUT/$module.build" "${sources[@]}" > "$OUT/$module.build/files.json"
    set -- "$@" -incremental -enable-batch-mode -output-file-map "$OUT/$module.build/files.json"
  fi
  swiftc "${FLAGS[@]}" -module-name "$module" -emit-module -emit-module-path "$OUT/mods/$module.swiftmodule" "$@" "${sources[@]}"
}

compile DiveKit -parse-as-library -emit-library -static -o "$OUT/libDiveKit.a"
SPARKLE=$(scripts/sparkle.sh)
rm -rf "$OUT/SileroVAD.mlmodelc"; cp -R Resources/SileroVAD.mlmodelc "$OUT/"  # hover-bench and the self-tests look for it there
for target in Hover HoverBench; do
  # swiftc links again only when a file of the target changed: a change in DiveKit alone would leave the old binary.
  [ "$OUT/libDiveKit.a" -nt "$OUT/$target" ] && rm -f "$OUT/$target"
  EXTRA=()
  [ "$target" != Hover ] || EXTRA=(-F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
  compile "$target" ${EXTRA[@]+"${EXTRA[@]}"} -emit-executable -I "$OUT/mods" -L "$OUT" -lDiveKit -o "$OUT/$target"
done
echo "$OUT"
