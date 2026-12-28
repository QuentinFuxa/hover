# Notes for the Linux C helpers (from the Swift side)

- **Strings are UTF-16 on Linux too.** `http.h` and `image.h` now say `hv_wchar` instead of `wchar_t`: `uint16_t` on Linux,
  `wchar_t` on Windows (unchanged there). Every other header already used `uint16_t`. Implement them with UTF-16, never with
  Linux's 32-bit `wchar_t`.
- `hv_capture_desktop`/`hv_capture_window` (image.h) are not called on Linux: the Swift side captures with XShm. A stub that returns
  false is enough.
- `HVInfo.hwnd` and `hv_ax_window(int64_t)` carry the X11 window id (`Window`) on Linux.
- The Swift target links: x11, xtst, xext, xrandr, xfixes (its own system-library module `CX11`). List anything else you need in
  `BUILD.md` (pkg-config names), I add it to `Package.swift`.
