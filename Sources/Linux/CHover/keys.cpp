// The keyboard and the mouse: what Hover sends, what the user does, and what each key writes.
#include "gnome.h"

#include <X11/XKBlib.h>
#include <X11/Xlib-xcb.h>
#include <X11/extensions/XInput2.h>
#include <X11/extensions/XTest.h>
#include <X11/keysym.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon-x11.h>
#include <xkbcommon/xkbcommon.h>

#include <algorithm>
#include <chrono>
#include <cstring>
#include <deque>
#include <thread>

#include "desk.h"

using namespace x;

// MARK: what Hover has sent

namespace {
double seconds() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

/// X11 carries no mark on an event. What comes from the server's test device and was sent here a moment ago is Hover's; what another
/// program sends the same way (a remote desktop, whose user is a person) is not.
struct Sent {
  int kind, detail;
  int64_t tag;
  double at;
};
std::mutex sent_lock;
std::deque<Sent> sent;
void note(int kind, int detail, int64_t tag) {
  std::lock_guard g(sent_lock);
  sent.push_back({kind, detail, tag, seconds()});
  if (sent.size() > 512) sent.pop_front();
}
int64_t taken(int kind, int detail) {
  std::lock_guard g(sent_lock);
  double now = seconds();
  while (!sent.empty() && now - sent.front().at > 3) sent.pop_front();
  for (auto i = sent.begin(); i != sent.end(); ++i)
    if (i->kind == kind && i->detail == detail) {
      int64_t tag = i->tag;
      sent.erase(i);
      return tag;
    }
  return 0;
}

bool can_send(Display *d) {
  static int known = -1;
  int a, b, c, e;
  if (known < 0) known = XTestQueryExtension(d, &a, &b, &c, &e);
  return known;
}
}  // namespace

bool hv_send_key(int32_t code, bool down, int64_t tag) {
  if (gnome::on()) return code > 0 && code <= 247 && !hv_locked() && gnome::key(code, down);
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d || code <= 0 || code > 247 || !can_send(l.d) || hv_locked()) return false;
  note(down ? XI_RawKeyPress : XI_RawKeyRelease, code + 8, tag);
  XTestFakeKeyEvent(l.d, (unsigned)code + 8, down, 0);
  XFlush(l.d);
  return true;
}
bool hv_send_button(int32_t button, bool down, int64_t tag) {
  if (gnome::on()) return !hv_locked() && gnome::button(button, down);
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d || !can_send(l.d) || hv_locked()) return false;
  note(down ? XI_RawButtonPress : XI_RawButtonRelease, button, tag);
  XTestFakeButtonEvent(l.d, (unsigned)button, down, 0);
  XFlush(l.d);
  return true;
}
bool hv_send_move(int32_t x, int32_t y, int64_t tag) {
  if (gnome::on()) return !hv_locked() && gnome::move(x, y);
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d || !can_send(l.d) || hv_locked()) return false;
  note(XI_RawMotion, 0, tag);
  XTestFakeMotionEvent(l.d, -1, x, y, 0);
  XFlush(l.d);
  return true;
}
bool hv_send_wheel(int32_t down, int32_t right, int64_t tag) {
  if (gnome::on()) return !hv_locked() && gnome::wheel(down, right);
  bool ok = true;
  auto turn = [&](int button, int n) {
    for (int i = 0; i < n && ok; i++) ok = hv_send_button(button, true, tag) && hv_send_button(button, false, tag);
  };
  turn(down > 0 ? 5 : 4, abs(down));
  turn(right > 0 ? 7 : 6, abs(right));
  return ok;
}

bool hv_send_letter(uint32_t scalar, int64_t tag) {
  bool wayland = gnome::on();
  if (wayland) {
    char letter[8] = {};
    g_unichar_to_utf8(scalar, letter);
    if (hv_locked()) return false;
    // Two in a row without a pause, and some programs keep one of them.
    if (gnome::write(letter)) return usleep(20000), true;
    // An X11 program reads the keyboard of Xwayland, which can lend it a key as below.
    hv_window w;
    if (!gnome::window(gnome::front(), &w) || w.native) return false;
  }
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d || (!wayland && !can_send(l.d)) || hv_locked()) return false;
  int low, high, per;
  XDisplayKeycodes(l.d, &low, &high);
  KeySym *map = XGetKeyboardMapping(l.d, (KeyCode)low, high - low + 1, &per);
  if (!map) return false;
  int free = 0;
  for (int c = high; c >= low && !free; c--) {
    bool used = false;
    for (int i = 0; i < per; i++) used |= map[(c - low) * per + i] != NoSymbol;
    if (!used) free = c;
  }
  XFree(map);
  if (!free) return false;
  KeySym s = xkb_utf32_to_keysym(scalar);
  if (!s) return false;
  std::vector<KeySym> give((size_t)std::max(per, 2), s), none((size_t)std::max(per, 2), NoSymbol);
  XChangeKeyboardMapping(l.d, free, (int)give.size(), give.data(), 1);
  XSync(l.d, False);
  // Each program reads the keyboard again when it hears of the change.
  usleep(12000);
  if (wayland) {
    gnome::key(free - 8, true), gnome::key(free - 8, false);
  } else {
    note(XI_RawKeyPress, free, tag), note(XI_RawKeyRelease, free, tag);
    XTestFakeKeyEvent(l.d, (unsigned)free, True, 0);
    XTestFakeKeyEvent(l.d, (unsigned)free, False, 0);
  }
  XSync(l.d, False);
  usleep(25000);
  XChangeKeyboardMapping(l.d, free, (int)none.size(), none.data(), 1);
  XSync(l.d, False);
  return true;
}

