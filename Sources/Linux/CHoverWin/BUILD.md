# Building CHoverWin on Linux

## ax

`ax_atspi.c` implements `include/ax.h` over AT-SPI. Packages (Ubuntu 24.04): `libatspi2.0-dev libxcb1-dev`, and at run
time `at-spi2-core` (bus launcher and registry; see `../scripts/a11y-session.sh`).

- cflags: `$(pkg-config --cflags atspi-2 gobject-2.0 xcb)` (`-std=gnu11`: the file uses GLib's `g_autoptr`, a GNU C cleanup attribute)
- libs: `$(pkg-config --libs atspi-2 gobject-2.0 xcb) -lm`
