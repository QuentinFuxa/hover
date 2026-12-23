#!/bin/bash
# Package the official Apple Silicon CLI and its MIT notice. No npm or Node at runtime.
set -euo pipefail
contents=$1
version=1.20.0
digest=b650e38d0bc27b840a44cfb801021db4577fdaad953424f2a2c2d909ef8f0a9d
archive=".build/elevenlabs-cli-$version.tgz"
mkdir -p .build "$contents/Helpers" "$contents/Resources"
if [ ! -f "$archive" ]; then
    temp=$(mktemp .build/elevenlabs-XXXXXX)
    trap 'rm -f "$temp"' EXIT
    curl --proto '=https' -fsS --retry 2 --max-time 60 -o "$temp" \
        "https://registry.npmjs.org/@elevenlabs/cli-darwin-arm64/-/cli-darwin-arm64-$version.tgz"
    echo "$digest  $temp" | shasum -a 256 -c -
    mv "$temp" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
tar -xOf "$archive" package/elevenlabs > "$contents/Helpers/elevenlabs"
tar -xOf "$archive" package/LICENSE > "$contents/Resources/ElevenLabs-CLI-LICENSE.txt"
chmod 755 "$contents/Helpers/elevenlabs"