// MARK: now

void hv_pointer(int32_t *x, int32_t *y) {
  if (gnome::answers()) return gnome::pointer(x, y, nullptr);
  auto &l = ask();
  std::lock_guard g(l.lock);
  *x = *y = 0;
  Window r, c;
  int wx, wy;
  unsigned m;
  if (l.d) XQueryPointer(l.d, l.root, &r, &c, x, y, &wx, &wy, &m);
}
static unsigned mask() {
  if (gnome::answers()) {
    uint32_t held = 0;
    gnome::pointer(nullptr, nullptr, &held);
    return held;
  }
  auto &l = ask();
  std::lock_guard g(l.lock);
  Window r, c;
  int x, y, wx, wy;
  unsigned m = 0;
  if (l.d) XQueryPointer(l.d, l.root, &r, &c, &x, &y, &wx, &wy, &m);
  return m;
}
int32_t hv_buttons(void) {
  unsigned m = mask();
  return (m & Button1Mask ? 1 : 0) | (m & Button3Mask ? 2 : 0) | (m & Button2Mask ? 4 : 0);
}
int32_t hv_modifiers(void) {
  unsigned m = mask();
  return (m & ShiftMask ? 1 : 0) | (m & ControlMask ? 2 : 0) | (m & Mod1Mask ? 4 : 0) | (m & Mod4Mask ? 8 : 0) | (m & LockMask ? 16 : 0);
}

// MARK: the user's hand

struct hv_watch {
  hv_input_seen seen;
  void *context;
  int wake[2] = {-1, -1};
  bool gnome = false;
  std::thread thread;
};

/// Windows' number of a key that writes no letter, which the shared code knows.
static uint16_t number(int code) {
  static const std::pair<int, int> known[] = {
      {28, 0x0D}, {15, 0x09}, {57, 0x20}, {14, 0x08}, {111, 0x2E}, {1, 0x1B}, {102, 0x24}, {107, 0x23}, {104, 0x21}, {109, 0x22}, {105, 0x25},
      {106, 0x27}, {103, 0x26}, {108, 0x28}, {42, 0xA0}, {54, 0xA1}, {29, 0xA2}, {97, 0xA3}, {56, 0xA4}, {100, 0xA5}, {125, 0x5B}, {126, 0x5C},
      {58, 0x14}, {78, 0x6B}, {74, 0x6D}, {87, 0x7A}, {88, 0x7B},
  };
  if (code >= 59 && code <= 68) return (uint16_t)(0x70 + code - 59);
  for (auto &k : known) if (k.first == code) return (uint16_t)k.second;
  return 0;
}

