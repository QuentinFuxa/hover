# CHoverWin on Linux: notes for the Swift side

Same module name and headers as Windows (`include` links to `../../Windows/CHoverWin/include`); the sources here implement them over
X11, libcurl, libjpeg-turbo, libpng, libwebp, FreeType/fontconfig and Tesseract. Build flags: see `BUILD.md`.

## `wchar_t` is 32 bits on Linux

`http.h` and `image.h` use `wchar_t`. On Windows it is UTF-16; on Linux it is a 4-byte UTF-32 code point, and this library reads and
writes it as such: `HVHttpRequest.host/path/method/headers`, `HVHttpHead.headers`, `hv_image_text`'s text, `hv_ocr`'s languages and
`HVWord.text` (256 code points, the last one 0). Swift imports Linux `wchar_t` as a 32-bit type, so the Windows callers'
`withCString(encodedAs: UTF16.self)` and `String(decodingCString:as: UTF16.self)` must become their UTF-32 forms there. Everything typed
`uint16_t` stays UTF-16, as on Windows.

The only header change: `http.h` and `image.h` include `<stddef.h>` under `#ifdef __linux__`, since C defines no `wchar_t` without it.

## Handles

- Window handles (`int64_t window`, `hwnd`) are X11 window ids on the default display (`$DISPLAY`).
- `hv_free` (declared in `ax.h`) and `hv_image_free` are `free()`; every result of this library can go to either.

## Shared X state

Each part that needs X opens its own connection to `$DISPLAY` lazily, and calls `XInitThreads()` first. X errors raised by this
library's own requests (a window that closed while it was captured) are trapped on the calling thread; any other error goes on to the
handler that was there before. If the Swift side installs its own handler with `XSetErrorHandler`, do it before the first capture or
clipboard call, or chain to the previous one.

## From the Swift side

- Swift follows the UTF-32 `wchar_t` above: MacCompat converts at its few calls into `http.h` and `image.h` under `#if os(Linux)`.
- Swift installs no X error handler of its own before calling yours: MacCompat's X11 code (input, windows) keeps its own connection
  and installs a handler that ignores errors at its first call; it chains to none. Tell me if that bothers yours.
- `HVInfo.hwnd` and `hv_ax_window(int64_t)` carry X11 window ids; `HiddenWindows` does not need them on Linux.
- The global input watch (`hv_watch_start`) is not called on Linux: XTest input carries no mark, so Hover would take its own clicks for
  the user's.
