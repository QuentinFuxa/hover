// The desktop as X11 tells it: displays, windows, programs.
#include "gnome.h"

#include <X11/Xresource.h>
#include <X11/extensions/XRes.h>
#include <X11/extensions/Xrandr.h>
#include <X11/extensions/shape.h>
#include <gio/gio.h>
#include <malloc.h>
#include <signal.h>
#include <unistd.h>

#include <algorithm>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <sstream>

namespace x {

static Link *open_link() {
  static std::once_flag once;
  std::call_once(once, [] {
    XInitThreads();
    // Blocks as large as a screenshot go back to the system once used. Left to itself, glibc soon keeps them, for each thread.
    mallopt(M_MMAP_THRESHOLD, 1 << 20);
    // A window may go away between two questions: that is an answer like another.
    XSetErrorHandler([](Display *, XErrorEvent *) { return 0; });
  });
  auto *l = new Link;
  l->d = XOpenDisplay(nullptr);
  if (l->d) l->root = DefaultRootWindow(l->d);
  return l;
}
Link &ask() {
  static Link *l = open_link();
  return *l;
}
Link &pictures() {
  static Link *l = open_link();
  return *l;
}
Link &face() {
  static Link *l = open_link();
  return *l;
}

Atom atom(Display *d, const char *name) {
  static std::mutex m;
  static std::map<std::string, Atom> known;
  std::lock_guard g(m);
  auto &a = known[name];
  if (!a) a = XInternAtom(d, name, False);
  return a;
}

std::vector<long> longs(Display *d, Window w, const char *name, Atom type) {
  Atom got;
  int format;
  unsigned long n = 0, left = 0;
  unsigned char *data = nullptr;
  std::vector<long> out;
  if (XGetWindowProperty(d, w, atom(d, name), 0, 1 << 16, False, type, &got, &format, &n, &left, &data) == Success && data && format == 32)
    out.assign((long *)data, (long *)data + n);
  if (data) XFree(data);
  return out;
}

std::string text(Display *d, Window w, const char *name) {
  Atom got;
  int format;
  unsigned long n = 0, left = 0;
  unsigned char *data = nullptr;
  std::string out;
  if (XGetWindowProperty(d, w, atom(d, name), 0, 4096, False, AnyPropertyType, &got, &format, &n, &left, &data) == Success && data && format == 8) {
    out.assign((char *)data, n);
    if (got == XA_STRING && !g_utf8_validate(out.data(), (gssize)out.size(), nullptr)) {
      gchar *u = g_convert(out.data(), (gssize)out.size(), "UTF-8", "ISO-8859-1", nullptr, nullptr, nullptr);
      out = u ? u : "";
      g_free(u);
    }
  }
  if (data) XFree(data);
  return out;
}

Box Box::with(Box o) const {
  if (empty()) return o;
  if (o.empty()) return *this;
  int l = std::min(x, o.x), t = std::min(y, o.y);
  return {l, t, std::max(x + w, o.x + o.w) - l, std::max(y + h, o.y + o.h) - t};
}
Box Box::cut(Box o) const {
  int l = std::max(x, o.x), t = std::max(y, o.y);
  return {l, t, std::min(x + w, o.x + o.w) - l, std::min(y + h, o.y + o.h) - t};
}

int32_t give(const std::string &s, char *out, int32_t room) {
  if (room <= 0) return 0;
  size_t n = std::min(s.size(), (size_t)room - 1);
  // Never half a letter.
  while (n < s.size() && n > 0 && ((unsigned char)s[n] & 0xC0) == 0x80) n--;
  memcpy(out, s.data(), n);
  out[n] = 0;
  return (int32_t)n;
}

/// The server knows which process made a window; what the window says of itself may be wrong, on purpose or from a container.
static int32_t owner(Display *d, Window w) {
  static bool can = [&] {
    int a, b, major = 1, minor = 2;
    return XResQueryExtension(d, &a, &b) && XResQueryVersion(d, &major, &minor) && (major > 1 || minor >= 2);
  }();
  if (can) {
    XResClientIdSpec spec = {w, XRES_CLIENT_ID_PID_MASK};
    long n = 0;
    XResClientIdValue *ids = nullptr;
    int32_t pid = 0;
    if (XResQueryClientIds(d, 1, &spec, &n, &ids) == Success)
      for (long i = 0; i < n && !pid; i++) pid = std::max(0, (int)XResGetClientPid(&ids[i]));
    if (ids) XResClientIdsDestroy(n, ids);
    if (pid > 0) return pid;
  }
  auto said = longs(d, w, "_NET_WM_PID", XA_CARDINAL);
  return said.empty() ? 0 : (int32_t)said[0];
}

static bool describe(Display *d, Window root, Window w, Window top, bool client, hv_window &o) {
  XWindowAttributes a, t;
  if (!XGetWindowAttributes(d, w, &a) || !XGetWindowAttributes(d, top, &t) || a.c_class == InputOnly) return false;
  o = {};
  o.id = (uint32_t)w;
  o.pid = owner(d, w);
  Window child;
  int x = 0, y = 0;
  XTranslateCoordinates(d, w, root, 0, 0, &x, &y, &child);
  int l = 0, r = 0, up = 0, down = 0;
  auto frame = longs(d, w, "_NET_FRAME_EXTENTS", XA_CARDINAL), shadow = longs(d, w, "_GTK_FRAME_EXTENTS", XA_CARDINAL);
  if (shadow.size() == 4) {
    l = -(int)shadow[0], r = -(int)shadow[1], up = -(int)shadow[2], down = -(int)shadow[3];
  } else if (frame.size() == 4 && top != w) {
    l = (int)frame[0], r = (int)frame[1], up = (int)frame[2], down = (int)frame[3];
  }
  o.x = x - l, o.y = y - up, o.width = a.width + l + r, o.height = a.height + up + down;
  Atom net = 0;
  auto kinds = longs(d, w, "_NET_WM_WINDOW_TYPE", XA_ATOM), states = longs(d, w, "_NET_WM_STATE", XA_ATOM);
  if (!kinds.empty()) net = (Atom)kinds[0];
  auto is = [&](const char *n) { return net == atom(d, n); };
  auto has = [&](const char *n) { return std::find(states.begin(), states.end(), (long)atom(d, n)) != states.end(); };
  o.desktop = is("_NET_WM_WINDOW_TYPE_DESKTOP");
  o.dialog = is("_NET_WM_WINDOW_TYPE_DIALOG") && !longs(d, w, "WM_TRANSIENT_FOR", XA_WINDOW).empty();
  if (is("_NET_WM_WINDOW_TYPE_DOCK")) o.layer = 20;
  else if (is("_NET_WM_WINDOW_TYPE_NOTIFICATION")) o.layer = 25;
  else if (!client || a.override_redirect || is("_NET_WM_WINDOW_TYPE_MENU") || is("_NET_WM_WINDOW_TYPE_POPUP_MENU") ||
           is("_NET_WM_WINDOW_TYPE_DROPDOWN_MENU") || is("_NET_WM_WINDOW_TYPE_TOOLTIP") || is("_NET_WM_WINDOW_TYPE_COMBO"))
    o.layer = 101;
  o.minimized = has("_NET_WM_STATE_HIDDEN") || (client && t.map_state != IsViewable);
  o.alpha = 1;
  auto opacity = longs(d, w, "_NET_WM_WINDOW_OPACITY", XA_CARDINAL);
  if (opacity.empty() && top != w) opacity = longs(d, top, "_NET_WM_WINDOW_OPACITY", XA_CARDINAL);
  if (!opacity.empty()) o.alpha = (double)(uint32_t)opacity[0] / 0xFFFFFFFFu;
  int bs, bx, by, cs, cx, cy;
  unsigned bw, bh, cw, ch;
  bool shaped = XShapeQueryExtents(d, w, &bs, &bx, &by, &bw, &bh, &cs, &cx, &cy, &cw, &ch) && bs;
  o.solid = a.depth != 32 && !shaped && o.alpha >= 1;
  // A program that draws its own shadow is solid inside it, whatever its depth.
  if (shadow.size() == 4 && !shaped && o.alpha >= 1 && client) o.solid = longs(d, w, "_NET_WM_OPAQUE_REGION", XA_CARDINAL).size() >= 4;
  int count = 0, order = 0;
  XRectangle *input = XShapeGetRectangles(d, w, ShapeInput, &count, &order);
  o.through = input ? count == 0 : false;
  if (!input) {
    // No rectangle at all comes back as nothing: asked another way.
    o.through = own(w) && longs(d, w, "_HOVER_THROUGH").size() == 1;
  } else {
    XFree(input);
  }
  return o.width > 0 && o.height > 0;
}

std::vector<Shown> shown(Display *d, Window root, bool minimized) {
  std::vector<Shown> out;
  auto clients = longs(d, root, "_NET_CLIENT_LIST_STACKING", XA_WINDOW);
  if (clients.empty()) clients = longs(d, root, "_NET_CLIENT_LIST", XA_WINDOW);
  // Which child of the root holds each program's window.
  std::map<Window, Window> inside;
  for (long c : clients) {
    Window w = (Window)c, at = w;
    for (int i = 0; i < 16; i++) {
      Window r, parent = 0, *kids = nullptr;
      unsigned n;
      if (!XQueryTree(d, at, &r, &parent, &kids, &n)) { at = 0; break; }
      if (kids) XFree(kids);
      if (!parent || parent == root) break;
      at = parent;
    }
    if (at) inside[at] = w;
  }
  Window r, parent, *kids = nullptr;
  unsigned n = 0;
  if (!XQueryTree(d, root, &r, &parent, &kids, &n)) return out;
  std::vector<Shown> hidden;
  for (unsigned i = n; i-- > 0;) {
    Window top = kids[i];
    XWindowAttributes a;
    auto found = inside.find(top);
    bool client = found != inside.end();
    if (!XGetWindowAttributes(d, top, &a) || (!client && a.map_state != IsViewable)) continue;
    // Without a window manager every window is its own.
    hv_window info;
    if (!describe(d, root, client ? found->second : top, top, client || clients.empty(), info)) continue;
    if (!client && clients.empty() && a.override_redirect) info.layer = 101;
    if (!client && info.width <= 1 && info.height <= 1) continue;
    (info.minimized ? hidden : out).push_back({info, top});
  }
  if (kids) XFree(kids);
  if (minimized) out.insert(out.end(), hidden.begin(), hidden.end());
  return out;
}

}  // namespace x

