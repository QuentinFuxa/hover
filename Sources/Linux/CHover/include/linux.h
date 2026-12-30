#pragma once
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// What only Linux needs, beside the functions it shares with Windows. Over X11. Text is UTF-8. Places are pixels of the whole desktop.

typedef struct {
  uint32_t id;
  int32_t x, y, width, height;
  /// Without the panels.
  int32_t work_x, work_y, work_width, work_height;
  bool main;
} hv_screen;
/// False without a desktop: no display to connect to.
bool hv_desktop(void);
int32_t hv_screens(hv_screen *out, int32_t most);
/// 1 at 96 dots an inch.
double hv_scale(void);

typedef struct {
  uint32_t id;
  int32_t pid;
  /// Without the shadow a program draws around itself.
  int32_t x, y, width, height;
  /// 0 for an ordinary window, more for what floats above: a panel, a menu, a tip.
  int32_t layer;
  double alpha;
  bool minimized, desktop;
  /// A dialog another window opened, such as the one that saves a file.
  bool dialog;
  /// Nothing shows through it.
  bool solid;
  /// Clicks go to what is under it.
  bool through;
  /// A Wayland program's, which knows places inside its window only: from here, shadow included.
  bool native;
  int32_t inner_x, inner_y;
} hv_window;
/// Front to back; the minimized ones last, when asked.
int32_t hv_windows(hv_window *out, int32_t most, bool minimized);
bool hv_window_get(uint32_t id, hv_window *out);
/// The lengths of the text, 0 without one.
int32_t hv_window_title(uint32_t id, char *out, int32_t room);
int32_t hv_window_class(uint32_t id, char *out, int32_t room);
/// The window that has the keyboard, 0 for none.
uint32_t hv_window_front(void);
void hv_window_activate(uint32_t id);
void hv_window_minimize(uint32_t id);
void hv_window_place(uint32_t id, int32_t x, int32_t y, int32_t width, int32_t height, bool move, bool size);
/// The screen is locked, or nobody can say.
bool hv_locked(void);

void hv_pointer(int32_t *x, int32_t *y);
/// Bit 0 the left button, bit 1 the right one, bit 2 the middle one.
int32_t hv_buttons(void);
/// Bit 0 Shift, 1 Ctrl, 2 Alt, 3 Super, 4 Caps Lock.
int32_t hv_modifiers(void);

/// Keys by their place on the keyboard (Linux' own numbers, `KEY_A` = 30). All carry `tag` for `hv_watch`.
bool hv_send_key(int32_t code, bool down, int64_t tag);
bool hv_send_button(int32_t button, bool down, int64_t tag);
bool hv_send_move(int32_t x, int32_t y, int64_t tag);
/// Notches: down and to the right.
bool hv_send_wheel(int32_t down, int32_t right, int64_t tag);
/// A letter no key of the layout writes: a free key is given it for a moment.
bool hv_send_letter(uint32_t scalar, int64_t tag);

/// The keyboard's layouts. `name`: "fr" or "us(dvorak)"; null for the one in use.
typedef struct hv_layout hv_layout;
hv_layout *hv_layout_open(const char *name);
void hv_layout_close(hv_layout *layout);
int32_t hv_layout_name(char *out, int32_t room);
/// What a key writes, 0 for nothing or a dead key when `dead` is false.
uint32_t hv_layout_letter(hv_layout *layout, int32_t code, bool shift, bool altgr, bool dead);

/// The programs, by /proc.
int32_t hv_process_path(int32_t pid, char *out, int32_t room);
uint64_t hv_process_started(int32_t pid);

// MARK: Hover's own windows

