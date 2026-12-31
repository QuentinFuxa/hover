// ax.h over AT-SPI, the accessibility of Linux' desktops. Spoken to directly on its bus: its own library can only be used by one thread,
// and does not tell an element that is gone from a program that does not answer.
#include "ax.h"

#include <atspi/atspi-constants.h>
#include <gio/gio.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include "gnome.h"

struct HVElement {
  std::atomic<int> refs{1};
  std::string bus, path;
};

namespace {

const char *A = "org.a11y.atspi.Accessible", *C = "org.a11y.atspi.Component", *T = "org.a11y.atspi.Text", *P = "org.freedesktop.DBus.Properties";
// Newer than the headers of some Linux.
constexpr uint32_t role_switch = 130;
std::atomic<int> patience{1500};
std::mutex focus_lock;
std::string focus_bus, focus_path;

void listen(GDBusConnection *bus);

GDBusConnection *bus() {
  static std::mutex m;
  static GDBusConnection *made = nullptr;
  std::lock_guard g(m);
  if (made && !g_dbus_connection_is_closed(made)) return made;
  if (made) g_object_unref(made);
  made = nullptr;
  std::string address;
  if (const char *said = getenv("AT_SPI_BUS_ADDRESS")) address = said;
  GDBusConnection *session = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (session) {
    // Programs only describe themselves when somebody listens; browsers, only for a screen reader.
    for (auto name : {"IsEnabled", "ScreenReaderEnabled"}) {
      auto r = g_dbus_connection_call_sync(session, "org.a11y.Bus", "/org/a11y/bus", P, "Set", g_variant_new("(ssv)", "org.a11y.Status", name, g_variant_new_boolean(TRUE)),
                                           nullptr, G_DBUS_CALL_FLAGS_NONE, 3000, nullptr, nullptr);
      if (r) g_variant_unref(r);
    }
    if (address.empty()) {
      auto r = g_dbus_connection_call_sync(session, "org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus", "GetAddress", nullptr, G_VARIANT_TYPE("(s)"),
                                           G_DBUS_CALL_FLAGS_NONE, 3000, nullptr, nullptr);
      if (r) {
        const char *s;
        g_variant_get(r, "(&s)", &s);
        address = s;
        g_variant_unref(r);
      }
    }
    g_object_unref(session);
  }
  if (address.empty()) return nullptr;
  made = g_dbus_connection_new_for_address_sync(
      address.c_str(), (GDBusConnectionFlags)(G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT | G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION), nullptr, nullptr, nullptr);
  if (made) {
    g_dbus_connection_set_exit_on_close(made, FALSE);
    listen(made);
  }
  return made;
}

HVStatus status_of(GError *e) {
  if (!e) return HV_OK;
  char *name = g_dbus_error_get_remote_error(e);
  std::string n = name ? name : "";
  g_free(name);
  HVStatus s = HV_UNREADABLE;
  auto ends = [&](const char *t) { return n.size() >= strlen(t) && n.compare(n.size() - strlen(t), std::string::npos, t) == 0; };
  if (ends("UnknownObject") || ends("ServiceUnknown") || ends("NameHasNoOwner") || ends("Disconnected")) s = HV_GONE;
  // Some programs say so of an object that is gone, others of a thing it does not have. Asked again by `call`.
  if (ends("UnknownInterface") || ends("UnknownProperty") || ends("InvalidArgs") || ends("NotSupported") || ends("UnknownMethod")) s = HV_NONE;
  return s;
}

/// An answer, freed by itself.
struct Answer {
  GVariant *v = nullptr;
  HVStatus status = HV_UNREADABLE;
  Answer() = default;
  Answer(Answer &&o) noexcept : v(o.v), status(o.status) { o.v = nullptr; }
  Answer &operator=(Answer &&o) noexcept {
    std::swap(v, o.v), std::swap(status, o.status);
    return *this;
  }
  ~Answer() { if (v) g_variant_unref(v); }
  explicit operator bool() const { return status == HV_OK && v; }
};
struct Question {
  const char *interface, *method;
  GVariant *arguments = nullptr;
};
/// Several questions to one element at once: the time of one.
std::vector<Answer> ask(const std::string &to, const std::string &path, const std::vector<Question> &questions) {
  std::vector<Answer> out(questions.size());
  auto b = bus();
  if (!b || to.empty()) {
    for (auto &q : questions) if (q.arguments) g_variant_unref(g_variant_ref_sink(q.arguments));
    return out;
  }
  auto context = g_main_context_new();
  g_main_context_push_thread_default(context);
  struct Wait {
    Answer *to;
    int *left;
  };
  int left = (int)questions.size();
  std::vector<Wait> waits(questions.size());
  for (size_t i = 0; i < questions.size(); i++) {
    waits[i] = {&out[i], &left};
    g_dbus_connection_call(b, to.c_str(), path.c_str(), questions[i].interface, questions[i].method, questions[i].arguments, nullptr,
                           G_DBUS_CALL_FLAGS_NO_AUTO_START, patience, nullptr,
                           [](GObject *source, GAsyncResult *result, gpointer p) {
                             auto w = (Wait *)p;
                             GError *e = nullptr;
                             w->to->v = g_dbus_connection_call_finish((GDBusConnection *)source, result, &e);
                             w->to->status = status_of(e);
                             if (e) g_error_free(e);
                             --*w->left;
                           },
                           &waits[i]);
  }
  while (left > 0) g_main_context_iteration(context, TRUE);
  g_main_context_pop_thread_default(context);
  g_main_context_unref(context);
  return out;
}
Answer ask(HVElement *e, const char *interface, const char *method, GVariant *arguments = nullptr) {
  return std::move(ask(e->bus, e->path, {{interface, method, arguments}})[0]);
}
Question property(const char *interface, const char *name) { return {P, "Get", g_variant_new("(ss)", interface, name)}; }

std::string said(const Answer &a) {
  if (!a) return "";
  GVariant *in = nullptr;
  std::string out;
  if (g_variant_is_of_type(a.v, G_VARIANT_TYPE("(v)"))) g_variant_get(a.v, "(v)", &in);
  else if (g_variant_is_of_type(a.v, G_VARIANT_TYPE("(s)"))) in = g_variant_get_child_value(a.v, 0);
  if (in && g_variant_is_of_type(in, G_VARIANT_TYPE_STRING)) out = g_variant_get_string(in, nullptr);
  if (in) g_variant_unref(in);
  return out;
}
double number(const Answer &a, double other) {
  GVariant *in = nullptr;
  if (!a || !g_variant_is_of_type(a.v, G_VARIANT_TYPE("(v)"))) return other;
  g_variant_get(a.v, "(v)", &in);
  double out = g_variant_is_of_type(in, G_VARIANT_TYPE_DOUBLE) ? g_variant_get_double(in) : g_variant_is_of_type(in, G_VARIANT_TYPE_INT32) ? g_variant_get_int32(in) : other;
  g_variant_unref(in);
  return out;
}
HVElement *made(const char *bus, const char *path) {
  auto e = new HVElement;
  e->bus = bus, e->path = path;
  return e;
}
HVElement *reference(GVariant *v) {
  const char *b = "", *p = "";
  g_variant_get(v, "(&s&o)", &b, &p);
  if (!*b || strstr(p, "/null")) return nullptr;
  return made(b, p);
}
/// Not those of a sheet: LibreOffice says it has two billion cells, and would make every one of them before it answers, frozen until its
/// memory is full. `hv_ax_at` still finds the one at a place.
std::vector<HVElement *> children(HVElement *e, HVStatus &status) {
  constexpr int most = 5000, endless = 50000;
  std::vector<HVElement *> out;
  auto count = std::move(ask(e->bus, e->path, {property(A, "ChildCount")})[0]);
  // One that does not answer is not made to wait twice.
  if (count.status == HV_UNREADABLE) return status = HV_UNREADABLE, out;
  if (double n = number(count, 0); n < 0 || n > endless) return status = HV_OK, out;
  auto a = ask(e, A, "GetChildren");
  status = a.status;
  if (!a || !g_variant_is_of_type(a.v, G_VARIANT_TYPE("(a(so))"))) return out;
  GVariant *list = g_variant_get_child_value(a.v, 0);
  for (gsize i = 0, n = std::min<gsize>(g_variant_n_children(list), most); i < n; i++) {
    GVariant *one = g_variant_get_child_value(list, i);
    if (auto c = reference(one)) out.push_back(c);
    g_variant_unref(one);
  }
  g_variant_unref(list);
  return out;
}
/// Lets go of all but one.
HVElement *keep(std::vector<HVElement *> &all, size_t which) {
  HVElement *kept = nullptr;
  for (size_t i = 0; i < all.size(); i++) i == which ? (void)(kept = all[i]) : hv_ax_release(all[i]);
  all.clear();
  return kept;
}

uint64_t states(const Answer &a) {
  if (!a || !g_variant_is_of_type(a.v, G_VARIANT_TYPE("(au)"))) return 0;
  GVariant *list = g_variant_get_child_value(a.v, 0);
  uint64_t out = 0;
  gsize n = 0;
  auto v = (const uint32_t *)g_variant_get_fixed_array(list, &n, 4);
  for (gsize i = 0; i < n && i < 2; i++) out |= (uint64_t)v[i] << 32 * i;
  g_variant_unref(list);
  return out;
}
bool has(uint64_t s, int bit) { return s >> bit & 1; }

int pid_of(const std::string &name) {
  static std::mutex m;
  static std::map<std::string, int> known;
  {
    std::lock_guard g(m);
    auto it = known.find(name);
    if (it != known.end()) return it->second;
  }
  auto a = std::move(ask("org.freedesktop.DBus", "/org/freedesktop/DBus", {{"org.freedesktop.DBus", "GetConnectionUnixProcessID", g_variant_new("(s)", name.c_str())}})[0]);
  if (!a) return 0;
  guint32 pid = 0;
  g_variant_get(a.v, "(u)", &pid);
  std::lock_guard g(m);
  // A name is never given twice in the life of the bus.
  known[name] = (int)pid;
  return (int)pid;
}
/// GTK 4 only knows places inside its window.
bool gtk4(const std::string &name) {
  static std::mutex m;
  static std::map<std::string, bool> known;
  {
    std::lock_guard g(m);
    auto it = known.find(name);
    if (it != known.end()) return it->second;
  }
  auto a = ask(name, "/org/a11y/atspi/accessible/root", {property("org.a11y.atspi.Application", "ToolkitName"), property("org.a11y.atspi.Application", "Version"),
                                                         property("org.a11y.atspi.Application", "ToolkitVersion")});
  if (a[0].status == HV_UNREADABLE) return false;
  auto version = said(a[2]).empty() ? said(a[1]) : said(a[2]);
  bool is = strcasecmp(said(a[0]).c_str(), "gtk") == 0 && atoi(version.c_str()) >= 4;
  std::lock_guard g(m);
  return known[name] = is;
}

/// No program of Wayland knows where its window is.
bool wayland(const std::string &name) {
  if (!gnome::on()) return false;
  int pid = pid_of(name);
  bool any = false, x11 = false;
  for (auto &w : gnome::windows(true))
    if (w.pid == pid) (w.native ? any : x11) = true;
  return any || !x11;
}
bool local_places(const std::string &name) { return wayland(name) || gtk4(name); }

struct Box {
  double x = 0, y = 0, w = 0, h = 0;
};
/// From the places inside a window to those of the desktop.
struct Inside {
  double x, y, k;
};
Inside inside(const std::string &name, const hv_window &w) {
  if (!wayland(name)) return {(double)w.x, (double)w.y, 1};
  // GTK 4 counts from its frame, the others from the shadow they draw.
  return gtk4(name) ? Inside{(double)w.x, (double)w.y, gnome::unit()} : Inside{(double)w.inner_x, (double)w.inner_y, gnome::unit()};
}
Question extents(const std::string &bus) { return {C, "GetExtents", g_variant_new("(u)", local_places(bus) ? 1u : 0u)}; }
Box box(const Answer &a) {
  if (!a || !g_variant_is_of_type(a.v, G_VARIANT_TYPE("((iiii))"))) return {};
  int x, y, w, h;
  g_variant_get(a.v, "((iiii))", &x, &y, &w, &h);
  if (w <= 0 || h <= 0 || x == INT32_MIN || y == INT32_MIN) return {};
  return {(double)x, (double)y, (double)w, (double)h};
}

bool top_role(uint32_t r) { return r == ATSPI_ROLE_FRAME || r == ATSPI_ROLE_WINDOW || r == ATSPI_ROLE_DIALOG || r == ATSPI_ROLE_ALERT || r == ATSPI_ROLE_FILE_CHOOSER || r == ATSPI_ROLE_COLOR_CHOOSER; }

std::vector<hv_window> desktop() {
  std::vector<hv_window> all(400);
  all.resize((size_t)hv_windows(all.data(), (int32_t)all.size(), true));
  return all;
}
std::string title(uint32_t id) {
  char out[1024];
  hv_window_title(id, out, sizeof out);
  return out;
}
/// How well a window of the desktop fits what a program says of one of its own; 0 for not at all.
int fit(const hv_window &w, const std::string &named, const Box &at, bool placed) {
  int s = 0;
  if (!named.empty() && title(w.id) == named) s += 4;
  if (!placed && at.w > 0) {
    // A menu has no name: its size tells it from the window it belongs to.
    double k = w.native ? gnome::unit() : 1, room = 64 * k;
    if (std::abs(at.w * k - w.width) < room && std::abs(at.h * k - w.height) < room) s += 1;
  }
  if (placed && at.w > 0) {
    double off = std::abs(at.x - w.x) + std::abs(at.y - w.y) + std::abs(at.w - w.width) + std::abs(at.h - w.height);
    // With or without its frame and its shadow.
    if (off < 8) s += 4;
    else if (off < 260 && w.x + w.width / 2 >= at.x && w.x + w.width / 2 <= at.x + at.w && w.y + w.height / 2 >= at.y && w.y + w.height / 2 <= at.y + at.h) s += 2;
  }
  return s;
}
/// The window of the desktop that this frame of a program is.
bool window_of(int pid, const std::string &named, const Box &at, bool placed, hv_window *out) {
  int best = 0, mine = 0;
  hv_window only{};
  for (auto &w : desktop()) {
    if (w.pid != pid || w.desktop) continue;
    mine++, only = w;
    if (int s = fit(w, named, at, placed); s > best) best = s, *out = w;
  }
  if (!best && mine == 1) return *out = only, true;
  return best > 0;
}
/// The frame around an element, then the place of its window.
bool origin(HVElement *e, Inside *out) {
  std::string path = e->path;
  for (int i = 0; i < 64; i++) {
    auto a = ask(e->bus, path, {{A, "GetRole"}, property(A, "Parent"), property(A, "Name"), extents(e->bus)});
    if (!a[0] || !a[1]) return false;
    guint32 role = 0;
    g_variant_get(a[0].v, "(u)", &role);
    hv_window w;
    // A dialog inside a page is no window: its page is in one.
    if (top_role(role) && window_of(pid_of(e->bus), said(a[2]), box(a[3]), false, &w)) return *out = inside(e->bus, w), true;
    GVariant *in = nullptr;
    g_variant_get(a[1].v, "(v)", &in);
    const char *b, *p;
    g_variant_get(in, "(&s&o)", &b, &p);
    path = p;
    g_variant_unref(in);
    if (path.find("/null") != std::string::npos) return false;
  }
  return false;
}

int32_t type_of(uint32_t role, uint64_t s) {
  switch (role) {
    case ATSPI_ROLE_PUSH_BUTTON: case ATSPI_ROLE_TOGGLE_BUTTON: case ATSPI_ROLE_PUSH_BUTTON_MENU: return 50000;
    case ATSPI_ROLE_CALENDAR: return 50001;
    case ATSPI_ROLE_CHECK_BOX: case role_switch: return 50002;
    case ATSPI_ROLE_COMBO_BOX: return 50003;
    case ATSPI_ROLE_ENTRY: case ATSPI_ROLE_PASSWORD_TEXT: case ATSPI_ROLE_EDITBAR: case ATSPI_ROLE_TERMINAL: return 50004;
    case ATSPI_ROLE_TEXT: return has(s, ATSPI_STATE_EDITABLE) || has(s, ATSPI_STATE_FOCUSABLE) ? 50004 : 50020;
    case ATSPI_ROLE_LINK: return 50005;
    case ATSPI_ROLE_IMAGE: case ATSPI_ROLE_ICON: case ATSPI_ROLE_CANVAS: case ATSPI_ROLE_CHART: return 50006;
    case ATSPI_ROLE_LIST_ITEM: case ATSPI_ROLE_DESKTOP_ICON: return 50007;
    case ATSPI_ROLE_LIST: case ATSPI_ROLE_LIST_BOX: case ATSPI_ROLE_DESCRIPTION_LIST: return 50008;
    case ATSPI_ROLE_MENU: return has(s, ATSPI_STATE_EXPANDABLE) || has(s, ATSPI_STATE_SELECTABLE) ? 50011 : 50009;
    case ATSPI_ROLE_POPUP_MENU: return 50009;
    case ATSPI_ROLE_MENU_BAR: return 50010;
    case ATSPI_ROLE_MENU_ITEM: case ATSPI_ROLE_CHECK_MENU_ITEM: case ATSPI_ROLE_RADIO_MENU_ITEM: case ATSPI_ROLE_TEAROFF_MENU_ITEM: return 50011;
    case ATSPI_ROLE_PROGRESS_BAR: case ATSPI_ROLE_LEVEL_BAR: case ATSPI_ROLE_RATING: return 50012;
    case ATSPI_ROLE_RADIO_BUTTON: return 50013;
    case ATSPI_ROLE_SCROLL_BAR: return 50014;
    case ATSPI_ROLE_SLIDER: case ATSPI_ROLE_DIAL: return 50015;
    case ATSPI_ROLE_SPIN_BUTTON: return 50016;
    case ATSPI_ROLE_STATUS_BAR: return 50017;
    case ATSPI_ROLE_PAGE_TAB_LIST: return 50018;
    case ATSPI_ROLE_PAGE_TAB: return 50019;
    case ATSPI_ROLE_LABEL: case ATSPI_ROLE_STATIC: case ATSPI_ROLE_CAPTION: case ATSPI_ROLE_ACCELERATOR_LABEL: return 50020;
    case ATSPI_ROLE_TOOL_BAR: return 50021;
    case ATSPI_ROLE_TOOL_TIP: return 50022;
    case ATSPI_ROLE_TREE: return 50023;
    case ATSPI_ROLE_TREE_ITEM: return 50024;
    case ATSPI_ROLE_TABLE_ROW: return 50029;
    case ATSPI_ROLE_TABLE: case ATSPI_ROLE_TREE_TABLE: return 50028;
    case ATSPI_ROLE_TABLE_CELL: return 50007;
    case ATSPI_ROLE_TABLE_COLUMN_HEADER: case ATSPI_ROLE_COLUMN_HEADER: case ATSPI_ROLE_TABLE_ROW_HEADER: case ATSPI_ROLE_ROW_HEADER: return 50035;
    case ATSPI_ROLE_DOCUMENT_WEB: case ATSPI_ROLE_DOCUMENT_FRAME: case ATSPI_ROLE_DOCUMENT_TEXT: case ATSPI_ROLE_DOCUMENT_SPREADSHEET:
    case ATSPI_ROLE_DOCUMENT_PRESENTATION: case ATSPI_ROLE_DOCUMENT_EMAIL: return 50030;
    case ATSPI_ROLE_FRAME: case ATSPI_ROLE_WINDOW: case ATSPI_ROLE_DIALOG: case ATSPI_ROLE_ALERT: case ATSPI_ROLE_FILE_CHOOSER: case ATSPI_ROLE_COLOR_CHOOSER: return 50032;
    case ATSPI_ROLE_TITLE_BAR: return 50037;
    case ATSPI_ROLE_SEPARATOR: return 50038;
    default: return 50026;
  }
}

uint16_t *wide(const std::string &s) {
  glong n = 0;
  auto made = g_utf8_to_utf16(s.data(), (glong)s.size(), nullptr, &n, nullptr);
  auto out = (uint16_t *)calloc((size_t)n + 1, 2);
  if (made && out) memcpy(out, made, (size_t)n * 2);
  g_free(made);
  return out;
}
/// Places in a text are counted in letters here, and in halves of a pair there.
int letters(const std::string &s, int units) {
  int n = 0;
  for (const char *p = s.c_str(); *p && units > 0; p = g_utf8_next_char(p), n++) units -= g_utf8_get_char(p) > 0xFFFF ? 2 : 1;
  return n;
}
int units(const std::string &s, int letters) {
  int n = 0;
  for (const char *p = s.c_str(); *p && letters-- > 0; p = g_utf8_next_char(p)) n += g_utf8_get_char(p) > 0xFFFF ? 2 : 1;
  return n;
}
Answer whole(HVElement *e) { return ask(e, T, "GetText", g_variant_new("(ii)", 0, -1)); }

struct Kind {
  uint32_t role = 0;
  uint64_t states = 0;
};
HVStatus kind(HVElement *e, Kind *k) {
  auto a = ask(e->bus, e->path, {{A, "GetRole"}, {A, "GetState"}});
  if (!a[0]) return a[0].status == HV_NONE ? HV_GONE : a[0].status;
  if (!a[1]) return a[1].status == HV_NONE ? HV_GONE : a[1].status;
  g_variant_get(a[0].v, "(u)", &k->role);
  k->states = states(a[1]);
  return has(k->states, ATSPI_STATE_DEFUNCT) ? HV_GONE : HV_OK;
}

/// Follows the keyboard: no question tells which element has it.
void listen(GDBusConnection *b) {
  g_object_ref(b);
  std::thread([b] {
    auto context = g_main_context_new();
    g_main_context_push_thread_default(context);
    for (auto name : {"object:state-changed:focused", "window:activate"}) {
      auto r = g_dbus_connection_call_sync(b, "org.a11y.atspi.Registry", "/org/a11y/atspi/registry", "org.a11y.atspi.Registry", "RegisterEvent",
                                           g_variant_new("(sass)", name, nullptr, ""), nullptr, G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, nullptr);
      if (r) g_variant_unref(r);
    }
    g_dbus_connection_signal_subscribe(
        b, nullptr, "org.a11y.atspi.Event.Object", "StateChanged", nullptr, "focused", G_DBUS_SIGNAL_FLAGS_NONE,
        [](GDBusConnection *, const gchar *sender, const gchar *path, const gchar *, const gchar *, GVariant *v, gpointer) {
          const char *what;
          gint32 on = 0;
          g_variant_get_child(v, 0, "&s", &what);
          g_variant_get_child(v, 1, "i", &on);
          std::lock_guard g(focus_lock);
          if (on) focus_bus = sender, focus_path = path;
          else if (focus_bus == sender && focus_path == path) focus_bus.clear();
        },
        nullptr, nullptr);
    while (!g_dbus_connection_is_closed(b)) g_main_context_iteration(context, TRUE);
    g_main_context_pop_thread_default(context);
    g_main_context_unref(context);
    g_object_unref(b);
  }).detach();
}

}  // namespace

