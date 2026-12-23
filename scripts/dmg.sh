#!/bin/bash
# Build dist/Hover.dmg: the app (signed like scripts/build.sh, no key or local file inside) in a
# drag-to-Applications window. The app saves keys in the user's Vault after installation.
#   scripts/dmg.sh
# For a release, with the Developer ID certificate in the keychain and the notary key saved once with
# `xcrun notarytool store-credentials hover-notary`:
#   HOVER_SIGN_IDENTITY="Developer ID Application: …" HOVER_NOTARY_PROFILE=hover-notary scripts/dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -n "${HOVER_NOTARY_PROFILE:-}" ] && [[ "${HOVER_SIGN_IDENTITY:-}" != "Developer ID Application"* ]]; then
  echo "refusing: notarization needs HOVER_SIGN_IDENTITY=\"Developer ID Application: …\"" >&2; exit 1
fi
# The Python packages below run next to the signing key: only versions published before this date, never today's.
export UV_EXCLUDE_NEWER=2026-12-01T00:00:00Z
HOVER_NO_REGISTER=1 scripts/build.sh
APP=build/Hover.app
# Nothing local may ship: no .env files, no keys.
if [ -n "$(find "$APP" -name '.env*')" ]; then echo "refusing: a .env file is inside the app" >&2; exit 1; fi
# One command, no pipe: with pipefail, a match that ends grep early would read as no match. A key starts a word (symbol names can hold "sk_").
if LC_ALL=C grep -aEq '(^|[^A-Za-z0-9_])(hk-[A-Za-z0-9_-]{20,}|sk_[A-Za-z0-9]{24,})' "$APP/Contents/MacOS/Hover"; then echo "refusing: something that looks like a key is in the binary" >&2; exit 1; fi
mkdir -p dist
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" | awk '{print $1}')
BG=build/dmg-background.png
uv run -q --with pillow python scripts/dmg/background.py "$BG" Resources/Fonts/PlusJakartaSans.ttf
rm -f dist/Hover.dmg
uv run -q --with dmgbuild dmgbuild -s scripts/dmg/settings.py -D app="$APP" -D background="$BG" "Hover" dist/Hover.dmg
hdiutil verify dist/Hover.dmg >/dev/null
if [[ "${HOVER_SIGN_IDENTITY:-}" == "Developer ID Application"* ]]; then
  codesign --sign "$HOVER_SIGN_IDENTITY" --timestamp dist/Hover.dmg
fi
if [ -n "${HOVER_NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit dist/Hover.dmg --keychain-profile "$HOVER_NOTARY_PROFILE" --wait
  xcrun stapler staple dist/Hover.dmg   # fails if Apple refused the build
  spctl --assess --type open --context context:primary-signature --verbose dist/Hover.dmg
fi
echo "Built dist/Hover.dmg (Hover $VERSION, $(du -h dist/Hover.dmg | cut -f1))"
