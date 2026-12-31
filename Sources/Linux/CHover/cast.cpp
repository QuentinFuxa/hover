// The screen of GNOME on Wayland. Its own recorder sends a picture each time something changes, by PipeWire, as long as Hover looks; GNOME shows
// that the screen is shared. What is under Hover's windows is painted again from the windows below, as on X11.
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <pipewire/pipewire.h>
#include <spa/buffer/meta.h>
#include <spa/param/video/format-utils.h>

#include <algorithm>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <map>
#include <memory>
#include <thread>

#include "gnome.h"
#include "image.h"

using x::Box;

namespace {
const char *service = "org.gnome.Mutter.ScreenCast", *session_type = "org.gnome.Mutter.ScreenCast.Session", *stream_type = "org.gnome.Mutter.ScreenCast.Stream";
double seconds() { return (double)g_get_monotonic_time() / 1e6; }

struct Frame {
  int w = 0, h = 0;
  std::vector<uint8_t> pixels;
};
struct Arrow {
  bool there = false;
  int x = 0, y = 0, w = 0, h = 0;
  std::vector<uint8_t> pixels;
};

/// The recording of one display.
class Cast {
 public:
  std::string connector;
  double used = 0;

  static std::shared_ptr<Cast> make(const std::string &connector) {
    auto c = std::make_shared<Cast>();
    c->connector = connector;
    return c->start() ? c : nullptr;
  }
  ~Cast() { stop(); }

  std::shared_ptr<const Frame> frame() {
    std::unique_lock g(lock_);
    came_.wait_for(g, std::chrono::seconds(3), [&] { return frame_ || over_; });
    return over_ ? nullptr : frame_;
  }
  Arrow arrow() {
    std::lock_guard g(lock_);
    return arrow_;
  }
  /// GNOME has ended it: the person pressed "stop sharing", or the display is gone.
  bool over() {
    std::lock_guard g(lock_);
    return over_;
  }

 private:
  std::mutex lock_;
  std::condition_variable came_;
  std::shared_ptr<const Frame> frame_;
  Arrow arrow_;
  bool over_ = false;
  uint32_t node_ = 0;
  std::string session_;
  guint added_ = 0, closed_ = 0;
  pw_thread_loop *loop_ = nullptr;
  pw_context *context_ = nullptr;
  pw_core *core_ = nullptr;
  pw_stream *stream_ = nullptr;
  spa_hook hook_{};
  int w_ = 0, h_ = 0;

  static GVariant *call(const std::string &at, const char *type, const char *method, GVariant *given, const char *answer) {
    return g_dbus_connection_call_sync(gnome::bus(), service, at.c_str(), type, method, given, answer ? G_VARIANT_TYPE(answer) : nullptr, G_DBUS_CALL_FLAGS_NONE, 3000,
                                       nullptr, nullptr);
  }
  static std::string made(GVariant *v) {
    std::string out;
    if (!v) return out;
    const char *s;
    g_variant_get(v, "(&o)", &s);
    out = s;
    g_variant_unref(v);
    return out;
  }

  bool start() {
    static std::once_flag once;
    std::call_once(once, [] { pw_init(nullptr, nullptr); });
    GVariantBuilder none;
    g_variant_builder_init(&none, G_VARIANT_TYPE("a{sv}"));
    session_ = made(call("/org/gnome/Mutter/ScreenCast", service, "CreateSession", g_variant_new("(a{sv})", &none), "(o)"));
    if (session_.empty()) return false;
    GVariantBuilder how;
    g_variant_builder_init(&how, G_VARIANT_TYPE("a{sv}"));
    // The arrow comes beside the picture: it is drawn only when asked.
    g_variant_builder_add(&how, "{sv}", "cursor-mode", g_variant_new_uint32(2));
    auto at = made(call(session_, session_type, "RecordMonitor", g_variant_new("(sa{sv})", connector.c_str(), &how), "(o)"));
    if (at.empty()) return false;
    struct Ask {
      Cast *me;
      const char *at;
    } ask{this, at.c_str()};
    gnome::later([](void *p) {
      auto a = (Ask *)p;
      a->me->added_ = g_dbus_connection_signal_subscribe(gnome::bus(), service, stream_type, "PipeWireStreamAdded", a->at, nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
                                                         [](GDBusConnection *, const gchar *, const gchar *, const gchar *, const gchar *, GVariant *v, gpointer p) {
                                                           auto me = (Cast *)p;
                                                           std::lock_guard g(me->lock_);
                                                           g_variant_get(v, "(u)", &me->node_);
                                                           me->came_.notify_all();
                                                         }, a->me, nullptr);
      a->me->closed_ = g_dbus_connection_signal_subscribe(gnome::bus(), service, session_type, "Closed", a->me->session_.c_str(), nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
                                                          [](GDBusConnection *, const gchar *, const gchar *, const gchar *, const gchar *, GVariant *, gpointer p) {
                                                            auto me = (Cast *)p;
                                                            std::lock_guard g(me->lock_);
                                                            me->over_ = true;
                                                            me->came_.notify_all();
                                                          }, a->me, nullptr);
    }, &ask);
    if (auto r = call(session_, session_type, "Start", nullptr, nullptr)) g_variant_unref(r);
    else return false;
    {
      std::unique_lock g(lock_);
      if (!came_.wait_for(g, std::chrono::seconds(3), [&] { return node_ || over_; }) || over_) return false;
    }
    return listen();
  }