bool hv_ax_start(void) { return bus() != nullptr; }
void hv_ax_timeout(uint32_t ms) { patience = (int)std::max(1u, ms); }
void hv_ax_retain(HVElement *e) { ++e->refs; }
void hv_ax_release(HVElement *e) { if (e && --e->refs == 0) delete e; }
bool hv_ax_same(HVElement *a, HVElement *b) { return a->path == b->path && a->bus == b->bus; }
void hv_free(void *p) { free(p); }

HVStatus hv_ax_window(int64_t id, HVElement **out) {
  *out = nullptr;
  hv_window w;
  if (!hv_window_get((uint32_t)id, &w)) return HV_GONE;
  HVElement root;
  root.bus = "org.a11y.atspi.Registry", root.path = "/org/a11y/atspi/accessible/root";
  HVStatus status;
  auto apps = children(&root, status);
  if (status != HV_OK) return HV_UNREADABLE;
  int best = -1;
  HVStatus answer = HV_NONE;
  for (auto app : apps) {
    if (pid_of(app->bus) == w.pid) {
      auto frames = children(app, status);
      if (status != HV_OK) answer = HV_UNREADABLE;
      for (size_t i = 0; i < frames.size(); i++) {
        auto a = ask(frames[i]->bus, frames[i]->path, {property(A, "Name"), extents(frames[i]->bus)});
        int s = fit(w, said(a[0]), box(a[1]), !local_places(frames[i]->bus));
        // With one window there is no mistaking it.
        if (frames.size() == 1) s++;
        if (s > best && s > 0) {
          best = s;
          if (*out) hv_ax_release(*out);
          *out = frames[i];
          hv_ax_retain(*out);
        }
      }
      keep(frames, SIZE_MAX);
    }
  }
  keep(apps, SIZE_MAX);
  // Its program describes nothing of itself: nothing is known of what it shows.
  return *out ? HV_OK : answer == HV_NONE ? HV_UNREADABLE : answer;
}