using namespace x;

/// Hover's own windows answer to X11 too: before the extension is on, it has something to ask.
static bool alone(uint32_t id) { return !gnome::answers() && own(id); }

bool hv_desktop(void) { return ask().d != nullptr; }

int32_t hv_session() {
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d) return HV_SESSION_NONE;
  int a, b, c, n = 0;
  if (XQueryExtension(l.d, "XWAYLAND", &a, &b, &c)) return HV_SESSION_WAYLAND;
  // Before 2023 it only names its displays so.
  bool guest = false;
  if (XRRMonitorInfo *m = XRRGetMonitors(l.d, l.root, True, &n)) {
    for (int i = 0; i < n && !guest; i++)
      if (char *name = XGetAtomName(l.d, m[i].name)) {
        guest = !strncmp(name, "XWAYLAND", 8);
        XFree(name);
      }
    XRRFreeMonitors(m);
  }
  return guest ? HV_SESSION_WAYLAND : HV_SESSION_X11;
}
int32_t hv_screens(hv_screen *out, int32_t most) {
  if (gnome::on()) {
    int32_t n = 0;
    for (auto &d : gnome::displays()) {
      if (n == most) break;
      uint32_t id = 5381;
      for (char c : d.connector) id = id * 33 + (unsigned char)c;
      out[n++] = {id, d.all.x, d.all.y, d.all.w, d.all.h, d.work.x, d.work.y, d.work.w, d.work.h, d.main};
    }
    // Before its extension answers, Xwayland's own.
    if (n) return n;
  }
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d) return 0;
  std::vector<hv_screen> all;
  int n = 0;
  if (XRRMonitorInfo *m = XRRGetMonitors(l.d, l.root, True, &n)) {
    for (int i = 0; i < n; i++)
      if (m[i].width > 0 && m[i].height > 0) all.push_back({(uint32_t)m[i].name, m[i].x, m[i].y, m[i].width, m[i].height, 0, 0, 0, 0, (bool)m[i].primary});
    XRRFreeMonitors(m);
  }
  if (all.empty()) {
    int s = DefaultScreen(l.d);
    all.push_back({1, 0, 0, DisplayWidth(l.d, s), DisplayHeight(l.d, s), 0, 0, 0, 0, true});
  }
  if (std::none_of(all.begin(), all.end(), [](auto &s) { return s.main; })) all[0].main = true;
  // The room the panels leave: each says how much of an edge it takes.
  int W = DisplayWidth(l.d, DefaultScreen(l.d)), H = DisplayHeight(l.d, DefaultScreen(l.d));
  std::vector<std::vector<long>> struts;
  for (long c : longs(l.d, l.root, "_NET_CLIENT_LIST", XA_WINDOW)) {
    auto s = longs(l.d, (Window)c, "_NET_WM_STRUT_PARTIAL", XA_CARDINAL);
    if (s.size() >= 12) struts.push_back(s);
  }
  auto area = longs(l.d, l.root, "_NET_WORKAREA", XA_CARDINAL), now = longs(l.d, l.root, "_NET_CURRENT_DESKTOP", XA_CARDINAL);
  for (auto &s : all) {
    Box b{s.x, s.y, s.width, s.height};
    for (auto &p : struts) {
      if (p[0] > s.x && p[4] < s.y + s.height && p[5] >= s.y && p[0] < s.x + s.width) b = b.cut({(int)p[0], INT_MIN / 4, INT_MAX / 2, INT_MAX / 2});
      if (p[1] > W - s.x - s.width && p[6] < s.y + s.height && p[7] >= s.y && W - p[1] > s.x) b.w = std::min(b.w, (int)(W - p[1]) - b.x);
      if (p[2] > s.y && p[8] < s.x + s.width && p[9] >= s.x && p[2] < s.y + s.height) b = b.cut({INT_MIN / 4, (int)p[2], INT_MAX / 2, INT_MAX / 2});
      if (p[3] > H - s.y - s.height && p[10] < s.x + s.width && p[11] >= s.x && H - p[3] > s.y) b.h = std::min(b.h, (int)(H - p[3]) - b.y);
    }
    size_t at = now.empty() ? 0 : (size_t)now[0] * 4;
    if (all.size() == 1 && struts.empty() && area.size() >= at + 4) b = b.cut({(int)area[at], (int)area[at + 1], (int)area[at + 2], (int)area[at + 3]});
    if (b.empty()) b = {s.x, s.y, s.width, s.height};
    s.work_x = b.x, s.work_y = b.y, s.work_width = b.w, s.work_height = b.h;
  }
  int32_t count = std::min(most, (int32_t)all.size());
  std::copy_n(all.begin(), count, out);
  return count;
}

