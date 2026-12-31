#pragma once
// GNOME on Wayland, where X11 knows nothing of the other programs. Its extension (Sources/Linux/Gnome) answers instead. Places are those of
// Xwayland, in which Hover draws its own windows: with a scale, they are finer than those of GNOME.
#include <gio/gio.h>

#include "desk.h"
#include "x.h"

namespace gnome {
/// The session is Wayland: X11 is asked nothing of the other programs, even while the extension does not answer.
bool on();
/// The extension lets Hover in.
bool answers();

std::vector<hv_window> windows(bool minimized);
bool window(uint32_t id, hv_window *out);
std::string title(uint32_t id);
std::string named(uint32_t id);
uint32_t front();
void activate(uint32_t id);
void minimize(uint32_t id);
void place(uint32_t id, x::Box to, bool move, bool size);

struct Display_ {
  std::string connector;
  x::Box all, work;
  bool main;
};
std::vector<Display_> displays();
/// GNOME shows the windows, or did a moment ago, elsewhere than where they are. True too when it does not say.
bool miniatures();
/// How many places of Xwayland a point of a Wayland program takes.
double unit();

void pointer(int32_t *x, int32_t *y, uint32_t *held);
bool move(int32_t x, int32_t y);
bool button(int32_t button, bool down);
bool wheel(int32_t down, int32_t right);
bool key(int32_t code, bool down);
bool write(const std::string &text);
/// "fr" or "us(dvorak)", as `hv_layout_open` takes them.
std::string layout();
bool shortcut(int32_t id, int32_t modifiers, int32_t code);

/// The person's hand, on a thread of its own.
using Seen = void (*)(void *context, const hv_input *input);
void watch(Seen seen, void *context);
/// Not called after this returns.
void unwatch();

struct Picture {
  int w = 0, h = 0;
  /// Blue first, multiplied by the opacity.
  std::vector<uint8_t> pixels;
  x::Box at;
};
/// A part of one window alone, also under others. Empty when nothing of it is there.
Picture picture(uint32_t id, x::Box part);

/// Lays it on a picture of `on` (places of the desktop), `k` pixels for each place. `mix`: what is under it shows through.
void lay(const Picture &p, uint8_t *to, x::Box on, double k, bool mix);

/// What the desktop shows, without Hover (cast.cpp).
bool capture(x::Box part, int width, int height, bool pointer, const std::vector<x::Box> &masks, uint8_t *pixels);

/// The bus of the session.
GDBusConnection *bus();
/// Runs on the thread its signals come on, and waits for it.
void later(void (*work)(void *), void *with);
}  // namespace gnome