/// What a container shows at a point, for those that answer for themselves alone: the tabs of GTK 3 do not say what is under them.
static HVElement *within(HVElement *e, double x, double y, int depth = 0) {
  HVStatus status;
  auto all = children(e, status);
  HVElement *found = nullptr;
  // The last ones are drawn over the others.
  for (size_t i = all.size(), tried = 0; i-- > 0 && !found && tried < 60; tried++) {
    auto a = ask(all[i]->bus, all[i]->path, {{A, "GetRole"}, {A, "GetState"}, extents(all[i]->bus)});
    if (!a[0] || !has(states(a[1]), ATSPI_STATE_SHOWING)) continue;
    guint32 role = 0;
    g_variant_get(a[0].v, "(u)", &role);
    auto b = box(a[2]);
    if (b.w > 0 && x >= b.x && y >= b.y && x < b.x + b.w && y < b.y + b.h) {
      found = all[i];
      hv_ax_retain(found);
    } else if (role == ATSPI_ROLE_PAGE_TAB && depth < 1 && has(states(a[1]), ATSPI_STATE_SELECTED)) {
      found = within(all[i], x, y, depth + 1);
    }
  }
  keep(all, SIZE_MAX);
  return found;
}

HVStatus hv_ax_at(double x, double y, HVElement **out) {
  *out = nullptr;
  for (auto &w : desktop()) {
    if (w.minimized || w.through || x < w.x || y < w.y || x >= w.x + w.width || y >= w.y + w.height) continue;
    if (w.desktop) return HV_NONE;
    HVElement *at = nullptr;
    auto status = hv_ax_window(w.id, &at);
    if (status != HV_OK) return status;
    bool local = local_places(at->bus);
    auto in = local ? inside(at->bus, w) : Inside{0, 0, 1};
    double px = (x - in.x) / in.k, py = (y - in.y) / in.k;
    for (int i = 0; i < 60; i++) {
      auto a = ask(at, C, "GetAccessibleAtPoint", g_variant_new("(iiu)", (int)px, (int)py, local ? 1u : 0u));
      HVElement *next = nullptr;
      if (a && g_variant_is_of_type(a.v, G_VARIANT_TYPE("((so))"))) {
        GVariant *one = g_variant_get_child_value(a.v, 0);
        next = reference(one);
        g_variant_unref(one);
      }
      if (next && hv_ax_same(next, at)) hv_ax_release(next), next = nullptr;
      if (!next) next = within(at, px, py);
      if (!next) break;
      hv_ax_release(at);
      at = next;
    }
    *out = at;
    return HV_OK;
  }
  return HV_NONE;
}

