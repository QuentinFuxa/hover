// Hover's own windows: what is drawn over everything, what takes clicks, and ordinary ones. All on the main thread.
#include "gnome.h"

#include <X11/XKBlib.h>
#include <X11/cursorfont.h>
#include <X11/extensions/XShm.h>
#include <X11/extensions/Xfixes.h>
#include <X11/extensions/Xrandr.h>
#include <X11/extensions/shape.h>
#include <poll.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/ipc.h>
#include <sys/shm.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstring>
#include <deque>
#include <map>

#include "stage.h"

namespace {
double seconds() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

struct Own {
  int kind;
  Colormap colors = 0;
  x::Box frame;
  bool shown = false, through = false, minimized = false;
  /// On Wayland only: the window manager knows it, which alone gives the keyboard there.
  bool managed = false;
  XIC words = nullptr;
  // What it shows: kept, to be shown again when it was covered without a compositor.
  Pixmap picture = 0;
  int wide = 0, high = 0;
  x::Box drawn;
};
std::map<Window, Own> all;
// Read by the thread that takes pictures.
std::mutex seen_lock;
struct Mine {
  bool floats, through = false, shown = false;
  x::Box frame;
};
std::map<Window, Mine> ids;
struct Drawn {
  Window w;
  x::Box box;
  double until;
};
std::vector<Drawn> seen;

XIM method;
std::map<int, std::pair<int, int>> shortcuts;
std::deque<hv_event> waiting;
/// What comes from elsewhere than X11, and what wakes the main loop for it.
std::mutex pushed_lock;
std::deque<hv_event> pushed;
int pushed_bell = -1;
int randr_event = -1, xkb_event = -1;
bool started;

Visual *clear_visual(Display *d) {
  XVisualInfo v;
  return XMatchVisualInfo(d, DefaultScreen(d), 32, TrueColor, &v) ? v.visual : nullptr;
}
bool composited(Display *d) {
  char name[32];
  snprintf(name, sizeof name, "_NET_WM_CM_S%d", DefaultScreen(d));
  return XGetSelectionOwner(d, x::atom(d, name)) != None;
}
void start(x::Link &l) {
  if (started || !l.d) return;
  started = true;
  int error, major = 2, minor = 0, opcode;
  if (XRRQueryExtension(l.d, &randr_event, &error)) XRRSelectInput(l.d, l.root, RRScreenChangeNotifyMask | RRCrtcChangeNotifyMask);
  if (XkbQueryExtension(l.d, &opcode, &xkb_event, &error, &major, &minor))
    XkbSelectEvents(l.d, XkbUseCoreKbd, XkbNewKeyboardNotifyMask | XkbMapNotifyMask | XkbStateNotifyMask, XkbNewKeyboardNotifyMask | XkbMapNotifyMask | XkbStateNotifyMask);
  XSelectInput(l.d, l.root, PropertyChangeMask);
  XSetLocaleModifiers("");
  method = XOpenIM(l.d, nullptr, nullptr, nullptr);
  if (!method) {
    XSetLocaleModifiers("@im=none");
    method = XOpenIM(l.d, nullptr, nullptr, nullptr);
  }
}
}  // namespace

namespace x {
bool own(Window w) {
  std::lock_guard g(seen_lock);
  return ids.count(w) > 0;
}
bool own_through(Window w) {
  std::lock_guard g(seen_lock);
  auto it = ids.find(w);
  return it != ids.end() && it->second.through;
}
bool own_floats(Window w) {
  std::lock_guard g(seen_lock);
  auto it = ids.find(w);
  return it != ids.end() && it->second.floats;
}
bool own_at(int x, int y) {
  std::lock_guard g(seen_lock);
  for (auto &[w, m] : ids)
    if (m.shown && m.floats && !m.through && x >= m.frame.x && y >= m.frame.y && x < m.frame.x + m.frame.w && y < m.frame.y + m.frame.h) return true;
  return false;
}
void push(const hv_event &e) {
  std::lock_guard g(pushed_lock);
  pushed.push_back(e);
  if (pushed_bell >= 0) eventfd_write(pushed_bell, 1);
}
void own_drawn(Window w, Box box) {
  std::lock_guard g(seen_lock);
  double now = seconds();
  // What was there a moment ago may still be on the screen.
  for (auto &s : seen) if (s.w == w && s.until > now + 1) s.until = now + 0.05;
  seen.erase(std::remove_if(seen.begin(), seen.end(), [&](auto &s) { return s.until < now; }), seen.end());
  if (!box.empty()) seen.push_back({w, box, now + 1e9});
}
std::vector<Box> own_boxes() {
  std::lock_guard g(seen_lock);
  std::vector<Box> out;
  double now = seconds();
  for (auto &s : seen) if (s.until >= now) out.push_back(s.box);
  return out;
}
}  // namespace x

