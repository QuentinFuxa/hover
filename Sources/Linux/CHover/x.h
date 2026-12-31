#pragma once
// Shared by the files that talk to X11.
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>

#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

#include "linux.h"

namespace x {

/// A connection and the lock that goes with it. Null without a display.
struct Link {
  Display *d = nullptr;
  std::recursive_mutex lock;
  Window root = 0;
};
/// For questions and for the keys and clicks Hover sends; for pictures; for Hover's own windows (main thread).
Link &ask();
Link &pictures();
Link &face();

Atom atom(Display *d, const char *name);
/// The whole of a property, empty without one. 32-bit values come as `long`.
std::vector<long> longs(Display *d, Window w, const char *name, Atom type = AnyPropertyType);
std::string text(Display *d, Window w, const char *name);

struct Box {
  int x = 0, y = 0, w = 0, h = 0;
  bool empty() const { return w <= 0 || h <= 0; }
  Box with(Box o) const;
  Box cut(Box o) const;
};
struct Shown {
  hv_window info;
  /// The child of the root it is in, whose picture holds the frame around it.
  Window top;
};
std::vector<Shown> shown(Display *d, Window root, bool minimized);

/// What Hover's own windows cover now or did a moment ago, in pixels of the desktop.
std::vector<Box> own_boxes();
void own_drawn(Window w, Box box);
bool own(Window w);
bool own_through(Window w);
/// It is above every other window, not one among them.
bool own_floats(Window w);
/// One of them takes the clicks there.
bool own_at(int x, int y);
/// Tells the main loop of something that comes from elsewhere.
void push(const hv_event &e);

int32_t give(const std::string &s, char *out, int32_t room);
}  // namespace x
