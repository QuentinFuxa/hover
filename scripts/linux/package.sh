#!/bin/bash
# Makes build/linux/hover_VERSION_ARCH.deb, for Ubuntu 24.04 and Debian 13 or later, on a machine of the same kind (Dockerfile).
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
scripts/linux/deps.sh
for product in Hover HoverSandbox; do scripts/linux/build.sh -c release --product $product; done
built=$(ls -d "${HOVER_BUILD:-.build}"/out/Products/Release-linux-"$(uname -m)")

# The same version as on the Mac, from the only place that says it.
version=$(sed -n 's/.*CFBundleShortVersionString<\/key><string>\([0-9.]*\) .*/\1/p' scripts/build.sh | head -1)
[ -n "$version" ] || { echo "no version in scripts/build.sh" >&2; exit 1; }
arch=$(dpkg --print-architecture)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
app=$work/deb/opt/hover share=$work/deb/usr/share
mkdir -p "$app/Fonts" "$app/Licenses" "$work/deb/usr/bin" "$work/deb/DEBIAN" "$share/applications" "$share/doc/hover"

install -m 755 "$built/Hover" "$built/HoverSandbox" "$app/"
# Swift's libraries beside the program. Not linked into it: Foundation then no longer turns an array into a property list, and
# the settings are not saved.
mkdir -p "$app/lib"
ldd "$built/Hover" "$built/HoverSandbox" | sed -n 's/.*=> \(.*\/swift\/linux\/[^ ]*\) .*/\1/p' | sort -u | xargs -I{} install -m 644 {} "$app/lib/"
[ -f "$app/lib/libFoundation.so" ] || { echo "Swift's libraries were not found" >&2; exit 1; }
patchelf --set-rpath '$ORIGIN/lib' "$app/Hover" "$app/HoverSandbox"
patchelf --set-rpath '$ORIGIN' "$app"/lib/*.so
strip --strip-unneeded "$app/Hover" "$app/HoverSandbox"
install -m 644 .linux-deps/bin-"$(uname -m)"/libonnxruntime.so "$app/"
cp -r Resources/SileroVAD.mlmodelc .linux-deps/Reading Resources/Acts Resources/Legal Resources/HoverIcon.png "$app/"
cp Resources/Fonts/*.ttf Resources/Linux/*.ttf "$app/Fonts/"
cp Resources/Fonts/OFL-* Resources/Linux/MIT-* "$app/Licenses/"
cp .linux-deps/bin-"$(uname -m)"/LICENSE "$app/Licenses/MIT-ONNXRuntime.txt"
cp .linux-deps/bin-"$(uname -m)"/ThirdPartyNotices.txt "$app/Licenses/ONNXRuntime-ThirdPartyNotices.txt"
sed -n '1,/\*\//p' Sources/Windows/HoverSandbox/quickjs/quickjs.h >"$app/Licenses/MIT-QuickJS.txt"
cp /usr/share/common-licenses/Apache-2.0 "$app/Licenses/Apache-2.0.txt"
cp /usr/share/swift/LICENSE.txt "$app/Licenses/Apache-2.0-Swift.txt"
echo 'Reading/ holds models of PaddleOCR (PP-OCRv5 and PP-OCRv6), Copyright PaddlePaddle Authors, under the Apache License 2.0.' >"$app/Licenses/PaddleOCR.txt"
cp LICENSE "$share/doc/hover/copyright"
for side in 48 64 128 256 512; do
    mkdir -p "$share/icons/hicolor/${side}x$side/apps"
    convert Resources/HoverIcon.png -resize ${side}x$side "$share/icons/hicolor/${side}x$side/apps/hover.png"
done
ln -s /opt/hover/Hover "$work/deb/usr/bin/hover"
cat >"$share/applications/hover.desktop" <<'D'
[Desktop Entry]
Type=Application
Name=Hover
Comment=Talk to your computer
Exec=/opt/hover/Hover --link %u
TryExec=/opt/hover/Hover
Icon=hover
Terminal=false
Categories=Utility;Accessibility;
MimeType=x-scheme-handler/hover;
StartupWMClass=Hover
SingleMainWindow=true
D
# What GNOME needs on Wayland. Each user turns it on, when Hover asks.
extension=$share/gnome-shell/extensions/hover@hcompany.ai
mkdir -p "$extension"
install -m 644 Sources/Linux/Gnome/* "$extension/"
find "$work/deb" -type d -exec chmod 755 {} +
find "$app" -type f ! -name Hover ! -name HoverSandbox -exec chmod 644 {} +

# What it needs of the system, as the libraries it was linked with say it.
mkdir -p "$work/debian"; printf 'Source: hover\n\nPackage: hover\nArchitecture: any\n' >"$work/debian/control"
needs=$(cd "$work" && dpkg-shlibdeps -O --ignore-missing-info -ldeb/opt/hover/lib deb/opt/hover/Hover deb/opt/hover/HoverSandbox 2>/dev/null | sed 's/^shlibs:Depends=//')
[ -n "$needs" ] || { echo "no dependencies found" >&2; exit 1; }
cat >"$work/deb/DEBIAN/control" <<C
Package: hover
Version: $version
Architecture: $arch
Maintainer: H Company <privacy@hcompany.ai>
Installed-Size: $(du -sk "$work/deb" | cut -f1)
Depends: $needs, at-spi2-core, xkb-data
Recommends: gnome-keyring | kwalletmanager, pulseaudio-utils
Section: utils
Priority: optional
Homepage: https://github.com/hcompai/hover
Description: Talk to your computer
 Hover listens, looks at the screen and does the clicking while you watch.
C
mkdir -p build/linux
dpkg-deb --build --root-owner-group -Zxz "$work/deb" "build/linux/hover_${version}_$arch.deb" >/dev/null
ls -la "$root/build/linux/hover_${version}_$arch.deb"