HVStatus hv_ax_focused(HVElement **out) {
  *out = nullptr;
  if (!bus()) return HV_UNREADABLE;
  uint32_t front = hv_window_front();
  hv_window w;
  if (!front || !hv_window_get(front, &w)) return HV_NONE;
  std::string b, p;
  {
    std::lock_guard g(focus_lock);
    b = focus_bus, p = focus_path;
  }
  if (!b.empty() && pid_of(b) == w.pid) {
    auto e = made(b.c_str(), p.c_str());
    Kind k;
    if (kind(e, &k) == HV_OK && has(k.states, ATSPI_STATE_FOCUSED)) return *out = e, HV_OK;
    hv_ax_release(e);
  }
  // It has not moved since Hover listens: looked for in the window in front.
  HVElement *top = nullptr;
  auto status = hv_ax_window(front, &top);
  if (status != HV_OK) return status;
  // Bars last: LibreOffice has hundreds of menu items before its document.
  std::vector<HVElement *> todo{top}, bars;
  auto until = g_get_monotonic_time() + 700000;
  size_t at = 0;
  // A box can say it has the keyboard for what is in it.
  constexpr size_t none = SIZE_MAX;
  size_t box = none;
  for (; at < 1200; at++) {
    if (at == todo.size()) todo.insert(todo.end(), bars.begin(), bars.end()), bars.clear();
    if (at == todo.size() || g_get_monotonic_time() > until) break;
    Kind k;
    if (kind(todo[at], &k) != HV_OK) continue;
    if (has(k.states, ATSPI_STATE_FOCUSED) && !top_role(k.role)) {
      if (type_of(k.role, k.states) != 50026 || has(k.states, ATSPI_STATE_EDITABLE)) return keep(bars, none), *out = keep(todo, at), HV_OK;
      if (box == none) box = at, until = std::min<gint64>(until, g_get_monotonic_time() + 200000);
    }
    if (!has(k.states, ATSPI_STATE_SHOWING) && at) continue;
    HVStatus s;
    auto more = children(todo[at], s);
    auto &to = k.role == ATSPI_ROLE_MENU_BAR || k.role == ATSPI_ROLE_TOOL_BAR ? bars : todo;
    to.insert(to.end(), more.begin(), more.end());
  }
  bool all = at >= todo.size() && bars.empty();
  keep(bars, none);
  if (box != none) return *out = keep(todo, box), HV_OK;
  keep(todo, none);
  return all ? HV_NONE : HV_UNREADABLE;
}