double hv_scale(void) {
  if (gnome::on()) return std::max(1.0, gnome::unit());
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d) return 1;
  // The resources as they are now, not as they were when the connection was opened.
  std::string all = text(l.d, l.root, "RESOURCE_MANAGER");
  double dpi = 0;
  if (auto at = all.find("Xft.dpi:"); at != std::string::npos) dpi = atof(all.c_str() + at + 8);
  if (dpi < 48 || dpi > 768) {
    const char *said = getenv("GDK_SCALE");
    dpi = said && atof(said) > 0 ? atof(said) * 96 : 96;
  }
  return std::max(1.0, dpi / 96);
}

int32_t hv_windows(hv_window *out, int32_t most, bool minimized) {
  if (gnome::on()) {
    auto all = gnome::windows(minimized);
    int32_t n = std::min(most, (int32_t)all.size());
    std::copy_n(all.begin(), n, out);
    return n;
  }
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d) return 0;
  auto all = shown(l.d, l.root, minimized);
  int32_t n = 0;
  for (auto &s : all)
    if (n < most) out[n++] = s.info;
  return n;
}

bool hv_window_get(uint32_t id, hv_window *out) {
  if (gnome::on() && !alone(id)) return gnome::window(id, out);
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d || !id) return false;
  for (auto &s : shown(l.d, l.root, true))
    if (s.info.id == id) {
      *out = s.info;
      return true;
    }
  return false;
}