typedef struct {
  /// 1 pressed, 2 moved, 3 released, 4 wheel, 5 key, 6 letters, 7 has the keyboard, 8 lost it, 9 close, 10 moved or resized, 11 left by the
  /// pointer, 12 a shortcut of everywhere, 13 the displays changed, 14 words from another copy of Hover, 15 the layout changed,
  /// 16 minimized (button 1) or shown again (button 0)
  int32_t kind;
  uint32_t window;
  int32_t x, y, button, code, wheel_down, wheel_right;
  int64_t tag;
  char text[64];
} hv_event;
/// Dispatch's own, for a program with its own loop: what to wait on for the main queue, and its turn. In no header of its.
int32_t _dispatch_get_main_queue_handle_4CF(void);
void _dispatch_main_queue_callback_4CF(void *message);
/// Something to wait on that any thread can ring.
int32_t hv_bell(void);
void hv_bell_ring(int32_t bell);
/// Also for the one of the main queue. Never waits.
void hv_bell_quiet(int32_t bell);
/// What to wait on for events.
int32_t hv_events_file(void);
bool hv_event_next(hv_event *out);
/// `kind`: 0 what is drawn over everything and lets clicks through, 1 what takes them, all but clear, 2 an ordinary window.
uint32_t hv_own_make(int32_t kind, const char *title);
void hv_own_free(uint32_t id);
void hv_own_place(uint32_t id, int32_t x, int32_t y, int32_t width, int32_t height);
void hv_own_show(uint32_t id, bool on);
void hv_own_raise(uint32_t id);
void hv_own_focus(uint32_t id);
void hv_own_title(uint32_t id, const char *title);
void hv_own_through(uint32_t id, bool on);
bool hv_own_is(uint32_t id);
/// 0 arrow, 1 text, 2 hand.
void hv_own_cursor(int32_t shape);
/// Where words are composed by an input method.
void hv_own_composition(uint32_t id, int32_t x, int32_t y);
void hv_cursor_hide(bool on);
/// Modifiers as `hv_modifiers` gives them. False when another program has the keys.
bool hv_shortcut_set(int32_t id, int32_t modifiers, int32_t code);
void hv_shortcut_remove(int32_t id);

/// The icon in the desktop's bar. `pixels`: blue first, dimmed by the opacity. `pressed` comes on a thread of its own.
void hv_tray_show(const char *tip, const uint8_t *pixels, int32_t side, void (*pressed)(void));
void hv_tray_remove(void);

/// The program that opens an address or a folder, by its path; 0 when none does.
int32_t hv_opener(const char *uri, char *out, int32_t room);
bool hv_open(const char *uri);
/// Starts a program that lives on without Hover. `arguments` ends with null; the first is the program.
bool hv_spawn(char *const *arguments);
/// Which desktop this is. Under Wayland the X server is a guest: it shows X programs only, and their clicks reach nobody else.
enum { HV_SESSION_NONE, HV_SESSION_X11, HV_SESSION_WAYLAND };
int32_t hv_session(void);
/// On Wayland, GNOME's extension does what X11 did (Sources/Linux/Gnome). NONE: not needed. OTHER: this desktop has none. LOGIN: installed since
/// the person logged in. OFF: to be turned on. REFUSED: at work, but not for this program, or not on this version of GNOME.
enum { HV_GNOME_NONE, HV_GNOME_READY, HV_GNOME_OTHER, HV_GNOME_LOGIN, HV_GNOME_OFF, HV_GNOME_REFUSED };
int32_t hv_gnome(void);
/// Turns it on, for this person. At once, or at the next login if it is new.
bool hv_gnome_enable(void);
/// The extension refuses a program that was started with a library put in its way (LD_PRELOAD): starts this one again without.
void hv_gnome_clean(char **arguments);
/// "prefer-dark" and "animations off", as the desktop says them.
bool hv_dark(void);
bool hv_still(void);

/// A new key for the user's own keyring entry; false without a keyring.
bool hv_keyring_key(uint8_t *key, bool make);
void hv_sha256(const uint8_t *data, int64_t count, uint8_t *out);
/// ChaCha20-Poly1305, for the stand-in of the tests. `key` 32 bytes, `nonce` 12, `tag` 16. `out` has room for `count` + 16.
bool hv_chacha(bool closing, const uint8_t *key, const uint8_t *nonce, const uint8_t *in, int32_t count, uint8_t *out, uint8_t *tag);
#ifdef __cplusplus
}
#endif