/// What the desktop shows of it now.
static void tell(Window w, Own &o) {
  {
    std::lock_guard g(seen_lock);
    if (auto it = ids.find(w); it != ids.end()) it->second = {o.kind != 2, o.through, o.shown, o.frame};
  }
  x::Box box;
  if (o.shown && o.kind == 2) box = o.frame;
  if (o.shown && o.kind != 2 && !o.drawn.empty()) box = {o.frame.x + o.drawn.x, o.frame.y + o.drawn.y, o.drawn.w, o.drawn.h};
  x::own_drawn(w, box.empty() ? box : box.cut(o.frame));
}

uint32_t hv_own_make(int32_t kind, const char *title) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  if (!l.d) return 0;
  start(l);
  Own o{kind};
  XSetWindowAttributes a{};
  Visual *v = kind == 2 ? DefaultVisual(l.d, DefaultScreen(l.d)) : clear_visual(l.d);
  if (!v) v = DefaultVisual(l.d, DefaultScreen(l.d));
  int depth = v == DefaultVisual(l.d, DefaultScreen(l.d)) ? DefaultDepth(l.d, DefaultScreen(l.d)) : 32;
  a.colormap = o.colors = XCreateColormap(l.d, l.root, v, AllocNone);
  a.override_redirect = kind != 2;
  a.border_pixel = 0;
  a.background_pixmap = None;
  a.bit_gravity = NorthWestGravity;
  a.event_mask = ExposureMask | StructureNotifyMask | FocusChangeMask | KeyPressMask | KeyReleaseMask | ButtonPressMask | ButtonReleaseMask |
                 PointerMotionMask | LeaveWindowMask | EnterWindowMask | (kind == 2 ? PropertyChangeMask : 0);
  Window w = XCreateWindow(l.d, l.root, 0, 0, 1, 1, 0, depth, InputOutput, v, CWColormap | CWOverrideRedirect | CWBorderPixel | CWBackPixmap | CWBitGravity | CWEventMask, &a);
  XClassHint name{(char *)"hover", (char *)"Hover"};
  XSetClassHint(l.d, w, &name);
  long pid = getpid();
  XChangeProperty(l.d, w, x::atom(l.d, "_NET_WM_PID"), XA_CARDINAL, 32, PropModeReplace, (unsigned char *)&pid, 1);
  Atom close = x::atom(l.d, "WM_DELETE_WINDOW");
  XSetWMProtocols(l.d, w, &close, 1);
  Atom type = x::atom(l.d, kind == 2 ? "_NET_WM_WINDOW_TYPE_NORMAL" : "_NET_WM_WINDOW_TYPE_NOTIFICATION");
  XChangeProperty(l.d, w, x::atom(l.d, "_NET_WM_WINDOW_TYPE"), XA_ATOM, 32, PropModeReplace, (unsigned char *)&type, 1);
  if (kind != 2) {
    // No shadow, no fading, no blur from the compositor: it draws its own.
    long no = 0;
    XChangeProperty(l.d, w, x::atom(l.d, "_KDE_NET_WM_SHADOW"), XA_CARDINAL, 32, PropModeReplace, (unsigned char *)&no, 0);
    XChangeProperty(l.d, w, x::atom(l.d, "_GTK_FRAME_EXTENTS"), XA_CARDINAL, 32, PropModeReplace, (unsigned char *)&no, 0);
  }
  if (method) o.words = XCreateIC(method, XNInputStyle, XIMPreeditNothing | XIMStatusNothing, XNClientWindow, w, XNFocusWindow, w, nullptr);
  all[w] = o;
  {
    std::lock_guard hold(seen_lock);
    ids[w] = {kind != 2};
  }
  hv_own_title((uint32_t)w, title);
  if (kind == 0) hv_own_through((uint32_t)w, true);
  return (uint32_t)w;
}
void hv_own_free(uint32_t id) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  auto it = all.find(id);
  if (it == all.end()) return;
  if (it->second.words) XDestroyIC(it->second.words);
  if (it->second.picture) XFreePixmap(l.d, it->second.picture);
  x::own_drawn(id, {});
  XDestroyWindow(l.d, id);
  XFreeColormap(l.d, it->second.colors);
  XFlush(l.d);
  all.erase(it);
  std::lock_guard hold(seen_lock);
  ids.erase(id);
}
void hv_own_place(uint32_t id, int32_t px, int32_t py, int32_t width, int32_t height) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  auto it = all.find(id);
  if (it == all.end()) return;
  width = std::max(1, width), height = std::max(1, height);
  auto &f = it->second.frame;
  if (f.x == px && f.y == py && f.w == width && f.h == height) return;
  f = {px, py, width, height};
  if (it->second.kind == 2 || it->second.managed) {
    XSizeHints s{};
    s.flags = PPosition | USPosition | PSize | PMinSize | PMaxSize;
    s.x = px, s.y = py, s.width = s.min_width = s.max_width = width, s.height = s.min_height = s.max_height = height;
    XSetWMNormalHints(l.d, id, &s);
  }
  XMoveResizeWindow(l.d, id, px, py, (unsigned)width, (unsigned)height);
  XFlush(l.d);
  tell(id, it->second);
}
/// GNOME on Wayland gives the keyboard to a window it manages, and to no other: one of Hover's becomes one while it needs it, without a frame,
/// above the others and in no list. It is unmapped after this.
static void manage(x::Link &l, Window id, Own &o, bool on) {
  XWithdrawWindow(l.d, id, DefaultScreen(l.d));
  XSetWindowAttributes a{};
  a.override_redirect = !on;
  XChangeWindowAttributes(l.d, id, CWOverrideRedirect, &a);
  o.managed = on;
  Atom type = x::atom(l.d, on ? "_NET_WM_WINDOW_TYPE_UTILITY" : "_NET_WM_WINDOW_TYPE_NOTIFICATION");
  XChangeProperty(l.d, id, x::atom(l.d, "_NET_WM_WINDOW_TYPE"), XA_ATOM, 32, PropModeReplace, (unsigned char *)&type, 1);
  if (!on) return;
  long bare[] = {2, 0, 0, 0, 0};
  XChangeProperty(l.d, id, x::atom(l.d, "_MOTIF_WM_HINTS"), x::atom(l.d, "_MOTIF_WM_HINTS"), 32, PropModeReplace, (unsigned char *)bare, 5);
  Atom states[] = {x::atom(l.d, "_NET_WM_STATE_ABOVE"), x::atom(l.d, "_NET_WM_STATE_SKIP_TASKBAR"), x::atom(l.d, "_NET_WM_STATE_SKIP_PAGER"), x::atom(l.d, "_NET_WM_STATE_STICKY")};
  XChangeProperty(l.d, id, x::atom(l.d, "_NET_WM_STATE"), XA_ATOM, 32, PropModeReplace, (unsigned char *)states, 4);
  XWMHints hints{};
  hints.flags = InputHint | StateHint, hints.input = True, hints.initial_state = NormalState;
  XSetWMHints(l.d, id, &hints);
  XSizeHints s{};
  s.flags = PPosition | USPosition | PSize | PMinSize | PMaxSize;
  s.x = o.frame.x, s.y = o.frame.y, s.width = s.min_width = s.max_width = o.frame.w, s.height = s.min_height = s.max_height = o.frame.h;
  XSetWMNormalHints(l.d, id, &s);
}
void hv_own_show(uint32_t id, bool on) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  auto it = all.find(id);
  if (it == all.end() || it->second.shown == on) return;
  it->second.shown = on;
  if (!on && it->second.managed) manage(l, id, it->second, false);
  if (on) XMapRaised(l.d, id);
  else if (it->second.kind == 2) XWithdrawWindow(l.d, id, DefaultScreen(l.d));
  else XUnmapWindow(l.d, id);
  XFlush(l.d);
  tell(id, it->second);
}
void hv_own_raise(uint32_t id) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  if (!all.count(id)) return;
  XRaiseWindow(l.d, id);
  XFlush(l.d);
}
void hv_own_focus(uint32_t id) {
  auto &l = x::face();
  {
    std::lock_guard g(l.lock);
    auto it = all.find(id);
    if (it == all.end()) return;
    if (it->second.kind != 2 && gnome::on()) {
      auto &o = it->second;
      if (!o.shown) return;
      if (!o.managed) {
        manage(l, id, o, true);
        XMapRaised(l.d, id);
        XSync(l.d, False);
      }
    } else if (it->second.kind != 2) {
      XWindowAttributes a;
      XSync(l.d, False);
      if (XGetWindowAttributes(l.d, id, &a) && a.map_state == IsViewable) XSetInputFocus(l.d, id, RevertToPointerRoot, CurrentTime);
      XFlush(l.d);
      return;
    }
  }
  // GNOME hears of it a moment later.
  hv_window w;
  for (int i = 0; gnome::on() && i < 20 && !gnome::window(id, &w); i++) usleep(10000);
  hv_window_activate(id);
}
void hv_own_title(uint32_t id, const char *title) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  if (!all.count(id) || !title) return;
  XStoreName(l.d, id, title);
  XChangeProperty(l.d, id, x::atom(l.d, "_NET_WM_NAME"), x::atom(l.d, "UTF8_STRING"), 8, PropModeReplace, (const unsigned char *)title, (int)strlen(title));
  XFlush(l.d);
}
void hv_own_through(uint32_t id, bool on) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  auto it = all.find(id);
  if (it == all.end() || it->second.through == on) return;
  it->second.through = on;
  tell(id, it->second);
  long mark = 1;
  if (on) {
    XShapeCombineRectangles(l.d, id, ShapeInput, 0, 0, nullptr, 0, ShapeSet, Unsorted);
    XChangeProperty(l.d, id, x::atom(l.d, "_HOVER_THROUGH"), XA_CARDINAL, 32, PropModeReplace, (unsigned char *)&mark, 1);
  } else {
    XShapeCombineMask(l.d, id, ShapeInput, 0, 0, None, ShapeSet);
    XDeleteProperty(l.d, id, x::atom(l.d, "_HOVER_THROUGH"));
  }
  XFlush(l.d);
}
bool hv_own_is(uint32_t id) { return x::own(id); }