int32_t hv_window_title(uint32_t id, char *out, int32_t room) {
  if (gnome::on()) return give(gnome::title(id), out, room);
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d || !id) return 0;
  std::string s = text(l.d, id, "_NET_WM_NAME");
  if (s.empty()) s = text(l.d, id, "WM_NAME");
  return give(s, out, room);
}
int32_t hv_window_class(uint32_t id, char *out, int32_t room) {
  if (gnome::on()) return give(gnome::named(id), out, room);
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d || !id) return 0;
  // Two words: the instance, then the class.
  std::string s = text(l.d, id, "WM_CLASS");
  while (!s.empty() && s.back() == 0) s.pop_back();
  auto cut = s.find('\0');
  return give(cut == std::string::npos ? s : s.substr(cut + 1), out, room);
}

uint32_t hv_window_front(void) {
  if (gnome::on()) return gnome::front();
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d) return 0;
  Window focus = 0;
  int revert;
  XGetInputFocus(l.d, &focus, &revert);
  // One of Hover's own takes the keyboard without telling the window manager.
  if (focus > 1 && own(focus)) return (uint32_t)focus;
  auto active = longs(l.d, l.root, "_NET_ACTIVE_WINDOW", XA_WINDOW);
  if (!active.empty() && active[0]) return (uint32_t)active[0];
  if (!active.empty() || focus <= 1) return 0;
  for (auto &s : shown(l.d, l.root, false))
    if (s.info.id == focus || s.top == focus) return s.info.id;
  return 0;
}

