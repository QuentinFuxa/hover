#include "gnome.h"

#include <X11/extensions/Xfixes.h>
#include <gio/gio.h>
#include <unistd.h>

#include <atomic>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <fstream>
#include <functional>
#include <iterator>
#include <map>
#include <optional>
#include <thread>

#include "desk.h"
#include "image.h"

using x::Box;

namespace {
const char *name = "ai.hcompany.Hover.Desk", *path = "/ai/hcompany/Hover/Desk", *uuid = "hover@hcompany.ai";
enum { MINIMIZED = 1, DESKTOP = 2, DIALOG = 4, X11 = 8, FRONT = 16 };

double seconds() { return (double)g_get_monotonic_time() / 1e6; }

GMainContext *context;
/// Whether the extension has let Hover in. It forgets when the screen is locked.
std::atomic<bool> inside{false};
std::mutex door;

struct {
  std::mutex lock;
  gnome::Seen seen = nullptr;
  void *context = nullptr;
  int x = 0, y = 0;
  uint32_t held = 0;
} hand;
std::mutex shortcuts_lock;
std::map<int32_t, std::string> shortcuts;

struct Known {
  hv_window info;
  std::string title, named;
  bool front;
};
struct Shown {
  std::vector<gnome::Display_> all;
  /// Places of Xwayland in one of GNOME, and in one of a Wayland program.
  double k = 1, unit = 1;
};
std::mutex kept_lock;
double windows_at = -10, displays_at = -10, layout_at = -10;
std::vector<Known> known;
Shown shown;
std::string layout_now;

/// Runs on the thread of the signals, and waits for it.
void on_thread(std::function<void()> work) {
  if (g_main_context_is_owner(context)) return work();
  struct Job {
    std::function<void()> work;
    std::mutex lock;
    std::condition_variable done;
    bool over = false;
  } job{std::move(work)};
  g_main_context_invoke(context, [](gpointer p) -> gboolean {
    auto j = (Job *)p;
    j->work();
    std::lock_guard g(j->lock);
    j->over = true;
    j->done.notify_one();
    return G_SOURCE_REMOVE;
  }, &job);
  std::unique_lock g(job.lock);
  job.done.wait(g, [&] { return job.over; });
}

GVariant *plain(const char *to, const char *at, const char *interface, const char *method, GVariant *given, const char *type, int wait = 2000, GError **e = nullptr) {
  return g_dbus_connection_call_sync(gnome::bus(), to, at, interface, method, given, type ? G_VARIANT_TYPE(type) : nullptr, G_DBUS_CALL_FLAGS_NO_AUTO_START, wait,
                                     nullptr, e);
}
std::string owner(const char *of) {
  std::string out;
  if (auto r = plain("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetNameOwner", g_variant_new("(s)", of), "(s)")) {
    const char *s;
    g_variant_get(r, "(&s)", &s);
    out = s;
    g_variant_unref(r);
  }
  return out;
}

bool enter() {
  if (inside) return true;
  std::lock_guard g(door);
  if (inside) return true;
  static double refused = -10;
  if (seconds() - refused < 0.5) return false;
  refused = seconds();
  // Another program could have taken the name while the extension was off: only the shell is believed.
  auto who = owner(name);
  if (who.empty() || who != owner("org.gnome.Shell")) return false;
  auto r = plain(name, path, name, "Open", nullptr, "(u)", 3000);
  if (!r) return false;
  g_variant_unref(r);
  return inside = true;
}
/// The answer, null without one. `type`: what is expected, null for nothing.
GVariant *ask(const char *method, GVariant *given = nullptr, const char *type = nullptr, int wait = 2000) {
  if (given) g_variant_ref_sink(given);
  GVariant *r = nullptr;
  for (int i = 0; i < 2 && !r && enter(); i++) {
    GError *e = nullptr;
    r = plain(name, path, name, method, given, type ? type : "()", wait, &e);
    if (!e) break;
    bool out = g_error_matches(e, G_DBUS_ERROR, G_DBUS_ERROR_ACCESS_DENIED) || g_error_matches(e, G_DBUS_ERROR, G_DBUS_ERROR_SERVICE_UNKNOWN) ||
               g_error_matches(e, G_DBUS_ERROR, G_DBUS_ERROR_NAME_HAS_NO_OWNER);
    g_error_free(e);
    if (!out) break;
    inside = false;
  }
  if (given) g_variant_unref(given);
  return r;
}
bool tell(const char *method, GVariant *given = nullptr) {
  auto r = ask(method, given);
  if (r) g_variant_unref(r);
  return r != nullptr;
}

/// The displays by where they are. Before GNOME 48 its extensions cannot name them.
std::map<std::pair<int, int>, std::string> connectors() {
  std::map<std::pair<int, int>, std::string> out;
  auto r = plain("org.gnome.Mutter.DisplayConfig", "/org/gnome/Mutter/DisplayConfig", "org.gnome.Mutter.DisplayConfig", "GetCurrentState", nullptr,
                 "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssss)a{sv})a{sv})");
  if (!r) return out;
  GVariant *all = g_variant_get_child_value(r, 2), *one;
  GVariantIter it;
  g_variant_iter_init(&it, all);
  while ((one = g_variant_iter_next_value(&it))) {
    int x, y;
    g_variant_get_child(one, 0, "i", &x);
    g_variant_get_child(one, 1, "i", &y);
    auto on = g_variant_get_child_value(one, 5);
    if (g_variant_n_children(on)) {
      auto first = g_variant_get_child_value(on, 0);
      const char *s;
      g_variant_get_child(first, 0, "&s", &s);
      out[{x, y}] = s;
      g_variant_unref(first);
    }
    g_variant_unref(on);
    g_variant_unref(one);
  }
  g_variant_unref(all);
  g_variant_unref(r);
  return out;
}

Shown places() {
  {
    std::lock_guard g(kept_lock);
    if (seconds() - displays_at < 2) return shown;
  }
  Shown now;
  auto r = ask("Displays", nullptr, "(a(siiiiiiiibi)i)");
  if (!r) return now;
  GVariantIter *it;
  int stage = 0, x, y, w, h, wx, wy, ww, wh, density;
  gboolean main;
  const char *s;
  g_variant_get(r, "(a(siiiiiiiibi)i)", &it, &stage);
  auto &l = x::ask();
  {
    std::lock_guard g(l.lock);
    XWindowAttributes a;
    if (l.d && stage > 0 && XGetWindowAttributes(l.d, l.root, &a) && a.width > 0) now.k = (double)a.width / stage;
  }
  auto out = [&](int a, int b, int c, int d) {
    auto f = [&](int v) { return (int)std::lround(v * now.k); };
    return Box{f(a), f(b), f(c), f(d)};
  };
  while (g_variant_iter_next(it, "(&siiiiiiiibi)", &s, &x, &y, &w, &h, &wx, &wy, &ww, &wh, &main, &density)) {
    now.all.push_back({*s ? s : connectors()[{x, y}], out(x, y, w, h), out(wx, wy, ww, wh), (bool)main});
    if (main) now.unit = now.k * std::max(1, density);
  }
  g_variant_iter_free(it);
  g_variant_unref(r);
  std::lock_guard g(kept_lock);
  displays_at = seconds();
  return shown = now;
}

/// Whether nothing shows through a window: no one tells, so three of its places are looked at, once for each size.
bool solid(const hv_window &w) {
  struct Look {
    int w, h;
    bool solid;
  };
  static std::mutex m;
  static std::map<uint32_t, Look> known;
  std::lock_guard g(m);
  if (auto it = known.find(w.id); it != known.end() && it->second.w == w.width && it->second.h == w.height) return it->second.solid;
  if (known.size() > 200) known.clear();
  bool all = w.width > 64 && w.height > 64;
  for (auto [x, y] : {std::pair{0.5, 0.5}, {0.25, 0.3}, {0.75, 0.7}}) {
    if (!all) break;
    auto p = gnome::picture(w.id, {w.x + (int)(w.width * x), w.y + (int)(w.height * y), 16, 16});
    all = !p.pixels.empty();
    for (size_t i = 3; i < p.pixels.size() && all; i += 4) all = p.pixels[i] == 255;
  }
  known[w.id] = {w.width, w.height, all};
  return all;
}

std::vector<Known> all_windows() {
  {
    // For those who ask about each window right after the list.
    std::lock_guard g(kept_lock);
    if (seconds() - windows_at < 0.008) return known;
  }
  double k = places().k;
  std::vector<Known> now;
  auto r = ask("Windows", nullptr, "(a(uiiiiiiiuudss))");
  if (!r) return now;
  GVariantIter *it;
  uint32_t id, layer, flags;
  int pid, x, y, w, h, bx, by;
  double alpha;
  const char *title, *named;
  g_variant_get(r, "(a(uiiiiiiiuudss))", &it);
  auto f = [&](int v) { return (int)std::lround(v * k); };
  while (g_variant_iter_next(it, "(uiiiiiiiuud&s&s)", &id, &pid, &x, &y, &w, &h, &bx, &by, &layer, &flags, &alpha, &title, &named)) {
    hv_window o{};
    o.id = id, o.pid = pid, o.x = f(x), o.y = f(y), o.width = f(w), o.height = f(h);
    o.inner_x = f(bx), o.inner_y = f(by);
    o.layer = (int32_t)layer, o.alpha = alpha;
    o.minimized = flags & MINIMIZED, o.desktop = flags & DESKTOP, o.dialog = flags & DIALOG, o.native = !(flags & X11);
    if (x::own(id)) {
      o.through = x::own_through(id);
      o.layer = x::own_floats(id) ? 25 : 0;
    }
    if (o.width > 1 && o.height > 1) now.push_back({o, title, named, (flags & FRONT) != 0});
  }
  g_variant_iter_free(it);
  g_variant_unref(r);
  // Only matters for one that covers another.
  for (size_t i = 0; i < now.size(); i++) {
    auto &o = now[i].info;
    if (o.minimized || o.desktop || o.layer || o.alpha < 1 || x::own(o.id)) continue;
    Box b{o.x, o.y, o.width, o.height};
    for (size_t j = i + 1; j < now.size() && !o.solid; j++) {
      auto &u = now[j].info;
      if (!u.minimized && !x::own(u.id) && !b.cut({u.x, u.y, u.width, u.height}).empty()) {
        o.solid = solid(o);
        break;
      }
    }
  }
  std::stable_partition(now.begin(), now.end(), [](auto &a) { return !a.info.minimized; });
  std::lock_guard g(kept_lock);
  windows_at = seconds();
  return known = now;
}
void moved() {
  std::lock_guard g(kept_lock);
  windows_at = -10;
}
std::optional<Known> find(uint32_t id) {
  for (auto &w : all_windows()) if (w.info.id == id) return w;
  return {};
}

// MARK: signals

void heard_hand(GVariant *v) {
  const char *what;
  int x, y;
  uint32_t detail;
  g_variant_get(v, "(&siiu)", &what, &x, &y, &detail);
  double k = places().k;
  hv_input i{};
  i.x = (int)std::lround(x * k), i.y = (int)std::lround(y * k);
  std::string s = what;
  bool keys = s == "key" || s == "held" || s == "escape";
  i.own = keys ? x::own(gnome::front()) : x::own_at(i.x, i.y);
  std::lock_guard g(hand.lock);
  auto say = [&] { if (hand.seen) hand.seen(hand.context, &i); };
  if (s == "move") {
    i.kind = HV_INPUT_MOVE, i.dx = i.x - hand.x, i.dy = i.y - hand.y;
    if (i.dx || i.dy) say();
  } else if (s == "press" || s == "release") {
    i.down = s == "press";
    i.kind = detail & Button1Mask ? HV_INPUT_LEFT : detail & Button3Mask ? HV_INPUT_RIGHT : HV_INPUT_OTHER;
    say();
  } else if (s == "held") {
    static const struct { unsigned mask; uint16_t vk; } mods[] = {{ShiftMask, 0xA0}, {ControlMask, 0xA2}, {Mod1Mask, 0xA4}, {Mod4Mask, 0x5B}};
    i.kind = HV_INPUT_KEY;
    for (auto &m : mods)
      if ((detail ^ hand.held) & m.mask) i.vk = m.vk, i.down = detail & m.mask, say();
    hand.held = detail;
  } else {
    // Which one, nobody is told; Escape apart.
    i.kind = HV_INPUT_KEY, i.down = true;
    if (s == "escape") i.vk = 0x1B, i.scan = 1;
    say();
  }
  hand.x = i.x, hand.y = i.y;
}
void heard(GDBusConnection *, const gchar *, const gchar *, const gchar *, const gchar *signal, GVariant *v, gpointer) {
  std::string s = signal;
  if (s == "Hand" && g_variant_is_of_type(v, G_VARIANT_TYPE("(siiu)"))) return heard_hand(v);
  hv_event e{};
  if (s == "Pressed" && g_variant_is_of_type(v, G_VARIANT_TYPE("(i)"))) {
    g_variant_get(v, "(i)", &e.code);
    e.kind = 12, e.button = 1;
    x::push(e);
    e.button = 0;
    x::push(e);
  } else if (s == "Changed" && g_variant_is_of_type(v, G_VARIANT_TYPE("(s)"))) {
    const char *what;
    g_variant_get(v, "(&s)", &what);
    bool screen = !strcmp(what, "displays");
    {
      std::lock_guard g(kept_lock);
      displays_at = windows_at = layout_at = -10;
    }
    e.kind = screen ? 13 : 15;
    x::push(e);
  }
}
/// After a lock, or a change of the extension: what it was asked before, once more.
void again() {
  if (!enter()) return;
  bool watching;
  {
    std::lock_guard g(hand.lock);
    watching = hand.seen;
  }
  if (watching) tell("Watch", g_variant_new("(b)", TRUE));
  std::map<int32_t, std::string> all;
  {
    std::lock_guard g(shortcuts_lock);
    all = shortcuts;
  }
  for (auto &s : all)
    if (auto r = ask("Shortcut", g_variant_new("(is)", s.first, s.second.c_str()), "(b)")) g_variant_unref(r);
}
}  // namespace

