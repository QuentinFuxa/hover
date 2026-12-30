// Pictures: files and the screen. The words in them are read in reading.cpp.
#include "gnome.h"

#include <X11/extensions/Xcomposite.h>
#include <X11/extensions/Xfixes.h>
#include <cld2/public/compact_lang_det.h>
#include <gdk-pixbuf/gdk-pixbuf.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <set>

#include "image.h"
#include "words.h"

using namespace x;

static const int most_side = 20000;
static const int64_t most_pixels = 200000000;

void hv_image_free(void *data) { free(data); }

// MARK: files

bool hv_image_decode(const uint8_t *data, int32_t size, int32_t side, uint8_t **pixels, int32_t *width, int32_t *height) {
  *pixels = nullptr;
  if (!data || size <= 0) return false;
  struct Wanted {
    int side;
    bool refused = false;
  } wanted{side};
  auto loader = gdk_pixbuf_loader_new();
  // Before anything is unpacked: a small file can hold an endless picture.
  g_signal_connect(loader, "size-prepared", G_CALLBACK(+[](GdkPixbufLoader *l, int w, int h, gpointer p) {
                     auto want = (Wanted *)p;
                     if (w <= 0 || h <= 0 || w > most_side || h > most_side || (int64_t)w * h > most_pixels) {
                       want->refused = true;
                       gdk_pixbuf_loader_set_size(l, 1, 1);
                     } else if (want->side > 0 && want->side < std::max(w, h)) {
                       double k = (double)want->side / std::max(w, h);
                       gdk_pixbuf_loader_set_size(l, std::max(1, (int)std::lround(w * k)), std::max(1, (int)std::lround(h * k)));
                     }
                   }),
                   &wanted);
  bool ok = gdk_pixbuf_loader_write(loader, data, (gsize)size, nullptr);
  ok = gdk_pixbuf_loader_close(loader, nullptr) && ok;
  auto made = ok && !wanted.refused ? gdk_pixbuf_loader_get_pixbuf(loader) : nullptr;
  if (made) {
    int w = gdk_pixbuf_get_width(made), h = gdk_pixbuf_get_height(made), row = gdk_pixbuf_get_rowstride(made), n = gdk_pixbuf_get_n_channels(made);
    auto from = gdk_pixbuf_read_pixels(made);
    auto out = (uint8_t *)malloc((size_t)w * h * 4);
    if (out) {
      for (int y = 0; y < h; y++) {
        const uint8_t *s = from + (size_t)y * row;
        uint8_t *d = out + (size_t)y * w * 4;
        for (int x = 0; x < w; x++, s += n, d += 4) {
          unsigned a = n == 4 ? s[3] : 255;
          d[0] = (uint8_t)((s[2] * a + 127) / 255), d[1] = (uint8_t)((s[1] * a + 127) / 255), d[2] = (uint8_t)((s[0] * a + 127) / 255), d[3] = (uint8_t)a;
        }
      }
      *pixels = out, *width = w, *height = h;
    }
  }
  g_object_unref(loader);
  return *pixels != nullptr;
}

bool hv_image_encode(const uint8_t *pixels, int32_t width, int32_t height, int32_t format, float quality, uint8_t **data, int32_t *size) {
  *data = nullptr;
  if (width <= 0 || height <= 0 || format < 0 || format > 2) return false;
  int n = format == 0 ? 3 : 4;
  std::vector<uint8_t> flat((size_t)width * height * n);
  const uint8_t *s = pixels;
  for (uint8_t *d = flat.data(), *end = d + flat.size(); d < end; s += 4, d += n) {
    unsigned a = s[3];
    if (n == 3 || a == 255 || a == 0) {
      d[0] = s[2], d[1] = s[1], d[2] = s[0];
    } else {
      for (int i = 0; i < 3; i++) d[i] = (uint8_t)std::min(255u, (s[2 - i] * 255u + a / 2) / a);
    }
    if (n == 4) d[3] = (uint8_t)a;
  }
  auto image = gdk_pixbuf_new_from_data(flat.data(), GDK_COLORSPACE_RGB, n == 4, 8, width, height, width * n, nullptr, nullptr);
  if (!image) return false;
  gchar *out = nullptr;
  gsize length = 0;
  char q[8];
  snprintf(q, sizeof q, "%d", std::clamp((int)std::lround(quality * 100), 1, 100));
  bool ok = format == 0 ? gdk_pixbuf_save_to_buffer(image, &out, &length, "jpeg", nullptr, "quality", q, nullptr)
                        : gdk_pixbuf_save_to_buffer(image, &out, &length, format == 1 ? "png" : "tiff", nullptr, format == 1 ? "compression" : nullptr, "3", nullptr);
  g_object_unref(image);
  if (!ok) return false;
  *data = (uint8_t *)malloc(length);
  if (*data) memcpy(*data, out, length);
  *size = (int32_t)length;
  g_free(out);
  return *data != nullptr;
}