static void tell(Display *d, Window root, Window w, const char *what, long a, long b = 0, long c = 0) {
  XEvent e = {};
  e.xclient.type = ClientMessage;
  e.xclient.window = w;
  e.xclient.message_type = atom(d, what);
  e.xclient.format = 32;
  e.xclient.data.l[0] = a, e.xclient.data.l[1] = b, e.xclient.data.l[2] = c;
  XSendEvent(d, root, False, SubstructureRedirectMask | SubstructureNotifyMask, &e);
  XFlush(d);
}

void hv_window_activate(uint32_t id) {
  if (gnome::on() && !alone(id)) return gnome::activate(id);
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d) return;
  if (longs(l.d, l.root, "_NET_SUPPORTED", XA_ATOM).empty()) {
    XMapRaised(l.d, id);
    XSetInputFocus(l.d, id, RevertToParent, CurrentTime);
    XFlush(l.d);
    return;
  }
  // 2: as a taskbar asks, for the user.
  tell(l.d, l.root, id, "_NET_ACTIVE_WINDOW", 2, CurrentTime);
  // Hover's field takes the keyboard without telling the window manager. After a menu was closed, xfwm4 thinks that this window still has
  // it, and does nothing.
  Window focus = 0;
  int revert;
  XGetInputFocus(l.d, &focus, &revert);
  auto active = longs(l.d, l.root, "_NET_ACTIVE_WINDOW", XA_WINDOW);
  if ((focus <= 1 || own(focus)) && !active.empty() && active[0] == (long)id) {
    XSetInputFocus(l.d, id, RevertToParent, CurrentTime);
    XFlush(l.d);
  }
}
void hv_window_minimize(uint32_t id) {
  if (gnome::on()) return gnome::minimize(id);
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d) return;
  XIconifyWindow(l.d, id, DefaultScreen(l.d));
  XFlush(l.d);
}
void hv_window_place(uint32_t id, int32_t x, int32_t y, int32_t w, int32_t h, bool move, bool size) {
  if (gnome::on()) return gnome::place(id, {x, y, w, h}, move, size);
  auto &l = ask();
  std::lock_guard g(l.lock);
  XWindowAttributes a;
  if (!l.d || !XGetWindowAttributes(l.d, id, &a)) return;
  auto states = longs(l.d, id, "_NET_WM_STATE", XA_ATOM);
  Atom wide = atom(l.d, "_NET_WM_STATE_MAXIMIZED_HORZ"), tall = atom(l.d, "_NET_WM_STATE_MAXIMIZED_VERT");
  if (std::find(states.begin(), states.end(), (long)wide) != states.end() || std::find(states.begin(), states.end(), (long)tall) != states.end())
    tell(l.d, l.root, id, "_NET_WM_STATE", 0, (long)wide, (long)tall);
  auto frame = longs(l.d, id, "_NET_FRAME_EXTENTS", XA_CARDINAL), shadow = longs(l.d, id, "_GTK_FRAME_EXTENTS", XA_CARDINAL);
  int fl = 0, fr = 0, ft = 0, fb = 0;
  if (shadow.size() == 4) {
    // Its place is told with its own shadow in it.
    x -= (int)shadow[0], y -= (int)shadow[2];
    fl = -(int)shadow[0], fr = -(int)shadow[1], ft = -(int)shadow[2], fb = -(int)shadow[3];
  } else if (frame.size() == 4) {
    fl = (int)frame[0], fr = (int)frame[1], ft = (int)frame[2], fb = (int)frame[3];
  }
  if (move) XMoveWindow(l.d, id, x, y);
  if (size) XResizeWindow(l.d, id, (unsigned)std::max(1, w - fl - fr), (unsigned)std::max(1, h - ft - fb));
  XFlush(l.d);
}