  bool listen() {
    loop_ = pw_thread_loop_new("hover.screen", nullptr);
    if (!loop_) return false;
    context_ = pw_context_new(pw_thread_loop_get_loop(loop_), nullptr, 0);
    if (!context_ || pw_thread_loop_start(loop_) < 0) return false;
    pw_thread_loop_lock(loop_);
    core_ = pw_context_connect(context_, nullptr, 0);
    bool ok = core_;
    if (core_) {
      stream_ = pw_stream_new(core_, "Hover", pw_properties_new(PW_KEY_MEDIA_TYPE, "Video", PW_KEY_MEDIA_CATEGORY, "Capture", PW_KEY_MEDIA_ROLE, "Screen", nullptr));
      static const pw_stream_events events = [] {
        pw_stream_events e{};
        e.version = PW_VERSION_STREAM_EVENTS;
        e.param_changed = [](void *p, uint32_t id, const spa_pod *what) { ((Cast *)p)->agreed(id, what); };
        e.process = [](void *p) { ((Cast *)p)->take(); };
        return e;
      }();
      pw_stream_add_listener(stream_, &hook_, &events, this);
      uint8_t room[1024];
      spa_pod_builder b = SPA_POD_BUILDER_INIT(room, sizeof room);
      spa_rectangle size{1920, 1080}, least{1, 1}, most{16384, 16384};
      spa_fraction any{0, 1}, rate{30, 1}, slow{0, 1}, fast{30, 1};
      const spa_pod *params[] = {(const spa_pod *)spa_pod_builder_add_object(
          &b, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat, SPA_FORMAT_mediaType, SPA_POD_Id(SPA_MEDIA_TYPE_video), SPA_FORMAT_mediaSubtype,
          SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw), SPA_FORMAT_VIDEO_format, SPA_POD_CHOICE_ENUM_Id(3, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRA),
          SPA_FORMAT_VIDEO_size, SPA_POD_CHOICE_RANGE_Rectangle(&size, &least, &most), SPA_FORMAT_VIDEO_framerate, SPA_POD_Fraction(&any),
          SPA_FORMAT_VIDEO_maxFramerate, SPA_POD_CHOICE_RANGE_Fraction(&rate, &slow, &fast))};
      ok = pw_stream_connect(stream_, PW_DIRECTION_INPUT, node_, (pw_stream_flags)(PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS), params, 1) >= 0;
    }
    pw_thread_loop_unlock(loop_);
    return ok;
  }