HVStatus hv_ax_parent(HVElement *e, HVElement **out) {
  *out = nullptr;
  auto a = ask(e->bus, e->path, {{A, "GetRole"}, property(A, "Parent")});
  if (!a[0]) return a[0].status == HV_NONE ? HV_GONE : a[0].status;
  if (!a[1]) return a[1].status;
  guint32 role = 0;
  g_variant_get(a[0].v, "(u)", &role);
  if (role == ATSPI_ROLE_APPLICATION || role == ATSPI_ROLE_DESKTOP_FRAME) return HV_NONE;
  GVariant *in = nullptr;
  g_variant_get(a[1].v, "(v)", &in);
  if (g_variant_is_of_type(in, G_VARIANT_TYPE("(so)"))) *out = reference(in);
  g_variant_unref(in);
  return *out ? HV_OK : HV_NONE;
}
HVStatus hv_ax_children(HVElement *e, HVElement ***out, int32_t *count) {
  *out = nullptr, *count = 0;
  HVStatus status;
  auto all = children(e, status);
  if (status != HV_OK) return status == HV_NONE ? HV_GONE : status;
  if (all.empty()) return HV_NONE;
  *out = (HVElement **)malloc(all.size() * sizeof(HVElement *));
  memcpy(*out, all.data(), all.size() * sizeof(HVElement *));
  *count = (int32_t)all.size();
  return HV_OK;
}