// MARK: the screen

/// 32 bits a pixel, blue first, as every server of today gives them.
static bool usual(XImage *i) { return i && i->bits_per_pixel == 32 && i->byte_order == LSBFirst && i->red_mask == 0xFF0000 && i->blue_mask == 0xFF; }
static XImage *grab(Display *d, Drawable from, int x, int y, int w, int h) {
  auto i = XGetImage(d, from, x, y, (unsigned)w, (unsigned)h, AllPlanes, ZPixmap);
  // The picture of a window has no colours of its own to tell.
  if (i && !i->red_mask) i->red_mask = 0xFF0000, i->green_mask = 0xFF00, i->blue_mask = 0xFF;
  if (i && !usual(i)) {
    XDestroyImage(i);
    return nullptr;
  }
  return i;
}
/// Without a compositor nothing keeps the picture of a window that is covered, unless it is asked.
static void keep_pictures(Link &l) {
  static bool asked;
  if (asked) return;
  asked = true;
  int e, r, major = 0, minor = 4;
  if (!XCompositeQueryExtension(l.d, &e, &r) || !XCompositeQueryVersion(l.d, &major, &minor)) return;
  char name[32];
  snprintf(name, sizeof name, "_NET_WM_CM_S%d", DefaultScreen(l.d));
  if (XGetSelectionOwner(l.d, atom(l.d, name)) == None) XCompositeRedirectSubwindows(l.d, l.root, CompositeRedirectAutomatic);
  XSync(l.d, False);
}
static bool picture_of(Link &l, Window top, Box part, uint8_t *to, int row, bool mix) {
  XWindowAttributes a;
  if (!XGetWindowAttributes(l.d, top, &a) || a.map_state != IsViewable) return false;
  int border = a.border_width;
  Box whole{a.x, a.y, a.width + 2 * border, a.height + 2 * border}, cut = part.cut(whole);
  if (cut.empty()) return true;
  Pixmap p = XCompositeNameWindowPixmap(l.d, top);
  auto i = grab(l.d, p, cut.x - whole.x, cut.y - whole.y, cut.w, cut.h);
  XFreePixmap(l.d, p);
  if (!i) return false;
  bool clear = a.depth == 32;
  for (int y = 0; y < cut.h; y++) {
    auto s = (const uint8_t *)i->data + (size_t)y * i->bytes_per_line;
    auto d = to + (size_t)(cut.y - part.y + y) * row + (size_t)(cut.x - part.x) * 4;
    if (!clear || !mix) {
      memcpy(d, s, (size_t)cut.w * 4);
      if (!clear) for (int x = 0; x < cut.w; x++) d[x * 4 + 3] = 255;
      continue;
    }
    for (int x = 0; x < cut.w; x++, s += 4, d += 4)
      for (int k = 0; k < 3; k++) d[k] = (uint8_t)std::min(255, s[k] + d[k] * (255 - s[3]) / 255);
  }
  XDestroyImage(i);
  return true;
}