  void agreed(uint32_t id, const spa_pod *what) {
    if (id != SPA_PARAM_Format || !what) return;
    spa_video_info_raw info{};
    if (spa_format_video_raw_parse(what, &info) < 0) return;
    w_ = (int)info.size.width, h_ = (int)info.size.height;
    uint8_t room[1024];
    spa_pod_builder b = SPA_POD_BUILDER_INIT(room, sizeof room);
    auto arrow = [](int side) { return (int)(sizeof(spa_meta_cursor) + sizeof(spa_meta_bitmap)) + side * side * 4; };
    const spa_pod *params[] = {
        // In memory this program can read, not on the graphics card.
        (const spa_pod *)spa_pod_builder_add_object(&b, SPA_TYPE_OBJECT_ParamBuffers, SPA_PARAM_Buffers, SPA_PARAM_BUFFERS_buffers,
                                                    SPA_POD_CHOICE_RANGE_Int(4, 2, 8), SPA_PARAM_BUFFERS_dataType,
                                                    SPA_POD_CHOICE_FLAGS_Int((1 << SPA_DATA_MemFd) | (1 << SPA_DATA_MemPtr))),
        (const spa_pod *)spa_pod_builder_add_object(&b, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta, SPA_PARAM_META_type, SPA_POD_Id(SPA_META_Header),
                                                    SPA_PARAM_META_size, SPA_POD_Int(sizeof(spa_meta_header))),
        (const spa_pod *)spa_pod_builder_add_object(&b, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta, SPA_PARAM_META_type, SPA_POD_Id(SPA_META_Cursor),
                                                    SPA_PARAM_META_size, SPA_POD_CHOICE_RANGE_Int(arrow(64), arrow(1), arrow(384)))};
    pw_stream_update_params(stream_, params, 3);
  }

  void take() {
    pw_buffer *last = nullptr;
    // Each may bring the arrow; only the last brings the picture.
    while (auto b = pw_stream_dequeue_buffer(stream_)) {
      cursor(b->buffer);
      if (usable(b->buffer)) {
        if (last) pw_stream_queue_buffer(stream_, last);
        last = b;
      } else {
        pw_stream_queue_buffer(stream_, b);
      }
    }
    if (!last) return;
    auto &d = last->buffer->datas[0];
    auto f = std::make_shared<Frame>();
    f->w = w_, f->h = h_;
    f->pixels.resize((size_t)w_ * h_ * 4);
    auto from = (const uint8_t *)d.data + d.chunk->offset;
    for (int y = 0; y < h_; y++) memcpy(f->pixels.data() + (size_t)y * w_ * 4, from + (size_t)y * d.chunk->stride, (size_t)w_ * 4);
    pw_stream_queue_buffer(stream_, last);
    std::lock_guard g(lock_);
    frame_ = f;
    came_.notify_all();
  }
  bool usable(spa_buffer *b) {
    auto &d = b->datas[0];
    if (b->n_datas < 1 || !d.data || !d.chunk || d.chunk->flags & SPA_CHUNK_FLAG_CORRUPTED || d.chunk->stride < w_ * 4 || w_ <= 0) return false;
    if (d.chunk->size == 0 || (uint64_t)d.chunk->offset + (uint64_t)d.chunk->stride * h_ > d.maxsize) return false;
    auto head = (spa_meta_header *)spa_buffer_find_meta_data(b, SPA_META_Header, sizeof(spa_meta_header));
    return !head || !(head->flags & SPA_META_HEADER_FLAG_CORRUPTED);
  }
  void cursor(spa_buffer *b) {
    auto meta = spa_buffer_find_meta(b, SPA_META_Cursor);
    if (!meta || meta->size < sizeof(spa_meta_cursor)) return;
    auto c = (const spa_meta_cursor *)meta->data;
    std::lock_guard g(lock_);
    arrow_.there = c->id != 0;
    if (!c->id) return;
    arrow_.x = c->position.x - c->hotspot.x, arrow_.y = c->position.y - c->hotspot.y;
    if (c->bitmap_offset < sizeof *c || c->bitmap_offset + sizeof(spa_meta_bitmap) > meta->size) return;
    auto m = SPA_PTROFF(c, c->bitmap_offset, const spa_meta_bitmap);
    int w = (int)m->size.width, h = (int)m->size.height;
    if (w <= 0 || h <= 0 || w > 1024 || h > 1024 || m->stride < w * 4 || (uint64_t)c->bitmap_offset + m->offset + (uint64_t)m->stride * h > meta->size) return;
    arrow_.w = w, arrow_.h = h;
    arrow_.pixels.resize((size_t)w * h * 4);
    bool red = m->format == SPA_VIDEO_FORMAT_RGBA;
    for (int y = 0; y < h; y++) {
      auto s = SPA_PTROFF(m, m->offset + (size_t)y * m->stride, const uint8_t);
      auto d = arrow_.pixels.data() + (size_t)y * w * 4;
      for (int x = 0; x < w * 4; x += 4) d[x] = s[x + (red ? 2 : 0)], d[x + 1] = s[x + 1], d[x + 2] = s[x + (red ? 0 : 2)], d[x + 3] = s[x + 3];
    }
  }