// MARK: what they show

/// Memory the server reads by itself, when it is on the same machine. One for each depth, since the orb and the ordinary windows are
/// drawn in turn: neither has to make it again.
struct Shared {
  XImage *image = nullptr;
  XShmSegmentInfo info{};
  int w = 0, h = 0;
};
static bool shared_refused;
static void let_go(Display *d, Shared &shared) {
  if (!shared.image) return;
  XShmDetach(d, &shared.info);
  XSync(d, False);
  shared.image->data = nullptr;
  XDestroyImage(shared.image);
  shmdt(shared.info.shmaddr);
  shared.image = nullptr;
}
static Shared *room(Display *d, Visual *v, int depth, int w, int h) {
  static std::map<int, Shared> kept;
  if (shared_refused) return nullptr;
  auto &shared = kept[depth];
  if (shared.image && shared.w >= w && shared.h >= h) return &shared;
  let_go(d, shared);
  w = (std::max(w, shared.w) + 127) / 128 * 128, h = (std::max(h, shared.h) + 127) / 128 * 128;
  shared_refused = true;
  if (!XShmQueryExtension(d)) return nullptr;
  auto image = XShmCreateImage(d, v, (unsigned)depth, ZPixmap, nullptr, &shared.info, (unsigned)w, (unsigned)h);
  if (!image) return nullptr;
  shared.info.shmid = shmget(IPC_PRIVATE, (size_t)image->bytes_per_line * h, IPC_CREAT | 0600);
  if (shared.info.shmid < 0) return XDestroyImage(image), nullptr;
  shared.info.shmaddr = image->data = (char *)shmat(shared.info.shmid, nullptr, 0);
  shared.info.readOnly = True;
  // Refused through a remote display: the error is told on this connection only.
  static bool failed;
  failed = false;
  XSync(d, False);
  auto before = XSetErrorHandler([](Display *, XErrorEvent *) { failed = true; return 0; });
  XShmAttach(d, &shared.info);
  XSync(d, False);
  XSetErrorHandler(before);
  // Gone by itself with the last program that uses it.
  shmctl(shared.info.shmid, IPC_RMID, nullptr);
  if (failed) {
    shmdt(shared.info.shmaddr);
    image->data = nullptr;
    XDestroyImage(image);
    return nullptr;
  }
  shared.image = image, shared.w = w, shared.h = h, shared_refused = false;
  return &shared;
}