static void watch(hv_watch *w, Display *d, int opcode) {
  Window root = DefaultRootWindow(d);
  // The server's test devices, told apart from the user's.
  auto fake = [&](int id) {
    static std::mutex m;
    static std::vector<std::pair<int, bool>> known;
    std::lock_guard g(m);
    for (auto &k : known)
      if (k.first == id) return k.second;
    int n = 0;
    bool is = false;
    if (XIDeviceInfo *i = XIQueryDevice(d, id, &n)) {
      is = strstr(i->name, "XTEST") != nullptr;
      XIFreeDeviceInfo(i);
    }
    known.push_back({id, is});
    return is;
  };
  int last_x = 0, last_y = 0;
  Window r, c;
  int wx, wy;
  unsigned m;
  XQueryPointer(d, root, &r, &c, &last_x, &last_y, &wx, &wy, &m);
  while (true) {
    fd_set set;
    FD_ZERO(&set);
    FD_SET(w->wake[0], &set);
    FD_SET(ConnectionNumber(d), &set);
    if (!XPending(d)) select(std::max(w->wake[0], ConnectionNumber(d)) + 1, &set, nullptr, nullptr, nullptr);
    if (FD_ISSET(w->wake[0], &set) && !XPending(d)) {
      char b;
      if (read(w->wake[0], &b, 1) >= 0) break;
    }
    while (XPending(d)) {
      XEvent e;
      XNextEvent(d, &e);
      if (e.xcookie.type != GenericEvent || e.xcookie.extension != opcode || !XGetEventData(d, &e.xcookie)) continue;
      auto *raw = (XIRawEvent *)e.xcookie.data;
      int kind = e.xcookie.evtype, detail = raw->detail;
      hv_input i = {};
      i.tag = fake(raw->sourceid) ? taken(kind, kind == XI_RawMotion ? 0 : detail) : 0;
      XQueryPointer(d, root, &r, &c, &i.x, &i.y, &wx, &wy, &m);
      bool ok = true;
      switch (kind) {
        case XI_RawKeyPress:
        case XI_RawKeyRelease: {
          i.kind = HV_INPUT_KEY, i.down = kind == XI_RawKeyPress, i.scan = (uint16_t)(detail - 8), i.vk = number(detail - 8);
          Window focus;
          int revert;
          XGetInputFocus(d, &focus, &revert);
          i.own = own(focus);
          break;
        }
        case XI_RawButtonPress:
        case XI_RawButtonRelease:
          i.down = kind == XI_RawButtonPress;
          i.own = own(c);
          if (detail == 1) i.kind = HV_INPUT_LEFT;
          else if (detail == 3) i.kind = HV_INPUT_RIGHT;
          else if (detail >= 4 && detail <= 7) {
            ok = i.down;
            i.kind = detail < 6 ? HV_INPUT_WHEEL : HV_INPUT_HWHEEL;
            i.wheel = detail == 4 || detail == 7 ? 120 : -120;
          } else i.kind = HV_INPUT_OTHER;
          break;
        default:
          i.kind = HV_INPUT_MOVE;
          i.dx = i.x - last_x, i.dy = i.y - last_y;
          last_x = i.x, last_y = i.y;
          i.own = own(c);
          ok = i.dx || i.dy;
      }
      XFreeEventData(d, &e.xcookie);
      if (ok) w->seen(w->context, &i);
    }
  }
  XCloseDisplay(d);
}

hv_watch *hv_watch_start(hv_input_seen seen, void *context) {
  if (gnome::on()) {
    gnome::watch(seen, context);
    auto *w = new hv_watch{seen, context};
    w->gnome = true;
    return w;
  }
  if (!ask().d) return nullptr;
  Display *d = XOpenDisplay(nullptr);
  int opcode, event, error, major = 2, minor = 2;
  if (!d) return nullptr;
  if (!XQueryExtension(d, "XInputExtension", &opcode, &event, &error) || XIQueryVersion(d, &major, &minor) != Success) {
    XCloseDisplay(d);
    return nullptr;
  }
  unsigned char bits[XIMaskLen(XI_LASTEVENT)] = {};
  for (int e : {XI_RawKeyPress, XI_RawKeyRelease, XI_RawButtonPress, XI_RawButtonRelease, XI_RawMotion}) XISetMask(bits, e);
  XIEventMask wanted = {XIAllMasterDevices, sizeof bits, bits};
  XISelectEvents(d, DefaultRootWindow(d), &wanted, 1);
  XSync(d, False);
  auto *w = new hv_watch{seen, context};
  if (pipe(w->wake) != 0) {
    XCloseDisplay(d);
    delete w;
    return nullptr;
  }
  w->thread = std::thread(watch, w, d, opcode);
  return w;
}
void hv_watch_stop(hv_watch *w) {
  if (!w) return;
  if (w->gnome) return gnome::unwatch(), delete w;
  if (write(w->wake[1], "x", 1) < 0) {}
  w->thread.join();
  close(w->wake[0]), close(w->wake[1]);
  delete w;
}

// MARK: layouts

struct hv_layout {
  xkb_keymap *map;
  xkb_layout_index_t group;
};
static xkb_context *context() {
  static xkb_context *c = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
  return c;
}
/// Where the layout stands now. True when a key may write something else than at the last call.
static bool keys_changed(Display *d, XkbStateRec *state) {
  static int event = [&] {
    int opcode, first = 0, error, major = XkbMajorVersion, minor = XkbMinorVersion;
    unsigned what = XkbNewKeyboardNotifyMask | XkbMapNotifyMask;
    if (XkbQueryExtension(d, &opcode, &first, &error, &major, &minor)) XkbSelectEvents(d, XkbUseCoreKbd, what, what);
    return first;
  }();
  // Asked first: the server tells of a change before it answers what comes after it.
  XkbGetState(d, XkbUseCoreKbd, state);
  bool changed = false;
  while (XPending(d)) {
    XEvent e;
    XNextEvent(d, &e);
    changed |= e.type == event || e.type == MappingNotify;
  }
  return changed;
}