namespace gnome {

GDBusConnection *bus() {
  static GDBusConnection *made = [] {
    auto b = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (!b) return b;
    g_dbus_connection_set_exit_on_close(b, FALSE);
    context = g_main_context_new();
    std::thread([] {
      g_main_context_push_thread_default(context);
      g_main_loop_run(g_main_loop_new(context, FALSE));
    }).detach();
    return b;
  }();
  return made;
}

bool on() {
  static const bool is = [] {
    if (hv_session() != HV_SESSION_WAYLAND || !bus()) return false;
    on_thread([] {
      g_dbus_connection_signal_subscribe(bus(), name, name, nullptr, path, nullptr, G_DBUS_SIGNAL_FLAGS_NONE, heard, nullptr, nullptr);
      g_bus_watch_name_on_connection(
          bus(), name, G_BUS_NAME_WATCHER_FLAGS_NONE, [](GDBusConnection *, const gchar *, const gchar *, gpointer) { again(); },
          [](GDBusConnection *, const gchar *, gpointer) { inside = false; }, nullptr, nullptr);
    });
    return true;
  }();
  return is;
}

bool answers() { return on() && enter(); }

std::vector<hv_window> windows(bool minimized) {
  std::vector<hv_window> out;
  for (auto &w : all_windows()) if (minimized || !w.info.minimized) out.push_back(w.info);
  return out;
}
bool window(uint32_t id, hv_window *out) {
  auto w = find(id);
  if (w) *out = w->info;
  return w.has_value();
}
std::string title(uint32_t id) { auto w = find(id); return w ? w->title : ""; }
std::string named(uint32_t id) { auto w = find(id); return w ? w->named : ""; }
uint32_t front() {
  for (auto &w : all_windows()) if (w.front) return w.info.id;
  return 0;
}
void activate(uint32_t id) { tell("Activate", g_variant_new("(u)", id)), moved(); }
void minimize(uint32_t id) { tell("Minimize", g_variant_new("(u)", id)), moved(); }
void place(uint32_t id, Box to, bool move, bool size) {
  double k = places().k;
  auto f = [&](int v) { return (int)std::lround(v / k); };
  tell("Place", g_variant_new("(u(iiii)bb)", id, f(to.x), f(to.y), f(to.w), f(to.h), move, size)), moved();
}
std::vector<Display_> displays() { return places().all; }
double unit() { return places().unit; }
bool miniatures() {
  static std::mutex m;
  static double last = -10;
  std::lock_guard g(m);
  gboolean yes = TRUE;
  if (auto r = ask("Miniatures", nullptr, "(b)")) g_variant_get(r, "(b)", &yes), g_variant_unref(r);
  if (yes) last = seconds();
  // The picture may be a little older than the answer.
  return seconds() - last < 0.3;
}

void pointer(int32_t *x, int32_t *y, uint32_t *held) {
  static std::mutex m;
  static double at = -10;
  static int lx, ly;
  static uint32_t lh;
  std::lock_guard g(m);
  // Hover's drawing asks several times for one picture.
  if (seconds() - at > 0.008) {
    if (auto r = ask("Pointer", nullptr, "(iiu)", 500)) {
      double k = places().k;
      g_variant_get(r, "(iiu)", &lx, &ly, &lh);
      lx = (int)std::lround(lx * k), ly = (int)std::lround(ly * k);
      g_variant_unref(r);
    }
    at = seconds();
  }
  if (x) *x = lx, *y = ly;
  if (held) *held = lh;
}
bool move(int32_t x, int32_t y) {
  double k = places().k;
  {
    // Where the person's next movement starts.
    std::lock_guard g(hand.lock);
    hand.x = x, hand.y = y;
  }
  return tell("Move", g_variant_new("(dd)", x / k, y / k));
}
bool button(int32_t button, bool down) { return tell("Button", g_variant_new("(ub)", (uint32_t)button, down)); }
bool wheel(int32_t down, int32_t right) { return tell("Wheel", g_variant_new("(ii)", down, right)); }
bool key(int32_t code, bool down) { return tell("Key", g_variant_new("(ub)", (uint32_t)code, down)); }
bool write(const std::string &text) {
  auto r = ask("Write", g_variant_new("(s)", text.c_str()), "(b)");
  gboolean done = FALSE;
  if (r) g_variant_get(r, "(b)", &done), g_variant_unref(r);
  return done;
}

std::string layout() {
  std::lock_guard g(kept_lock);
  // GNOME tells when it changes.
  if (seconds() - layout_at > 5) {
    if (auto r = ask("Layout", nullptr, "(s)")) {
      const char *s;
      g_variant_get(r, "(&s)", &s);
      layout_now = s;
      if (auto cut = layout_now.find('+'); cut != std::string::npos) layout_now = layout_now.substr(0, cut) + "(" + layout_now.substr(cut + 1) + ")";
      g_variant_unref(r);
      layout_at = seconds();
    }
  }
  return layout_now.empty() ? "us" : layout_now;
}
bool shortcut(int32_t id, int32_t modifiers, int32_t code) {
  std::string keys;
  if (code) {
    char number[16];
    snprintf(number, sizeof number, "0x%x", code + 8);
    keys = std::string(modifiers & 1 ? "<Shift>" : "") + (modifiers & 2 ? "<Control>" : "") + (modifiers & 4 ? "<Alt>" : "") + (modifiers & 8 ? "<Super>" : "") + number;
  }
  auto r = ask("Shortcut", g_variant_new("(is)", id, keys.c_str()), "(b)");
  gboolean done = FALSE;
  if (r) g_variant_get(r, "(b)", &done), g_variant_unref(r);
  std::lock_guard g(shortcuts_lock);
  if (done && code) shortcuts[id] = keys;
  else shortcuts.erase(id);
  return done;
}

void watch(Seen seen, void *with) {
  int32_t x, y;
  uint32_t held;
  pointer(&x, &y, &held);
  {
    std::lock_guard g(hand.lock);
    hand.seen = seen, hand.context = with, hand.x = x, hand.y = y, hand.held = held;
  }
  tell("Watch", g_variant_new("(b)", TRUE));
}
void unwatch() {
  {
    std::lock_guard g(hand.lock);
    hand.seen = nullptr;
  }
  tell("Watch", g_variant_new("(b)", FALSE));
}

Picture picture(uint32_t id, Box part) {
  Picture out;
  double k = places().k;
  int l = (int)std::floor(part.x / k), t = (int)std::floor(part.y / k), r = (int)std::ceil((part.x + part.w) / k), b = (int)std::ceil((part.y + part.h) / k);
  auto v = ask("Picture", g_variant_new("(u(iiii))", id, l, t, r - l, b - t), "(s(iiii))");
  if (!v) return out;
  const char *file;
  int x, y, w, h;
  g_variant_get(v, "(&s(iiii))", &file, &x, &y, &w, &h);
  if (*file) {
    std::ifstream f(file, std::ios::binary);
    std::vector<uint8_t> all((std::istreambuf_iterator<char>(f)), {});
    unlink(file);
    uint8_t *pixels = nullptr;
    if (hv_image_decode(all.data(), (int32_t)all.size(), 0, &pixels, &out.w, &out.h)) {
      out.pixels.assign(pixels, pixels + (size_t)out.w * out.h * 4);
      hv_image_free(pixels);
      out.at = {(int)std::lround(x * k), (int)std::lround(y * k), (int)std::lround(w * k), (int)std::lround(h * k)};
    }
  }
  g_variant_unref(v);
  return out;
}

void later(void (*work)(void *), void *with) { on_thread([=] { work(with); }); }

}  // namespace gnome