HVStatus hv_ax_info(HVElement *e, HVInfo *out) {
  *out = {};
  auto a = ask(e->bus, e->path, {{A, "GetRole"}, {A, "GetState"}, {A, "GetInterfaces"}, {A, "GetAttributes"}, property(A, "Name"), property(A, "Description"), extents(e->bus)});
  for (int i : {0, 1, 2}) if (!a[(size_t)i]) return a[(size_t)i].status == HV_NONE ? HV_GONE : a[(size_t)i].status;
  if (a[4].status == HV_UNREADABLE) return HV_UNREADABLE;
  guint32 role = 0;
  g_variant_get(a[0].v, "(u)", &role);
  auto s = states(a[1]);
  if (has(s, ATSPI_STATE_DEFUNCT)) return HV_GONE;
  std::set<std::string> can;
  std::map<std::string, std::string> more;
  GVariantIter *it;
  const char *k, *v;
  g_variant_get(a[2].v, "(as)", &it);
  while (g_variant_iter_next(it, "&s", &k)) can.insert(k);
  g_variant_iter_free(it);
  if (a[3] && g_variant_is_of_type(a[3].v, G_VARIANT_TYPE("(a{ss})"))) {
    g_variant_get(a[3].v, "(a{ss})", &it);
    while (g_variant_iter_next(it, "{&s&s}", &k, &v)) more[k] = v;
    g_variant_iter_free(it);
  }
  auto name = said(a[4]);
  auto at = box(a[6]);
  bool local = local_places(e->bus);
  out->type = type_of(role, s);
  out->pid = pid_of(e->bus);
  bool top = false;
  if (top_role(role)) {
    hv_window w;
    // One inside a page is no window.
    if (!more.count("tag") && window_of(out->pid, name, at, !local, &w)) {
      out->hwnd = w.id, top = true;
      at = {(double)w.x, (double)w.y, (double)w.width, (double)w.height};
    } else {
      out->type = 50026;
    }
  }
  if (!top && local && at.w > 0) {
    Inside in;
    if (origin(e, &in)) at = {at.x * in.k + in.x, at.y * in.k + in.y, at.w * in.k, at.h * in.k};
    else at = {};
  }
  out->x = at.x, out->y = at.y, out->width = at.w, out->height = at.h;
  // A web page says "enabled" of what can be used, a program sometimes only "sensitive".
  out->enabled = has(s, ATSPI_STATE_ENABLED) || has(s, ATSPI_STATE_SENSITIVE);
  out->offscreen = !has(s, ATSPI_STATE_SHOWING);
  out->focused = has(s, ATSPI_STATE_FOCUSED);
  out->password = role == ATSPI_ROLE_PASSWORD_TEXT;
  out->dialog = role == ATSPI_ROLE_DIALOG || role == ATSPI_ROLE_ALERT || role == ATSPI_ROLE_FILE_CHOOSER || role == ATSPI_ROLE_COLOR_CHOOSER;
  bool act = can.count("org.a11y.atspi.Action"), text = can.count(T), edit = has(s, ATSPI_STATE_EDITABLE);
  // A number that can be typed is a field, with two arrows beside it. Qt does not call its own editable, but lets their text be changed.
  if (role == ATSPI_ROLE_SPIN_BUTTON && (edit || can.count("org.a11y.atspi.EditableText"))) out->type = 50004, edit = true;
  uint32_t p = 0;
  bool chosen = out->type == 50013 || out->type == 50019 || role == ATSPI_ROLE_RADIO_MENU_ITEM;
  if (chosen) p |= HV_SELECT;
  else if (out->type == 50002 || role == ATSPI_ROLE_TOGGLE_BUTTON || role == ATSPI_ROLE_CHECK_MENU_ITEM || has(s, ATSPI_STATE_CHECKABLE)) p |= HV_TOGGLE;
  else if (has(s, ATSPI_STATE_SELECTABLE) && (out->type == 50007 || out->type == 50024 || out->type == 50029)) p |= HV_SELECT;
  if (act && !out->hwnd && out->type != 50020 && out->type != 50004 && out->type != 50026 && out->type != 50030) p |= HV_INVOKE;
  // What is made of a page has an action everywhere; only what answers a click says so.
  if (act && (out->type == 50026 || out->type == 50020) && has(s, ATSPI_STATE_FOCUSABLE)) p |= HV_LEGACY_ACTION;
  if (has(s, ATSPI_STATE_EXPANDABLE)) p |= HV_EXPAND;
  if (text) p |= HV_TEXT;
  if ((text && (out->type == 50004 || (edit && out->type != 50030))) || (out->type == 50003 && edit)) p |= HV_VALUE | (edit ? 0 : HV_VALUE_READONLY);
  if (can.count("org.a11y.atspi.Value") && (out->type == 50014 || out->type == 50015 || out->type == 50016 || out->type == 50012)) p |= HV_RANGE;
  if (out->hwnd) p |= HV_WINDOW;
  if (has(s, ATSPI_STATE_MODAL)) p |= HV_MODAL;
  out->patterns = p;
  // Some leave the words of a label in its text alone.
  if (name.empty() && out->type == 50020 && text) name = said(whole(e));
  std::string aria = more["xml-roles"], properties = has(s, ATSPI_STATE_MULTI_LINE) || role == ATSPI_ROLE_TERMINAL ? "multiline=true" : "";
  if (aria.empty() && role == ATSPI_ROLE_DOCUMENT_WEB) aria = "document";
  if (aria.empty() && role == ATSPI_ROLE_HEADING) aria = "heading";
  if (aria.empty() && role == role_switch) aria = "switch";
  // A sheet has the keys for its cells.
  if (aria.empty() && out->type == 50028 && edit && has(s, ATSPI_STATE_MANAGES_DESCENDANTS)) aria = "grid";
  auto help = said(a[5]);
  if (help.empty()) help = more["placeholder-text"];
  if (help.empty()) help = more["placeholder"];
  out->name = wide(name), out->help = wide(help), out->automation_id = wide(more["id"]), out->class_name = wide(more["class"]);
  out->aria_role = wide(aria), out->aria_properties = wide(properties);
  return HV_OK;
}
void hv_info_free(HVInfo *i) {
  for (auto p : {i->name, i->help, i->automation_id, i->class_name, i->aria_role, i->aria_properties}) free(p);
  *i = {};
}