bool stage_show(uint32_t id, const uint8_t *pixels, int stride, int width, int height, int px, int py) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  auto it = all.find(id);
  if (it == all.end()) return false;
  auto &o = it->second;
  x::Box whole{0, 0, o.frame.w, o.frame.h}, now = x::Box{px, py, width, height}.cut(whole), both = now.empty() ? o.drawn.cut(whole) : now.with(o.drawn).cut(whole);
  if (both.empty()) return true;
  XWindowAttributes a;
  if (!XGetWindowAttributes(l.d, id, &a)) return false;
  GC gc = XCreateGC(l.d, id, 0, nullptr);
  XSetGraphicsExposures(l.d, gc, False);
  if (!o.picture || o.wide != whole.w || o.high != whole.h) {
    if (o.picture) XFreePixmap(l.d, o.picture);
    o.picture = XCreatePixmap(l.d, id, (unsigned)whole.w, (unsigned)whole.h, (unsigned)a.depth);
    o.wide = whole.w, o.high = whole.h;
    XSetForeground(l.d, gc, 0);
    XFillRectangle(l.d, o.picture, gc, 0, 0, (unsigned)whole.w, (unsigned)whole.h);
    both = whole;
  }
  // The old place and the new one change together: no trail, no blink.
  Shared *fast = room(l.d, a.visual, a.depth, both.w, both.h);
  std::vector<uint8_t> own;
  uint8_t *to;
  int row;
  if (fast) {
    to = (uint8_t *)fast->image->data, row = fast->image->bytes_per_line;
  } else {
    row = both.w * 4;
    own.resize((size_t)row * both.h);
    to = own.data();
  }
  for (int y = 0; y < both.h; y++) {
    uint8_t *line = to + (size_t)y * row;
    memset(line, 0, (size_t)both.w * 4);
    int from = both.y + y - py;
    if (!now.empty() && both.y + y >= now.y && both.y + y < now.y + now.h)
      memcpy(line + (now.x - both.x) * 4, pixels + (size_t)from * stride + (now.x - px) * 4, (size_t)now.w * 4);
  }
  if (fast) {
    XShmPutImage(l.d, o.picture, gc, fast->image, 0, 0, both.x, both.y, (unsigned)both.w, (unsigned)both.h, False);
  } else {
    auto image = XCreateImage(l.d, a.visual, (unsigned)a.depth, ZPixmap, 0, (char *)to, (unsigned)both.w, (unsigned)both.h, 32, row);
    XPutImage(l.d, o.picture, gc, image, 0, 0, both.x, both.y, (unsigned)both.w, (unsigned)both.h);
    image->data = nullptr;
    XDestroyImage(image);
  }
  if (o.kind != 2 && !composited(l.d)) {
    // Nothing mixes it with what is behind: at least it keeps its outline.
    int line = (whole.w + 7) / 8;
    std::vector<char> bits((size_t)line * whole.h);
    for (int y = 0; y < both.h; y++)
      for (int x = 0; x < both.w; x++)
        if (to[(size_t)y * row + x * 4 + 3] > 127) bits[(size_t)(y + both.y) * line + (x + both.x) / 8] |= (char)(1 << (x + both.x) % 8);
    Pixmap mask = XCreateBitmapFromData(l.d, id, bits.data(), (unsigned)whole.w, (unsigned)whole.h);
    XShapeCombineMask(l.d, id, ShapeBounding, 0, 0, mask, ShapeSet);
    XFreePixmap(l.d, mask);
  } else if (o.kind != 2) {
    XShapeCombineMask(l.d, id, ShapeBounding, 0, 0, None, ShapeSet);
  }
  XCopyArea(l.d, o.picture, id, gc, both.x, both.y, (unsigned)both.w, (unsigned)both.h, both.x, both.y);
  XFreeGC(l.d, gc);
  // The server has read the shared memory before it is written again.
  if (fast) XSync(l.d, False);
  else XFlush(l.d);
  o.drawn = now;
  tell(id, o);
  return true;
}