hv_layout *hv_layout_open(const char *name) {
  if (name) {
    std::string all = name, layout = all, variant;
    if (auto cut = all.find('('); cut != std::string::npos) layout = all.substr(0, cut), variant = all.substr(cut + 1, all.size() - cut - 2);
    xkb_rule_names names = {"evdev", "pc105", layout.c_str(), variant.c_str(), nullptr};
    xkb_keymap *map = xkb_keymap_new_from_names(context(), &names, XKB_KEYMAP_COMPILE_NO_FLAGS);
    return map ? new hv_layout{map, 0} : nullptr;
  }
  if (gnome::on()) {
    static std::mutex m;
    static std::pair<std::string, xkb_keymap *> last;
    std::lock_guard g(m);
    auto now = gnome::layout();
    if (now != last.first || !last.second) {
      auto made = hv_layout_open(now.c_str());
      if (!made) return nullptr;
      if (last.second) xkb_keymap_unref(last.second);
      last = {now, xkb_keymap_ref(made->map)};
      hv_layout_close(made);
    }
    return new hv_layout{xkb_keymap_ref(last.second), 0};
  }
  auto &l = ask();
  std::lock_guard g(l.lock);
  if (!l.d) return nullptr;
  // Read again only when it has changed: this is asked for each letter.
  static xkb_keymap *kept = nullptr;
  XkbStateRec state = {};
  if (keys_changed(l.d, &state) || !kept) {
    xcb_connection_t *c = XGetXCBConnection(l.d);
    int32_t id = xkb_x11_get_core_keyboard_device_id(c);
    static bool ready = xkb_x11_setup_xkb_extension(c, 1, 0, XKB_X11_SETUP_XKB_EXTENSION_NO_FLAGS, nullptr, nullptr, nullptr, nullptr);
    if (kept) xkb_keymap_unref(kept);
    kept = ready && id >= 0 ? xkb_x11_keymap_new_from_device(context(), c, id, XKB_KEYMAP_COMPILE_NO_FLAGS) : nullptr;
    if (!kept) return nullptr;
  }
  return new hv_layout{xkb_keymap_ref(kept), state.group};
}
void hv_layout_close(hv_layout *l) {
  if (!l) return;
  xkb_keymap_unref(l->map);
  delete l;
}
int32_t hv_layout_name(char *out, int32_t room) {
  hv_layout *l = hv_layout_open(nullptr);
  if (!l) return 0;
  const char *n = xkb_keymap_layout_get_name(l->map, l->group);
  std::string s = n ? n : "";
  hv_layout_close(l);
  return give(s, out, room);
}
uint32_t hv_layout_letter(hv_layout *l, int32_t code, bool shift, bool altgr, bool dead) {
  if (!l) return 0;
  xkb_state *s = xkb_state_new(l->map);
  xkb_mod_mask_t mods = 0;
  auto bit = [&](const char *n) {
    auto i = xkb_keymap_mod_get_index(l->map, n);
    return i == XKB_MOD_INVALID ? 0u : 1u << i;
  };
  if (shift) mods |= bit("Shift");
  // The third level: the modifier has a name of its own on each layout.
  if (altgr) mods |= bit("Mod5");
  xkb_state_update_mask(s, mods, 0, 0, 0, 0, l->group);
  xkb_keysym_t key = xkb_state_key_get_one_sym(s, (xkb_keycode_t)code + 8);
  uint32_t out = xkb_state_key_get_utf32(s, (xkb_keycode_t)code + 8);
  if (altgr && out && xkb_state_key_get_layout(s, (xkb_keycode_t)code + 8) != XKB_LAYOUT_INVALID) {
    // A key without a third level answers with its first one.
    xkb_state *plain = xkb_state_new(l->map);
    xkb_state_update_mask(plain, shift ? bit("Shift") : 0, 0, 0, 0, 0, l->group);
    if (xkb_state_key_get_one_sym(plain, (xkb_keycode_t)code + 8) == key) out = 0;
    xkb_state_unref(plain);
  }
  xkb_state_unref(s);
  if (!out && dead) {
    static const struct { xkb_keysym_t key; uint32_t letter; } marks[] = {
        {XKB_KEY_dead_circumflex, '^'}, {XKB_KEY_dead_diaeresis, 0xA8}, {XKB_KEY_dead_acute, 0xB4}, {XKB_KEY_dead_grave, '`'}, {XKB_KEY_dead_tilde, '~'},
        {XKB_KEY_dead_cedilla, 0xB8}, {XKB_KEY_dead_caron, 0x2C7}, {XKB_KEY_dead_abovering, 0xB0}, {XKB_KEY_dead_macron, 0xAF}, {XKB_KEY_dead_breve, 0x2D8},
    };
    for (auto &m : marks)
      if (m.key == key) out = m.letter;
  }
  return out >= 32 && out != 127 ? out : 0;
}