HVStatus hv_ax_value(HVElement *e, uint16_t **out) {
  *out = nullptr;
  Kind k;
  if (auto s = kind(e, &k); s != HV_OK) return s;
  if (k.role == ATSPI_ROLE_PASSWORD_TEXT) return HV_NONE;
  if (type_of(k.role, k.states) == 50030) {
    for (auto name : {"DocURL", "URI"}) {
      auto a = ask(e, "org.a11y.atspi.Document", "GetAttributeValue", g_variant_new("(s)", name));
      if (a.status == HV_UNREADABLE) return HV_UNREADABLE;
      if (auto s = said(a); !s.empty()) return *out = wide(s), HV_OK;
    }
  }
  auto a = whole(e);
  if (!a && k.role == ATSPI_ROLE_COMBO_BOX) {
    auto name = ask(e->bus, e->path, {property(A, "Name")});
    if (name[0]) return *out = wide(said(name[0])), HV_OK;
  }
  if (!a) return a.status;
  *out = wide(said(a));
  return HV_OK;
}
HVStatus hv_ax_set_value(HVElement *e, const uint16_t *text) {
  Kind k;
  if (auto s = kind(e, &k); s != HV_OK) return s;
  if (k.role == ATSPI_ROLE_PASSWORD_TEXT) return HV_NONE;
  auto plain = g_utf16_to_utf8(text, -1, nullptr, nullptr, nullptr);
  if (!plain) return HV_UNREADABLE;
  std::string words = plain;
  g_free(plain);
  auto a = ask(e, "org.a11y.atspi.EditableText", "SetTextContents", g_variant_new("(s)", words.c_str()));
  if (a.status == HV_NONE) {
    char *end = nullptr;
    double v = g_ascii_strtod(words.c_str(), &end);
    if (end == words.c_str() || *end) return HV_NONE;
    return ask(e, P, "Set", g_variant_new("(ssv)", "org.a11y.atspi.Value", "CurrentValue", g_variant_new_double(v))).status;
  }
  if (!a) return a.status;
  gboolean done = FALSE;
  if (g_variant_is_of_type(a.v, G_VARIANT_TYPE("(b)"))) g_variant_get(a.v, "(b)", &done);
  return done ? HV_OK : HV_UNREADABLE;
}
HVStatus hv_ax_toggle_state(HVElement *e, int32_t *out) {
  Kind k;
  if (auto s = kind(e, &k); s != HV_OK) return s;
  *out = has(k.states, ATSPI_STATE_INDETERMINATE) ? 2 : has(k.states, ATSPI_STATE_CHECKED) || has(k.states, ATSPI_STATE_PRESSED) || has(k.states, ATSPI_STATE_SELECTED) ? 1 : 0;
  return HV_OK;
}
HVStatus hv_ax_range(HVElement *e, double *value, double *min, double *max) {
  auto name = "org.a11y.atspi.Value";
  auto a = ask(e->bus, e->path, {property(name, "CurrentValue"), property(name, "MinimumValue"), property(name, "MaximumValue")});
  if (!a[0]) return a[0].status;
  *value = number(a[0], 0), *min = number(a[1], 0), *max = number(a[2], 0);
  return HV_OK;
}
HVStatus hv_ax_selection(HVElement *e, int32_t *start, int32_t *length) {
  auto a = ask(e->bus, e->path, {{T, "GetNSelections"}, {T, "GetSelection", g_variant_new("(i)", 0)}, property(T, "CaretOffset"), {T, "GetText", g_variant_new("(ii)", 0, -1)}});
  if (!a[0]) return a[0].status;
  if (!a[3]) return a[3].status;
  int n = 0, from = 0, to = 0;
  g_variant_get(a[0].v, "(i)", &n);
  if (n > 0 && a[1]) g_variant_get(a[1].v, "(ii)", &from, &to);
  if (from == to) from = to = (int)number(a[2], 0);
  auto text = said(a[3]);
  if (from < 0) return HV_NONE;
  *start = units(text, std::min(from, to));
  *length = units(text, std::max(from, to)) - *start;
  return HV_OK;
}
HVStatus hv_ax_select(HVElement *e, int32_t start, int32_t length) {
  auto a = whole(e);
  if (!a) return a.status;
  auto text = said(a);
  int from = letters(text, start), to = letters(text, start + length);
  auto now = ask(e, T, "GetNSelections");
  int n = 0;
  if (now) g_variant_get(now.v, "(i)", &n);
  if (from == to) {
    for (; n > 0; n--) ask(e, T, "RemoveSelection", g_variant_new("(i)", n - 1));
    return ask(e, T, "SetCaretOffset", g_variant_new("(i)", from)).status;
  }
  auto done = n > 0 ? ask(e, T, "SetSelection", g_variant_new("(iii)", 0, from, to)) : ask(e, T, "AddSelection", g_variant_new("(ii)", from, to));
  if (!done) return done.status;
  gboolean yes = FALSE;
  g_variant_get(done.v, "(b)", &yes);
  return yes ? HV_OK : HV_UNREADABLE;
}
HVStatus hv_ax_selected_text(HVElement *e, uint16_t **out) {
  *out = nullptr;
  Kind k;
  if (auto s = kind(e, &k); s != HV_OK) return s;
  if (k.role == ATSPI_ROLE_PASSWORD_TEXT) return HV_NONE;
  int32_t start, length;
  if (auto s = hv_ax_selection(e, &start, &length); s != HV_OK) return s;
  auto a = whole(e);
  if (!a) return a.status;
  auto text = said(a);
  if (length == 0) return *out = wide(""), HV_OK;
  const char *from = g_utf8_offset_to_pointer(text.c_str(), letters(text, start)), *to = g_utf8_offset_to_pointer(text.c_str(), letters(text, start + length));
  *out = wide(std::string(from, to));
  return HV_OK;
}