bool hv_capture_desktop(HVRect part, int32_t width, int32_t height, bool pointer, const HVRect *masked, int32_t count, uint8_t *pixels) {
  if (part.width <= 0 || part.height <= 0 || width <= 0 || height <= 0 || hv_locked()) return false;
  if (gnome::on()) {
    std::vector<Box> hide;
    for (int i = 0; i < count; i++) hide.push_back({masked[i].x, masked[i].y, masked[i].width, masked[i].height});
    return gnome::capture({part.x, part.y, part.width, part.height}, width, height, pointer, hide, pixels);
  }
  auto &l = pictures();
  std::lock_guard g(l.lock);
  if (!l.d) return false;
  keep_pictures(l);
  Box all{0, 0, DisplayWidth(l.d, DefaultScreen(l.d)), DisplayHeight(l.d, DefaultScreen(l.d))};
  XWindowAttributes root;
  // As large as it is now, not when the connection was opened.
  if (XGetWindowAttributes(l.d, l.root, &root)) all.w = root.width, all.h = root.height;
  Box want{part.x, part.y, part.width, part.height}, there = want.cut(all);
  if (there.empty()) return false;
  int row = part.width * 4;
  std::vector<uint8_t> own((size_t)row * part.height);
  auto at = [&](int x, int y) { return own.data() + (size_t)(y - part.y) * row + (size_t)(x - part.x) * 4; };
  auto hidden = own_boxes();
  auto i = grab(l.d, l.root, there.x, there.y, there.w, there.h);
  if (!i) return false;
  for (int y = 0; y < there.h; y++) memcpy(at(there.x, there.y + y), i->data + (size_t)y * i->bytes_per_line, (size_t)there.w * 4);
  XDestroyImage(i);
  // Hover does not see itself: where it is, what is behind is painted again, the lowest window first.
  Box over;
  for (auto &b : hidden) over = over.with(b.cut(there));
  if (!over.empty()) {
    for (int y = 0; y < over.h; y++) memset(at(over.x, over.y + y), 64, (size_t)over.w * 4);
    auto wallpaper = longs(l.d, l.root, "_XROOTPMAP_ID", XA_PIXMAP);
    if (!wallpaper.empty() && wallpaper[0]) {
      if (auto w = grab(l.d, (Pixmap)wallpaper[0], over.x, over.y, over.w, over.h)) {
        for (int y = 0; y < over.h; y++) memcpy(at(over.x, over.y + y), w->data + (size_t)y * w->bytes_per_line, (size_t)over.w * 4);
        XDestroyImage(w);
      }
    }
    auto windows = shown(l.d, l.root, false);
    std::set<Window> done;
    for (auto w = windows.rbegin(); w != windows.rend(); ++w)
      if (!x::own(w->info.id) && done.insert(w->top).second) picture_of(l, w->top, over, at(over.x, over.y), row, true);
  }
  for (int k = 0; k < count; k++) {
    Box m = Box{masked[k].x, masked[k].y, masked[k].width, masked[k].height}.cut(there);
    for (int y = 0; y < m.h && !m.empty(); y++) memset(at(m.x, m.y + y), 64, (size_t)m.w * 4);
  }
  if (pointer) {
    if (auto c = XFixesGetCursorImage(l.d)) {
      for (int y = 0; y < c->height; y++)
        for (int x = 0; x < c->width; x++) {
          int px = c->x - c->xhot + x, py = c->y - c->yhot + y;
          if (px < there.x || py < there.y || px >= there.x + there.w || py >= there.y + there.h) continue;
          auto v = (uint32_t)c->pixels[y * c->width + x];
          auto d = at(px, py);
          for (int k = 0; k < 3; k++) d[k] = (uint8_t)std::min(255u, (v >> 8 * k & 255) + d[k] * (255 - (v >> 24)) / 255);
        }
      XFree(c);
    }
  }
  for (size_t k = 3; k < own.size(); k += 4) own[k] = 255;
  hv_image_scale(own.data(), part.width, part.height, row, pixels, width, height, width * 4);
  return true;
}

bool hv_capture_window(int64_t window, HVRect frame, uint8_t *pixels) {
  if (frame.width <= 0 || frame.height <= 0 || frame.width > 32000 || frame.height > 32000 || hv_locked()) return false;
  if (gnome::on()) {
    auto p = gnome::picture((uint32_t)window, {frame.x, frame.y, frame.width, frame.height});
    if (p.at.empty()) return false;
    memset(pixels, 0, (size_t)frame.width * frame.height * 4);
    gnome::lay(p, pixels, {frame.x, frame.y, frame.width, frame.height}, 1, false);
    bool any = false;
    for (size_t i = 0, n = (size_t)frame.width * frame.height * 4; i < n; i += 4) any |= pixels[i] | pixels[i + 1] | pixels[i + 2], pixels[i + 3] = 255;
    return any;
  }
  auto &l = pictures();
  std::lock_guard g(l.lock);
  if (!l.d) return false;
  keep_pictures(l);
  for (auto &w : shown(l.d, l.root, false)) {
    if (w.info.id != (uint32_t)window) continue;
    size_t size = (size_t)frame.width * frame.height * 4;
    memset(pixels, 0, size);
    if (!picture_of(l, w.top, {frame.x, frame.y, frame.width, frame.height}, pixels, frame.width * 4, false)) return false;
    bool any = false;
    for (size_t i = 0; i < size; i += 4) any |= pixels[i] | pixels[i + 1] | pixels[i + 2], pixels[i + 3] = 255;
    return any;
  }
  return false;
}

// MARK: languages

static std::string plain(const uint16_t *s) {
  std::string out;
  gchar *made = g_utf16_to_utf8(s, -1, nullptr, nullptr, nullptr);
  if (made) out = made;
  g_free(made);
  return out;
}
uint16_t *hv_languages(const uint16_t *text) {
  auto words = plain(text);
  std::string out;
  CLD2::Language three[3];
  int percent[3], bytes = 0;
  bool sure = false;
  CLD2::DetectLanguageSummary(words.data(), (int)words.size(), true, three, percent, &bytes, &sure);
  for (int i = 0; i < 3; i++)
    if (three[i] != CLD2::UNKNOWN_LANGUAGE && percent[i] > 0) out += std::string(CLD2::LanguageCode(three[i])) + "\n";
  auto wide = g_utf8_to_utf16(out.c_str(), -1, nullptr, nullptr, nullptr);
  auto size = (out.size() + 1) * 2;
  auto made = (uint16_t *)malloc(size);
  if (made) memcpy(made, wide, size);
  g_free(wide);
  return made;
}