// MARK: whether it is there

int32_t hv_gnome(void) {
  if (!gnome::on()) return HV_GNOME_NONE;
  if (enter()) return HV_GNOME_READY;
  if (owner("org.gnome.Shell").empty()) return HV_GNOME_OTHER;
  int state = 0;
  if (auto r = plain("org.gnome.Shell", "/org/gnome/Shell", "org.gnome.Shell.Extensions", "GetExtensionInfo", g_variant_new("(s)", uuid), "(a{sv})")) {
    auto all = g_variant_get_child_value(r, 0);
    double s = 0;
    if (g_variant_lookup(all, "state", "d", &s)) state = (int)s;
    g_variant_unref(all);
    g_variant_unref(r);
  }
  // GNOME reads the new ones when the person logs in.
  if (!state) return HV_GNOME_LOGIN;
  // 1 at work, 3 failed, 4 for another version of GNOME.
  return state == 1 || state == 3 || state == 4 ? HV_GNOME_REFUSED : HV_GNOME_OFF;
}
bool hv_gnome_enable(void) {
  auto source = g_settings_schema_source_get_default();
  auto schema = source ? g_settings_schema_source_lookup(source, "org.gnome.shell", TRUE) : nullptr;
  if (!schema) return false;
  g_settings_schema_unref(schema);
  auto settings = g_settings_new("org.gnome.shell");
  // Only what has to change: GNOME looks at its extensions again after each.
  auto edit = [&](const char *key, bool in) {
    char **now = g_settings_get_strv(settings, key);
    std::vector<const char *> all;
    bool there = false;
    for (int i = 0; now[i]; i++) strcmp(now[i], uuid) ? all.push_back(now[i]) : (void)(there = true);
    if (there == in) return g_strfreev(now);
    if (in) all.push_back(uuid);
    all.push_back(nullptr);
    g_settings_set_strv(settings, key, all.data());
    g_strfreev(now);
  };
  edit("disabled-extensions", false);
  if (g_settings_get_boolean(settings, "disable-user-extensions")) g_settings_set_boolean(settings, "disable-user-extensions", FALSE);
  edit("enabled-extensions", true);
  g_settings_sync();
  g_object_unref(settings);
  return true;
}
void hv_gnome_clean(char **arguments) {
  if (!gnome::on()) return;
  bool any = false;
  for (auto v : {"LD_PRELOAD", "LD_AUDIT", "LD_LIBRARY_PATH"}) {
    auto now = getenv(v);
    any |= now && *now;
    unsetenv(v);
  }
  if (any) execv("/proc/self/exe", arguments);
}