  void stop() {
    if (added_ || closed_)
      gnome::later([](void *p) {
        auto me = (Cast *)p;
        if (me->added_) g_dbus_connection_signal_unsubscribe(gnome::bus(), me->added_);
        if (me->closed_) g_dbus_connection_signal_unsubscribe(gnome::bus(), me->closed_);
      }, this);
    if (loop_) {
      pw_thread_loop_lock(loop_);
      if (stream_) pw_stream_destroy(stream_);
      if (core_) pw_core_disconnect(core_);
      pw_thread_loop_unlock(loop_);
      pw_thread_loop_stop(loop_);
      if (context_) pw_context_destroy(context_);
      pw_thread_loop_destroy(loop_);
    }
    if (!session_.empty() && !over_)
      if (auto r = call(session_, session_type, "Stop", nullptr, nullptr)) g_variant_unref(r);
  }
};

std::mutex casts_lock;
std::map<std::string, std::shared_ptr<Cast>> casts;
double refused = -100;

std::shared_ptr<Cast> cast_of(const std::string &connector) {
  std::lock_guard g(casts_lock);
  static bool watched = false;
  if (!watched) {
    watched = true;
    // The screen is no longer shared soon after Hover stops looking.
    std::thread([] {
      while (true) {
        g_usleep(1000000);
        std::vector<std::shared_ptr<Cast>> done;
        std::lock_guard g(casts_lock);
        for (auto i = casts.begin(); i != casts.end();) {
          if (seconds() - i->second->used > 5) done.push_back(i->second), i = casts.erase(i);
          else ++i;
        }
      }
    }).detach();
  }
  auto &c = casts[connector];
  if (c && c->over()) c = nullptr, refused = seconds();
  // "Stop sharing" is for the task under way, not for a second only.
  if (!c && seconds() - refused > 15) c = Cast::make(connector);
  if (!c) return casts.erase(connector), nullptr;
  c->used = seconds();
  return c;
}

// MARK: what is under Hover

/// The wallpaper at the size of a display, as GNOME fills it. Null when it cannot be read.
std::shared_ptr<const Frame> wallpaper(int w, int h) {
  static std::mutex m;
  static std::string last;
  static std::shared_ptr<const Frame> kept;
  static double at = -100;
  std::lock_guard g(m);
  if (kept && seconds() - at < 10 && kept->w == w && kept->h == h) return kept;
  at = seconds();
  auto source = g_settings_schema_source_get_default();
  auto schema = source ? g_settings_schema_source_lookup(source, "org.gnome.desktop.background", TRUE) : nullptr;
  if (!schema) return nullptr;
  auto s = g_settings_new("org.gnome.desktop.background");
  auto uri = g_settings_get_string(s, hv_dark() && g_settings_schema_has_key(schema, "picture-uri-dark") ? "picture-uri-dark" : "picture-uri");
  auto how = g_settings_get_string(s, "picture-options"), colour = g_settings_get_string(s, "primary-color");
  auto key = std::string(uri) + "|" + how + "|" + colour + "|" + std::to_string(w) + "x" + std::to_string(h);
  if (key != last || !kept) {
    last = key;
    auto f = std::make_shared<Frame>();
    f->w = w, f->h = h, f->pixels.resize((size_t)w * h * 4);
    unsigned rgb = colour[0] == '#' && strlen(colour) == 7 ? (unsigned)strtoul(colour + 1, nullptr, 16) : 0x404040;
    for (size_t i = 0; i < f->pixels.size(); i += 4) f->pixels[i] = rgb & 255, f->pixels[i + 1] = rgb >> 8 & 255, f->pixels[i + 2] = rgb >> 16 & 255, f->pixels[i + 3] = 255;
    char *file = strcmp(how, "none") ? g_filename_from_uri(uri, nullptr, nullptr) : nullptr;
    int pw = 0, ph = 0;
    if (file && gdk_pixbuf_get_file_info(file, &pw, &ph) && pw > 0 && ph > 0) {
      // "Zoom", what every wallpaper of Ubuntu and GNOME uses: filled, cut around its middle.
      double k = std::max((double)w / pw, (double)h / ph);
      int tw = std::max(w, (int)std::lround(pw * k)), th = std::max(h, (int)std::lround(ph * k));
      if (auto p = gdk_pixbuf_new_from_file_at_scale(file, tw, th, FALSE, nullptr)) {
        int n = gdk_pixbuf_get_n_channels(p), row = gdk_pixbuf_get_rowstride(p), ox = (gdk_pixbuf_get_width(p) - w) / 2, oy = (gdk_pixbuf_get_height(p) - h) / 2;
        auto from = gdk_pixbuf_read_pixels(p);
        for (int y = 0; y < h && ox >= 0 && oy >= 0; y++)
          for (int x = 0; x < w; x++) {
            auto a = from + (size_t)(y + oy) * row + (size_t)(x + ox) * n;
            auto d = f->pixels.data() + ((size_t)y * w + x) * 4;
            d[0] = a[2], d[1] = a[1], d[2] = a[0];
          }
        g_object_unref(p);
      }
    }
    g_free(file);
    kept = f;
  }
  g_free(uri), g_free(how), g_free(colour);
  g_object_unref(s);
  g_settings_schema_unref(schema);
  return kept;
}