// MARK: events

int32_t hv_bell(void) { return eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC); }
void hv_bell_ring(int32_t bell) { eventfd_write(bell, 1); }
void hv_bell_quiet(int32_t bell) {
  pollfd p{bell, POLLIN, 0};
  eventfd_t n;
  if (poll(&p, 1, 0) > 0) eventfd_read(bell, &n);
}
int32_t hv_events_file(void) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  start(l);
  if (!l.d || !gnome::on()) return l.d ? ConnectionNumber(l.d) : -1;
  // One to wait on for both.
  static int both = [&] {
    int made = epoll_create1(EPOLL_CLOEXEC);
    std::lock_guard hold(pushed_lock);
    pushed_bell = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    for (int f : {ConnectionNumber(l.d), pushed_bell}) {
      epoll_event e{};
      e.events = EPOLLIN, e.data.fd = f;
      epoll_ctl(made, EPOLL_CTL_ADD, f, &e);
    }
    return made;
  }();
  return both;
}
static const unsigned locks[] = {0, LockMask, Mod2Mask, LockMask | Mod2Mask};
static unsigned mask(int m) { return (m & 1 ? ShiftMask : 0) | (m & 2 ? ControlMask : 0) | (m & 4 ? Mod1Mask : 0) | (m & 8 ? Mod4Mask : 0); }