HVStatus hv_ax_press(HVElement *e) {
  auto name = "org.a11y.atspi.Action";
  auto a = ask(e, name, "GetActions");
  if (a.status == HV_UNREADABLE || a.status == HV_GONE) return a.status;
  int which = -1, i = 0;
  if (a && g_variant_is_of_type(a.v, G_VARIANT_TYPE("(a(sss))"))) {
    GVariantIter *it;
    const char *n, *d, *key;
    g_variant_get(a.v, "(a(sss))", &it);
    int best = 99;
    static const char *known[] = {"click", "press", "activate", "jump", "toggle", "check", "select", "open", "expand or collapse", "doDefault"};
    for (; g_variant_iter_next(it, "(&s&s&s)", &n, &d, &key); i++)
      for (int k = 0; k < 10; k++) if (!strcasecmp(n, known[k]) && k < best) best = k, which = i;
    g_variant_iter_free(it);
    // Its only one, whatever its name.
    if (which < 0 && i == 1) which = 0;
  }
  if (which >= 0) {
    auto done = ask(e, name, "DoAction", g_variant_new("(i)", which));
    if (!done) return done.status;
    gboolean yes = FALSE;
    if (g_variant_is_of_type(done.v, G_VARIANT_TYPE("(b)"))) g_variant_get(done.v, "(b)", &yes);
    return yes ? HV_OK : HV_UNREADABLE;
  }
  Kind k;
  if (auto s = kind(e, &k); s != HV_OK) return s;
  if (!has(k.states, ATSPI_STATE_SELECTABLE)) return HV_NONE;
  auto index = ask(e, A, "GetIndexInParent");
  HVElement *up = nullptr;
  if (!index || hv_ax_parent(e, &up) != HV_OK) return HV_NONE;
  int n = -1;
  g_variant_get(index.v, "(i)", &n);
  auto done = ask(up, "org.a11y.atspi.Selection", "SelectChild", g_variant_new("(i)", n));
  hv_ax_release(up);
  gboolean yes = FALSE;
  if (done) g_variant_get(done.v, "(b)", &yes);
  return yes ? HV_OK : done.status == HV_OK ? HV_UNREADABLE : done.status;
}
static HVStatus agreed(Answer a) {
  if (!a) return a.status;
  gboolean yes = FALSE;
  if (g_variant_is_of_type(a.v, G_VARIANT_TYPE("(b)"))) g_variant_get(a.v, "(b)", &yes);
  return yes ? HV_OK : HV_UNREADABLE;
}
HVStatus hv_ax_focus(HVElement *e) { return agreed(ask(e, C, "GrabFocus")); }
HVStatus hv_ax_scroll_to(HVElement *e) { return agreed(ask(e, C, "ScrollTo", g_variant_new("(u)", (guint32)ATSPI_SCROLL_ANYWHERE))); }