struct Under {
  Box box;
  uint64_t scene;
  double at;
  Frame picture;
};
/// What is under one of Hover's windows, `k` pixels for each place. Asked again a few times a second, and when a window moves.
const Frame &under(Box box, const gnome::Display_ &on, double k, const std::vector<hv_window> &all) {
  static std::vector<Under> kept;
  uint64_t scene = 1469598103934665603u;
  auto mix = [&](int64_t v) { scene = (scene ^ (uint64_t)v) * 1099511628211u; };
  for (auto &w : all)
    if (!x::own(w.id)) mix(w.id), mix(w.x), mix(w.y), mix(w.width), mix(w.height);
  double now = seconds();
  kept.erase(std::remove_if(kept.begin(), kept.end(), [&](auto &u) { return now - u.at > 3; }), kept.end());
  for (auto &u : kept)
    if (u.scene == scene && now - u.at < 0.25 && u.box.x == box.x && u.box.y == box.y && u.box.w == box.w && u.box.h == box.h) return u.picture;
  Under u{box, scene, now, {}};
  auto &p = u.picture;
  p.w = std::max(1, (int)std::ceil(box.w * k)), p.h = std::max(1, (int)std::ceil(box.h * k));
  p.pixels.assign((size_t)p.w * p.h * 4, 64);
  int W = (int)std::lround(on.all.w * k), H = (int)std::lround(on.all.h * k);
  if (auto back = wallpaper(W, H)) {
    int ox = (int)std::lround((box.x - on.all.x) * k), oy = (int)std::lround((box.y - on.all.y) * k);
    for (int y = 0; y < p.h; y++)
      for (int x = 0; x < p.w; x++)
        if (x + ox >= 0 && x + ox < W && y + oy >= 0 && y + oy < H) memcpy(&p.pixels[((size_t)y * p.w + x) * 4], &back->pixels[((size_t)(y + oy) * W + x + ox) * 4], 4);
  }
  for (auto w = all.rbegin(); w != all.rend(); ++w) {
    if (x::own(w->id)) continue;
    // With the shadow around it.
    int pad = std::max(0, w->x - w->inner_x) + 8;
    if (Box{w->x - pad, w->y - pad, w->width + 2 * pad, w->height + 2 * pad}.cut(box).empty()) continue;
    gnome::lay(gnome::picture(w->id, box), p.pixels.data(), box, k, true);
  }
  kept.erase(std::remove_if(kept.begin(), kept.end(), [&](auto &a) { return a.box.x == box.x && a.box.y == box.y && a.box.w == box.w && a.box.h == box.h; }), kept.end());
  kept.push_back(std::move(u));
  return kept.back().picture;
}
}  // namespace