static void take(x::Link &l, XEvent &e) {
  if (e.type == KeyPress || e.type == KeyRelease) {
    for (auto &s : shortcuts) {
      if (e.xkey.window != l.root || (int)e.xkey.keycode != s.second.second + 8) continue;
      if ((e.xkey.state & (ShiftMask | ControlMask | Mod1Mask | Mod4Mask)) != mask(s.second.first) && e.type == KeyPress) continue;
      hv_event out{};
      out.kind = 12, out.code = s.first, out.button = e.type == KeyPress;
      waiting.push_back(out);
      return;
    }
  }
  if (XFilterEvent(&e, None)) return;
  hv_event out{};
  out.window = (uint32_t)e.xany.window;
  if (randr_event >= 0 && (e.type == randr_event + RRScreenChangeNotify || e.type == randr_event + RRNotify)) {
    XRRUpdateConfiguration(&e);
    out.kind = 13;
    waiting.push_back(out);
    return;
  }
  if (xkb_event >= 0 && e.type == xkb_event) {
    auto k = (XkbEvent *)&e;
    // The letters Hover lends a free key for a moment change nothing of the layout.
    if (k->any.xkb_type == XkbStateNotify && !(k->state.changed & XkbGroupStateMask)) return;
    out.kind = 15;
    waiting.push_back(out);
    return;
  }
  if (e.type == PropertyNotify && e.xproperty.window == l.root) {
    if (e.xproperty.atom == x::atom(l.d, "_NET_WORKAREA") || e.xproperty.atom == x::atom(l.d, "RESOURCE_MANAGER")) out.kind = 13, waiting.push_back(out);
    return;
  }
  auto it = all.find(e.xany.window);
  if (it == all.end()) return;
  auto &o = it->second;
  auto place = [&](int ex, int ey) { out.x = ex, out.y = ey; };
  switch (e.type) {
    case Expose:
      if (o.picture && e.xexpose.count == 0) {
        GC gc = XCreateGC(l.d, e.xexpose.window, 0, nullptr);
        XCopyArea(l.d, o.picture, e.xexpose.window, gc, 0, 0, (unsigned)o.wide, (unsigned)o.high, 0, 0);
        XFreeGC(l.d, gc);
        XFlush(l.d);
      }
      return;
    case ButtonPress:
    case ButtonRelease: {
      int b = (int)e.xbutton.button;
      place(e.xbutton.x_root, e.xbutton.y_root);
      if (b >= 4 && b <= 7) {
        if (e.type == ButtonRelease) return;
        out.kind = 4, out.wheel_down = b == 5 ? 1 : b == 4 ? -1 : 0, out.wheel_right = b == 7 ? 1 : b == 6 ? -1 : 0;
      } else {
        out.kind = e.type == ButtonPress ? 1 : 3, out.button = b;
      }
      break;
    }
    case MotionNotify:
      // Only where it is now.
      while (XCheckTypedWindowEvent(l.d, e.xmotion.window, MotionNotify, &e)) {}
      out.kind = 2;
      place(e.xmotion.x_root, e.xmotion.y_root);
      break;
    case LeaveNotify:
      if (e.xcrossing.mode != NotifyNormal) return;
      out.kind = 11;
      place(e.xcrossing.x_root, e.xcrossing.y_root);
      break;
    case EnterNotify:
      out.kind = 2;
      place(e.xcrossing.x_root, e.xcrossing.y_root);
      break;
    case KeyPress: {
      out.kind = 5, out.code = (int)e.xkey.keycode - 8, out.button = 1;
      out.x = (e.xkey.state & ShiftMask ? 1 : 0) | (e.xkey.state & ControlMask ? 2 : 0) | (e.xkey.state & Mod1Mask ? 4 : 0) | (e.xkey.state & Mod4Mask ? 8 : 0);
      // Code 0: words an input method has composed.
      if (e.xkey.keycode >= 8) waiting.push_back(out);
      char text[256];
      KeySym sym = 0;
      Status status = 0;
      int n = o.words ? Xutf8LookupString(o.words, &e.xkey, text, sizeof text - 1, &sym, &status) : XLookupString(&e.xkey, text, sizeof text - 1, &sym, nullptr);
      if (n <= 0 || (o.words && status != XLookupChars && status != XLookupBoth) || (unsigned char)text[0] < 32 || text[0] == 127) return;
      if (out.x & (2 | 8)) return;
      // In pieces that end between two letters.
      for (int at = 0; at < n;) {
        int len = std::min<int>(n - at, (int)sizeof out.text - 1);
        while (at + len < n && len > 1 && ((unsigned char)text[at + len] & 0xC0) == 0x80) len--;
        out.kind = 6;
        memcpy(out.text, text + at, (size_t)len);
        out.text[len] = 0;
        waiting.push_back(out);
        at += len;
      }
      return;
    }
    case KeyRelease:
      out.kind = 5, out.code = (int)e.xkey.keycode - 8, out.button = 0;
      break;
    case FocusIn:
    case FocusOut:
      if (e.xfocus.mode == NotifyGrab || e.xfocus.mode == NotifyUngrab || e.xfocus.detail == NotifyPointer || e.xfocus.detail == NotifyInferior) return;
      if (o.words) e.type == FocusIn ? XSetICFocus(o.words) : XUnsetICFocus(o.words);
      out.kind = e.type == FocusIn ? 7 : 8;
      break;
    case ConfigureNotify: {
      if (o.kind != 2) return;
      Window child;
      int rx = 0, ry = 0;
      XTranslateCoordinates(l.d, e.xconfigure.window, l.root, 0, 0, &rx, &ry, &child);
      if (o.frame.x == rx && o.frame.y == ry && o.frame.w == e.xconfigure.width && o.frame.h == e.xconfigure.height) return;
      o.frame = {rx, ry, e.xconfigure.width, e.xconfigure.height};
      tell(e.xconfigure.window, o);
      out.kind = 10, out.x = rx, out.y = ry, out.wheel_right = o.frame.w, out.wheel_down = o.frame.h;
      break;
    }
    case PropertyNotify: {
      if (o.kind != 2 || e.xproperty.atom != x::atom(l.d, "_NET_WM_STATE")) return;
      auto states = x::longs(l.d, e.xproperty.window, "_NET_WM_STATE", XA_ATOM);
      bool minimized = std::find(states.begin(), states.end(), (long)x::atom(l.d, "_NET_WM_STATE_HIDDEN")) != states.end();
      if (minimized == o.minimized) return;
      o.minimized = minimized;
      out.kind = 16, out.button = minimized;
      break;
    }
    case ClientMessage:
      if ((Atom)e.xclient.data.l[0] != x::atom(l.d, "WM_DELETE_WINDOW")) return;
      out.kind = 9;
      break;
    default: return;
  }
  waiting.push_back(out);
}
bool hv_event_next(hv_event *out) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  if (!l.d) return false;
  {
    std::lock_guard hold(pushed_lock);
    if (pushed_bell >= 0) hv_bell_quiet(pushed_bell);
    waiting.insert(waiting.end(), pushed.begin(), pushed.end());
    pushed.clear();
  }
  while (waiting.empty() && XPending(l.d)) {
    XEvent e;
    XNextEvent(l.d, &e);
    // A key held down comes back as a release and a press together.
    if (e.type == KeyRelease && XEventsQueued(l.d, QueuedAfterReading)) {
      XEvent next;
      XPeekEvent(l.d, &next);
      if (next.type == KeyPress && next.xkey.time == e.xkey.time && next.xkey.keycode == e.xkey.keycode) continue;
    }
    take(l, e);
  }
  if (waiting.empty()) return false;
  *out = waiting.front();
  waiting.pop_front();
  return true;
}

