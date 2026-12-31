#!/bin/sh
# Builds with the libraries of this machine: scripts/linux/build.sh [what `swift build` takes].
set -e
cd "$(dirname "$0")/../.."
all="x11 x11-xcb xext xtst xi xfixes xrandr xres xcomposite xkbcommon xkbcommon-x11 libpipewire-0.3 pangocairo fontconfig gdk-pixbuf-2.0 gio-unix-2.0 libcurl openssl libpulse libsecret-1 polyclipping"
HOVER_PKG_CFLAGS="$(pkg-config --cflags $all) $(pkg-config --cflags atspi-2)"
# Swift's linker knows its libraries by name only, and has the threads already.
HOVER_PKG_LIBS="$(pkg-config --libs $all | tr ' ' '\n' | grep -vx -- -pthread | tr '\n' ' ')"
export HOVER_PKG_CFLAGS HOVER_PKG_LIBS
exec swift build --scratch-path "${HOVER_BUILD:-.build}" "$@"
