# The DMG window's background: drag Hover into Applications, and how to open it the first time.
# Drawn at 2x (1320 x 840) for a 660 x 420 window; H charter: warm ground, Ink words, one Iris arrow.
import sys
from PIL import Image, ImageDraw, ImageFont

out, font_path = sys.argv[1], sys.argv[2]
S = 2
W, H = 660 * S, 420 * S
img = Image.new("RGB", (W, H), (231, 230, 226))
d = ImageDraw.Draw(img)


def font(size, weight=500):
    f = ImageFont.truetype(font_path, size * S)
    try:
        f.set_variation_by_axes([weight])
    except Exception:
        pass
    return f


ink, soft, faint, iris = (10, 10, 10), (85, 85, 79), (138, 138, 132), (67, 6, 147)


def center(text, y, f, fill):
    w = d.textlength(text, font=f)
    d.text(((W - w) / 2, y), text, font=f, fill=fill)


center("Drag Hover into Applications", 44 * S, font(19, 600), ink)
center("Then open it from Applications or Spotlight.", 74 * S, font(13, 450), soft)
# Arrow between the two icons (icons at x = 180 and 480, y = 210 in window points).
y = 210 * S
d.line([(262 * S, y), (392 * S, y)], fill=iris, width=3 * S)
d.polygon([(400 * S, y), (388 * S, y - 7 * S), (388 * S, y + 7 * S)], fill=iris)
center("First launch: if macOS says it cannot check the app,", 330 * S, font(12, 450), faint)
center("open System Settings > Privacy & Security and click Open Anyway.", 348 * S, font(12, 450), faint)
img.save(out, dpi=(144, 144))