void hv_own_cursor(int32_t shape) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  static Cursor made[3];
  static int last = -1;
  if (!l.d || shape < 0 || shape > 2 || shape == last) return;
  last = shape;
  static const unsigned names[] = {XC_left_ptr, XC_xterm, XC_hand2};
  if (!made[shape]) made[shape] = XCreateFontCursor(l.d, names[shape]);
  for (auto &o : all) XDefineCursor(l.d, o.first, made[shape]);
  XFlush(l.d);
}
void hv_own_composition(uint32_t id, int32_t px, int32_t py) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  auto it = all.find(id);
  if (it == all.end() || !it->second.words) return;
  XPoint at{(short)(px - it->second.frame.x), (short)(py - it->second.frame.y)};
  auto list = XVaCreateNestedList(0, XNSpotLocation, &at, nullptr);
  XSetICValues(it->second.words, XNPreeditAttributes, list, nullptr);
  XFree(list);
}
void hv_cursor_hide(bool on) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  static bool hidden;
  if (!l.d || hidden == on) return;
  hidden = on;
  // On Wayland a hidden arrow points at nothing: its clicks reach no program. GNOME's stays beside Hover's.
  if (gnome::on()) return;
  // The server shows it again by itself if Hover ends.
  if (on) XFixesHideCursor(l.d, l.root);
  else XFixesShowCursor(l.d, l.root);
  XFlush(l.d);
}

