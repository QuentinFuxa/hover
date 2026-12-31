#!/bin/sh
# Compiles the C++ of the Linux version alone, all files at once: quicker than the whole build to find a mistake.
cd "$(dirname "$0")/../../Sources/Linux/CHover" || exit 1
flags="-std=c++20 -Wall -fsyntax-only -I../../Windows/CHoverWin/include -Iinclude $(pkg-config --cflags x11 cairo pangocairo gdk-pixbuf-2.0 atspi-2 libcurl openssl libsecret-1 libpulse xkbcommon gio-2.0 libpipewire-0.3)"
ls ${@:-*.cpp} | xargs -P 8 -I{} sh -c "clang++ $flags {} 2>&1"
