# Building CHoverWin on Linux

Plain C11 (`-std=c11`), every `.c` file of this folder; headers in `include/` (shared with Windows, module `CHoverWin`). Built and
tested on Ubuntu 24.04 with gcc 13 and Swift's clang, `-Wall -Wextra` without a warning.

## Packages (apt)

Build: `libcurl4-openssl-dev libjpeg-turbo8-dev libpng-dev libwebp-dev libx11-dev libxfixes-dev libxcomposite-dev libfreetype-dev
libfontconfig-dev libtesseract-dev`

Run: `tesseract-ocr-eng` (plus `tesseract-ocr-fra`, `-deu`… for other OCR languages), a sans-serif font (`fonts-dejavu-core`),
and an X server with XFixes and Composite (Xvfb has both).

Tests only: `xvfb xclip python3`.

## Flags

- C flags: `-I/usr/include/freetype2` (FreeType's headers need it); nothing else. The sources define `_GNU_SOURCE` themselves where
  they need it.
- Link: `-lcurl -ljpeg -lpng16 -lwebp -lX11 -lXfixes -lXcomposite -lfreetype -lfontconfig -ltesseract -lpthread -lm`
- pkg-config, equivalently: `libcurl libjpeg libpng libwebp x11 xfixes xcomposite freetype2 fontconfig tesseract`

In Package.swift, for example:

```swift
.target(
    name: "CHoverWin", path: "Sources/Linux/CHoverWin", exclude: ["test", "BUILD.md", "NOTES.md"],
    cSettings: [.unsafeFlags(["-std=c11", "-I/usr/include/freetype2"])],
    linkerSettings: ["curl", "jpeg", "png16", "webp", "X11", "Xfixes", "Xcomposite", "freetype", "fontconfig", "tesseract", "pthread", "m"]
        .map { .linkedLibrary($0) })
```

## Tests

`cd test && make && ./run.sh` (or `make check`); `make CC=clang` for clang. They build with `-fsanitize=address,undefined`, start
Xvfb on `:62` when it is not running (`DISPLAY_TEST` picks another), and need network for nothing.