static bool refused;
bool hv_shortcut_set(int32_t id, int32_t modifiers, int32_t code) {
  auto &l = x::face();
  std::lock_guard g(l.lock);
  if (!l.d) return false;
  start(l);
  if (gnome::on()) return gnome::shortcut(id, modifiers, code);
  hv_shortcut_remove(id);
  XSync(l.d, False);
  refused = false;
  auto before = XSetErrorHandler([](Display *, XErrorEvent *e) {
    if (e->error_code == BadAccess) refused = true;
    return 0;
  });
  for (unsigned lock : locks) XGrabKey(l.d, code + 8, mask(modifiers) | lock, l.root, False, GrabModeAsync, GrabModeAsync);
  XSync(l.d, False);
  XSetErrorHandler(before);
  shortcuts[id] = {modifiers, code};
  if (refused) hv_shortcut_remove(id);
  return !refused;
}
void hv_shortcut_remove(int32_t id) {
  if (gnome::on()) return (void)gnome::shortcut(id, 0, 0);
  auto &l = x::face();
  std::lock_guard g(l.lock);
  auto it = shortcuts.find(id);
  if (!l.d || it == shortcuts.end()) return;
  for (unsigned lock : locks) XUngrabKey(l.d, it->second.second + 8, mask(it->second.first) | lock, l.root);
  XFlush(l.d);
  shortcuts.erase(it);
}