/// systemd says it for GNOME and KDE; the screen savers' own interface for the others. Asked once a second at most.
bool hv_locked(void) {
  static std::mutex m;
  static gint64 at = 0;
  static bool last = false;
  std::lock_guard g(m);
  gint64 now = g_get_monotonic_time();
  if (at && now - at < 500'000) return last;
  at = now;
  bool locked = false;
  if (GDBusConnection *bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr)) {
    const char *session = getenv("XDG_SESSION_ID");
    std::string path;
    if (session) {
      if (GVariant *v = g_dbus_connection_call_sync(bus, "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "GetSession",
                                                    g_variant_new("(s)", session), G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 300, nullptr, nullptr)) {
        const char *p;
        g_variant_get(v, "(&o)", &p);
        path = p;
        g_variant_unref(v);
      }
    }
    if (!path.empty()) {
      if (GVariant *v = g_dbus_connection_call_sync(bus, "org.freedesktop.login1", path.c_str(), "org.freedesktop.DBus.Properties", "Get",
                                                    g_variant_new("(ss)", "org.freedesktop.login1.Session", "LockedHint"), G_VARIANT_TYPE("(v)"),
                                                    G_DBUS_CALL_FLAGS_NONE, 300, nullptr, nullptr)) {
        GVariant *inner;
        g_variant_get(v, "(v)", &inner);
        locked = g_variant_is_of_type(inner, G_VARIANT_TYPE_BOOLEAN) && g_variant_get_boolean(inner);
        g_variant_unref(inner);
        g_variant_unref(v);
      }
    }
    g_object_unref(bus);
  }
  if (!locked) {
    if (GDBusConnection *bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr)) {
      for (const char *name : {"org.gnome.ScreenSaver", "org.freedesktop.ScreenSaver", "org.cinnamon.ScreenSaver", "org.mate.ScreenSaver"}) {
        std::string path = "/" + std::string(name);
        std::replace(path.begin(), path.end(), '.', '/');
        GVariant *v = g_dbus_connection_call_sync(bus, name, path.c_str(), name, "GetActive", nullptr, G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, 300,
                                                  nullptr, nullptr);
        if (!v) continue;
        gboolean on = FALSE;
        g_variant_get(v, "(b)", &on);
        g_variant_unref(v);
        locked = on;
        break;
      }
      g_object_unref(bus);
    }
  }
  return last = locked;
}

int32_t hv_process_path(int32_t pid, char *out, int32_t room) {
  char link[64], path[PATH_MAX];
  snprintf(link, sizeof link, "/proc/%d/exe", pid);
  ssize_t n = readlink(link, path, sizeof path - 1);
  if (n <= 0) return 0;
  std::string s(path, (size_t)n);
  if (auto cut = s.rfind(" (deleted)"); cut != std::string::npos && cut + 10 == s.size()) s.resize(cut);
  return give(s, out, room);
}
uint64_t hv_process_started(int32_t pid) {
  std::ifstream f("/proc/" + std::to_string(pid) + "/stat");
  std::string all;
  if (!std::getline(f, all)) return 0;
  // The name may hold spaces and brackets: what follows the last one is counted.
  auto end = all.rfind(')');
  if (end == std::string::npos) return 0;
  std::istringstream rest(all.substr(end + 2));
  std::string word;
  uint64_t started = 0;
  for (int i = 0; rest >> word; i++) {
    if (i == 0 && (word == "Z" || word == "X")) return 0;
    if (i == 19) { started = strtoull(word.c_str(), nullptr, 10); break; }
  }
  return started ? started : 1;
}