namespace gnome {

void lay(const Picture &p, uint8_t *to, Box on, double k, bool mix) {
  if (p.at.empty() || p.w <= 0 || p.h <= 0) return;
  int W = std::max(1, (int)std::ceil(on.w * k)), H = std::max(1, (int)std::ceil(on.h * k));
  int x = (int)std::lround((p.at.x - on.x) * k), y = (int)std::lround((p.at.y - on.y) * k), w = std::max(1, (int)std::lround(p.at.w * k)), h = std::max(1, (int)std::lround(p.at.h * k));
  std::vector<uint8_t> sized;
  auto from = p.pixels.data();
  if (w != p.w || h != p.h) {
    sized.resize((size_t)w * h * 4);
    hv_image_scale(from, p.w, p.h, p.w * 4, sized.data(), w, h, w * 4);
    from = sized.data();
  }
  for (int r = std::max(0, -y); r < h && r + y < H; r++)
    for (int c = std::max(0, -x); c < w && c + x < W; c++) {
      auto s = from + ((size_t)r * w + c) * 4;
      auto d = to + ((size_t)(r + y) * W + c + x) * 4;
      for (int i = 0; i < 3; i++) d[i] = mix ? (uint8_t)std::min(255, s[i] + d[i] * (255 - s[3]) / 255) : s[i];
    }
}

bool capture(Box part, int width, int height, bool pointer, const std::vector<Box> &masks, uint8_t *pixels) {
  Display_ on;
  int best = 0;
  for (auto &d : displays()) {
    Box b = d.all.cut(part);
    if (!b.empty() && b.w * b.h > best) best = b.w * b.h, on = d;
  }
  if (!best || on.connector.empty()) return false;
  auto cast = cast_of(on.connector);
  if (!cast) return false;
  // Nothing of what cannot be hidden.
  for (int i = 0; miniatures(); i++) {
    if (i == 12) return false;
    g_usleep(100000);
  }
  auto f = cast->frame();
  if (!f || miniatures()) return false;
  // Pixels of the display for each place.
  double k = (double)f->w / on.all.w;
  int W = std::max(1, (int)std::lround(part.w * k)), H = std::max(1, (int)std::lround(part.h * k)), ox = (int)std::lround((part.x - on.all.x) * k), oy = (int)std::lround((part.y - on.all.y) * k);
  std::vector<uint8_t> own((size_t)W * H * 4);
  int l = std::max(0, -ox), r = std::min(W, f->w - ox);
  for (int y = std::max(0, -oy); y < H && y + oy < f->h && r > l; y++) memcpy(&own[((size_t)y * W + l) * 4], &f->pixels[((size_t)(y + oy) * f->w + l + ox) * 4], (size_t)(r - l) * 4);

  auto each = [&](Box b, auto &&paint) {
    // A pixel more on each side: a place may end inside one.
    int x0 = (int)std::floor((b.x - part.x) * k), y0 = (int)std::floor((b.y - part.y) * k), x1 = (int)std::ceil((b.x + b.w - part.x) * k), y1 = (int)std::ceil((b.y + b.h - part.y) * k);
    for (int y = std::max(0, y0); y < std::min(H, y1); y++)
      for (int x = std::max(0, x0); x < std::min(W, x1); x++) paint(&own[((size_t)y * W + x) * 4], x, y);
  };
  // Hover does not see itself.
  auto hidden = x::own_boxes();
  if (!hidden.empty()) {
    static std::mutex m;
    std::lock_guard g(m);
    auto all = windows(false);
    for (auto &h : hidden) {
      // Two places more, for what a scale spreads over the next pixel.
      Box b = Box{h.x - 2, h.y - 2, h.w + 4, h.h + 4}.cut(on.all);
      if (b.cut(part).empty()) continue;
      auto &p = under(b, on, k, all);
      each(b, [&](uint8_t *d, int x, int y) {
        int px = std::clamp((int)(x - (b.x - part.x) * k), 0, p.w - 1), py = std::clamp((int)(y - (b.y - part.y) * k), 0, p.h - 1);
        memcpy(d, &p.pixels[((size_t)py * p.w + px) * 4], 4);
      });
    }
  }
  for (auto &b : masks) each(b, [](uint8_t *d, int, int) { memset(d, 64, 4); });
  if (pointer) {
    auto a = cast->arrow();
    for (int y = 0; a.there && y < a.h; y++)
      for (int x = 0; x < a.w; x++) {
        int px = a.x + x - ox, py = a.y + y - oy;
        if (px < 0 || py < 0 || px >= W || py >= H) continue;
        auto s = &a.pixels[((size_t)y * a.w + x) * 4];
        auto d = &own[((size_t)py * W + px) * 4];
        for (int i = 0; i < 3; i++) d[i] = (uint8_t)std::min(255, s[i] + d[i] * (255 - s[3]) / 255);
      }
  }
  for (size_t i = 3; i < own.size(); i += 4) own[i] = 255;
  hv_image_scale(own.data(), W, H, W * 4, pixels, width, height, width * 4);
  return true;
}

}  // namespace gnome
