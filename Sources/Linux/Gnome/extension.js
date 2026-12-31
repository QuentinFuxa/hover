// What Wayland tells no program: where the windows are, what is under Hover, whether the person's hand is on the mouse or the keys. And the
// pointer and the keys Hover moves. For Hover alone (`Guest`). Places are those of GNOME's stage. What a person types is never told.
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Mtk from 'gi://Mtk';
import Shell from 'gi://Shell';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {getInputSourceManager} from 'resource:///org/gnome/shell/ui/status/keyboard.js';
import {SwitcherPopup} from 'resource:///org/gnome/shell/ui/switcherPopup.js';

const NAME = 'ai.hcompany.Hover.Desk', PATH = '/ai/hcompany/Hover/Desk';
const VERSION = 1;
const XML = `<node><interface name="${NAME}">
  <method name="Open"><arg type="u" direction="out"/></method>
  <method name="Windows"><arg type="a(uiiiiiiiuudss)" direction="out"/></method>
  <method name="Miniatures"><arg type="b" direction="out"/></method>
  <method name="Displays"><arg type="a(siiiiiiiibi)" direction="out"/><arg type="i" direction="out"/></method>
  <method name="Pointer"><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="u" direction="out"/></method>
  <method name="Layout"><arg type="s" direction="out"/></method>
  <method name="Activate"><arg type="u" direction="in"/></method>
  <method name="Minimize"><arg type="u" direction="in"/></method>
  <method name="Place"><arg type="u" direction="in"/><arg type="(iiii)" direction="in"/><arg type="b" direction="in"/><arg type="b" direction="in"/></method>
  <method name="Picture"><arg type="u" direction="in"/><arg type="(iiii)" direction="in"/><arg type="s" direction="out"/><arg type="(iiii)" direction="out"/></method>
  <method name="Move"><arg type="d" direction="in"/><arg type="d" direction="in"/></method>
  <method name="Button"><arg type="u" direction="in"/><arg type="b" direction="in"/></method>
  <method name="Wheel"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
  <method name="Key"><arg type="u" direction="in"/><arg type="b" direction="in"/></method>
  <method name="Write"><arg type="s" direction="in"/><arg type="b" direction="out"/></method>
  <method name="Watch"><arg type="b" direction="in"/></method>
  <method name="Shortcut"><arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="b" direction="out"/></method>
  <signal name="Hand"><arg type="s"/><arg type="i"/><arg type="i"/><arg type="u"/></signal>
  <signal name="Pressed"><arg type="i"/></signal>
  <signal name="Changed"><arg type="s"/></signal>
</interface></node>`;

const now = () => GLib.get_monotonic_time() / 1000;
const HELD = Clutter.ModifierType.SHIFT_MASK | Clutter.ModifierType.CONTROL_MASK | Clutter.ModifierType.MOD1_MASK | Clutter.ModifierType.MOD4_MASK;
const BUTTONS = Clutter.ModifierType.BUTTON1_MASK | Clutter.ModifierType.BUTTON2_MASK | Clutter.ModifierType.BUTTON3_MASK;
const ESCAPE = 1;
// How long after Hover has sent something the desktop may still be hearing it.
const ECHO = 120;

/** Who may ask: the programs listed beside this file, installed by the administrator, started without a library put in their way. */
class Guests {
  constructor(folder) {
    const [, text] = folder.get_child('programs').load_contents(null);
    this._programs = new TextDecoder().decode(text).split('\n').filter(l => l.startsWith('/'));
    this._in = new Map();
  }
  has(sender) { return this._in.has(sender); }
  get all() { return [...this._in.keys()]; }

  async admit(sender, gone) {
    if (this._in.has(sender)) return true;
    const pid = await this._pid(sender);
    if (!pid || !this._trusted(pid)) return false;
    const watch = Gio.bus_watch_name(Gio.BusType.SESSION, sender, Gio.BusNameWatcherFlags.NONE, null, () => {
      this.dismiss(sender);
      gone(sender);
    });
    this._in.set(sender, watch);
    return true;
  }
  dismiss(sender) {
    const watch = this._in.get(sender);
    if (watch) Gio.bus_unwatch_name(watch);
    this._in.delete(sender);
  }

  _pid(sender) {
    return new Promise(done => Gio.DBus.session.call('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus', 'GetConnectionUnixProcessID',
      new GLib.Variant('(s)', [sender]), new GLib.VariantType('(u)'), Gio.DBusCallFlags.NONE, 2000, null, (bus, result) => {
        try {
          done(bus.call_finish(result).deepUnpack()[0]);
        } catch {
          done(0);
        }
      }));
  }
  _trusted(pid) {
    try {
      const path = GLib.file_read_link(`/proc/${pid}/exe`);
      if (!this._programs.includes(path)) return false;
      const info = Gio.File.new_for_path(path).query_info('unix::uid,unix::mode', Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
      if (info.get_attribute_uint32('unix::uid') !== 0 || info.get_attribute_uint32('unix::mode') & 0o022) return false;
      const [, raw] = GLib.file_get_contents(`/proc/${pid}/environ`);
      return !/(^|\0)LD_(PRELOAD|AUDIT|LIBRARY_PATH)=[^\0]/.test(new TextDecoder().decode(raw));
    } catch {
      return false;
    }
  }
}

export default class extends Extension {
  enable() {
    // GNOME may ask twice, when two of its settings change together.
    if (this._guests) return;
    this._guests = new Guests(this.dir);
    this._watchers = new Set();
    this._shortcuts = new Map();
    this._sent = {key: 0, button: 0, move: 0, path: []};
    this._pictures = 0;
    this._folder = GLib.build_filenamev([GLib.get_user_runtime_dir(), 'hover-desk']);
    GLib.mkdir_with_parents(this._folder, 0o700);

    const context = global.stage.get_context?.();
    const seat = (context?.get_backend?.() ?? Clutter.get_default_backend()).get_default_seat();
    this._mouse = seat.create_virtual_device(Clutter.InputDeviceType.POINTER_DEVICE);
    this._board = seat.create_virtual_device(Clutter.InputDeviceType.KEYBOARD_DEVICE);
    this._down = new Set();
    this._buttons = new Set();

    this._pressed = global.display.connect('accelerator-activated', (_, action) => this._heard(action));
    this._displays = Main.layoutManager.connect('monitors-changed', () => this._tell('Changed', '(s)', ['displays']));
    this._areas = global.display.connect('workareas-changed', () => this._tell('Changed', '(s)', ['displays']));
    this._sources = getInputSourceManager().connect('current-source-changed', () => this._tell('Changed', '(s)', ['layout']));

    this._bus = Gio.DBusExportedObject.wrapJSObject(XML, this._only());
    this._bus.export(Gio.DBus.session, PATH);
    this._name = Gio.DBus.session.own_name(NAME, Gio.BusNameOwnerFlags.NONE, null, null);
  }

  // Also when the screen is locked: GNOME turns the extensions off.
  disable() {
    Gio.DBus.session.unown_name(this._name);
    this._bus.unexport();
    this._bus = null;
    for (const guest of this._guests.all) {
      this._guests.dismiss(guest);
      this._left(guest);
    }
    global.display.disconnect(this._pressed);
    global.display.disconnect(this._areas);
    Main.layoutManager.disconnect(this._displays);
    getInputSourceManager().disconnect(this._sources);
    this._mouse = this._board = this._guests = null;
  }

  /** The object on the bus: each question is answered to a guest only. */
  _only() {
    const door = {};
    door.OpenAsync = async (_, call) => {
      const ok = await this._guests?.admit(call.get_sender(), who => this._left(who));
      if (ok) call.return_value(new GLib.Variant('(u)', [VERSION]));
      else call.return_dbus_error('org.freedesktop.DBus.Error.AccessDenied', 'Only Hover may use this.');
    };
    const answers = {
      Windows: 'a(uiiiiiiiuudss)', Miniatures: 'b', Displays: 'a(siiiiiiiibi)i', Pointer: 'iiu', Layout: 's', Activate: '', Minimize: '', Place: '', Picture: 's(iiii)', Move: '', Button: '',
      Wheel: '', Key: '', Write: 'b', Watch: '', Shortcut: 'b',
    };
    for (const [name, type] of Object.entries(answers)) {
      door[`${name}Async`] = async (given, call) => {
        if (!this._guests?.has(call.get_sender())) return call.return_dbus_error('org.freedesktop.DBus.Error.AccessDenied', 'Only Hover may use this.');
        try {
          const said = await this[`_${name}`](given, call.get_sender());
          return call.return_value(type ? new GLib.Variant(`(${type})`, said) : null);
        } catch (e) {
          return call.return_dbus_error('org.freedesktop.DBus.Error.Failed', `${e}`);
        }
      };
    }
    return door;
  }
  /** To the guests alone, never to the whole bus. */
  _tell(signal, type, what, to = this._guests?.all ?? []) {
    for (const guest of to) Gio.DBus.session.emit_signal(guest, PATH, NAME, signal, new GLib.Variant(type, what));
  }
  _left(guest) {
    this._watchers.delete(guest);
    this._follow();
    for (const [action, s] of this._shortcuts) if (s.guest === guest) this._drop(action);
    if (this._guests.all.length > 0) return;
    // Nothing stays held by a program that has ended.
    for (const code of this._down) this._board.notify_key(GLib.get_monotonic_time(), code, Clutter.KeyState.RELEASED);
    this._down.clear();
    for (const button of this._buttons) this._mouse.notify_button(GLib.get_monotonic_time(), button, Clutter.ButtonState.RELEASED);
    this._buttons.clear();
  }

  // MARK: windows

  /** An X11 window by its own number, which Hover knows for its own; the others above them. */
  _id(w) {
    const x = w.get_client_type() === Meta.WindowClientType.X11 ? parseInt(w.get_description(), 16) : 0;
    return x || (0x80000000 | Number(BigInt.asUintN(31, BigInt(w.get_id())))) >>> 0;
  }
  _actor(id) { return global.get_window_actors().find(a => this._id(a.meta_window) === id); }
  _window(id) {
    const w = this._actor(id)?.meta_window;
    if (!w) throw new Error('no such window');
    return w;
  }
  _Windows() {
    const T = Meta.WindowType, front = global.display.focus_window, out = [];
    for (const a of global.get_window_actors().reverse()) {
      const w = a.meta_window, type = w.get_window_type();
      if (a.is_destroyed() || !w.minimized && (!a.visible || !w.showing_on_its_workspace())) continue;
      const f = w.get_frame_rect(), b = w.get_buffer_rect();
      const floats = [T.MENU, T.DROPDOWN_MENU, T.POPUP_MENU, T.TOOLTIP, T.COMBO, T.DND, T.OVERRIDE_OTHER].includes(type);
      const layer = type === T.DOCK ? 20 : type === T.NOTIFICATION ? 25 : floats ? 101 : 0;
      const flags = (w.minimized ? 1 : 0) | (type === T.DESKTOP ? 2 : 0) | ([T.DIALOG, T.MODAL_DIALOG].includes(type) && w.get_transient_for() ? 4 : 0) |
        (w.get_client_type() === Meta.WindowClientType.X11 ? 8 : 0) | (w === front ? 16 : 0);
      out.push([this._id(w), w.get_pid(), f.x, f.y, f.width, f.height, b.x, b.y, layer, flags, a.opacity / 255, w.get_title() ?? '', w.get_wm_class() ?? '']);
    }
    return [out];
  }
  /**
   * GNOME shows the windows elsewhere than where they are: the overview, Alt+Tab, a change of workspace. A private window could then not be
   * hidden from a picture. The overview is closed for Hover, unless the person has just used it.
   */
  _Miniatures() {
    const overview = Main.overview.visible || Main.overview.animationInProgress;
    if (Main.overview.visible && global.backend.get_core_idle_monitor().get_idletime() > 1500) Main.overview.hide();
    return [overview || !!Main.wm._workspaceAnimation?._switchData || Main.uiGroup.get_children().some(c => c.visible && c instanceof SwitcherPopup)];
  }
  _Displays() {
    const all = global.backend.get_monitor_manager(), names = new Map();
    for (const m of all.get_monitors?.() ?? []) {
      const at = all.get_monitor_for_connector(m.get_connector());
      if (at >= 0) names.set(at, m.get_connector());
    }
    const space = global.workspace_manager.get_active_workspace();
    return [Main.layoutManager.monitors.map(m => {
      const work = space.get_work_area_for_monitor(m.index);
      return [names.get(m.index) ?? '', m.x, m.y, m.width, m.height, work.x, work.y, work.width, work.height, m.index === Main.layoutManager.primaryIndex, m.geometry_scale];
    }), global.stage.width];
  }
  _Activate([id]) {
    const w = this._window(id);
    if (w.minimized) w.unminimize();
    w.activate(global.get_current_time());
    if (Main.overview.visible) Main.overview.hide();
  }
  _Minimize([id]) { this._window(id).minimize(); }
  _Place([id, [x, y, width, height], move, size]) {
    const w = this._window(id), f = w.get_frame_rect();
    if (w.is_maximized?.() ?? w.get_maximized() !== 0) w.unmaximize(...(w.is_maximized ? [] : [Meta.MaximizeFlags.BOTH]));
    if (!move) [x, y] = [f.x, f.y];
    if (!size) [width, height] = [f.width, f.height];
    w.move_resize_frame(false, x, y, Math.max(1, width), Math.max(1, height));
  }
  /** A part of one window alone, also under others: a file Hover reads and removes, and what it holds. Empty when nothing of it is there. */
  _Picture([id, [x, y, width, height]]) {
    const none = ['', [0, 0, 0, 0]], a = this._actor(id);
    if (!a) return none;
    const b = a.meta_window.get_buffer_rect();
    const l = Math.max(x, b.x), t = Math.max(y, b.y), r = Math.min(x + width, b.x + b.width), u = Math.min(y + height, b.y + b.height);
    if (r <= l || u <= t) return none;
    const image = a.get_image(new Mtk.Rectangle({x: l - b.x, y: t - b.y, width: r - l, height: u - t}));
    if (!image) return none;
    const path = `${this._folder}/${this._pictures = (this._pictures + 1) % 64}.png`;
    image.writeToPNG(path);
    return [path, [l, t, r - l, u - t]];
  }

  // MARK: the hand of Hover

  _Pointer() {
    const [x, y, held] = global.get_pointer();
    return [Math.round(x), Math.round(y), held];
  }
  _Move([x, y]) {
    // A movement is many small ones: the pointer may still be at one of the last.
    const at = now(), path = this._sent.path;
    this._sent.move = at;
    path.push({at, x, y});
    while (path.length > 1 && at - path[0].at > 400) path.shift();
    this._mouse.notify_absolute_motion(GLib.get_monotonic_time(), x, y);
  }
  _Button([button, down]) {
    this._sent.button = now();
    // The edges of the screen may have held the pointer back on its way (the hot corner): it does not press elsewhere than where it was sent.
    const to = this._sent.path.at(-1), [x, y] = global.get_pointer();
    if (down && to && now() - to.at < 1000 && (Math.abs(x - to.x) > 1.5 || Math.abs(y - to.y) > 1.5)) this._mouse.notify_absolute_motion(GLib.get_monotonic_time(), to.x, to.y);
    if (down) this._buttons.add(button);
    else this._buttons.delete(button);
    this._mouse.notify_button(GLib.get_monotonic_time(), button, down ? Clutter.ButtonState.PRESSED : Clutter.ButtonState.RELEASED);
  }
  _Wheel([down, right]) {
    this._sent.button = now();
    const turn = (way, n) => {
      for (let i = 0; i < Math.min(n, 100); i++) this._mouse.notify_discrete_scroll(GLib.get_monotonic_time(), way, Clutter.ScrollSource.WHEEL);
    };
    turn(down > 0 ? Clutter.ScrollDirection.DOWN : Clutter.ScrollDirection.UP, Math.abs(down));
    turn(right > 0 ? Clutter.ScrollDirection.RIGHT : Clutter.ScrollDirection.LEFT, Math.abs(right));
  }
  _Key([code, down]) {
    this._sent.key = now();
    if (code === ESCAPE && down) this._escape(false);
    if (down) this._down.add(code);
    else this._down.delete(code);
    this._board.notify_key(GLib.get_monotonic_time(), code, down ? Clutter.KeyState.PRESSED : Clutter.KeyState.RELEASED);
    if (code === ESCAPE && !down) this._escapeSoon();
  }
  /** Any letter, whatever the keyboard, as an input method does. False when no field of a Wayland program has the keyboard. */
  async _Write([text]) {
    await this._settled();
    this._sent.key = now();
    if (!Main.inputMethod?.currentFocus) return [false];
    Main.inputMethod.commit(text);
    return [true];
  }
  /** The keys go through another thread, letters do not: these wait until the keys sent before have come out, or half a second. */
  _settled() {
    const sent = this._sent.key, start = now(), idle = global.backend.get_core_idle_monitor();
    let last = 0;
    if (start - sent > 500) return null;
    return new Promise(done => GLib.timeout_add(GLib.PRIORITY_LOW, 5, () => {
      const heard = now() - idle.get_idletime(), quiet = Math.abs(heard - last) < 3;
      last = heard;
      if (!(heard >= sent - 1 && quiet) && now() - start < 500) return GLib.SOURCE_CONTINUE;
      done();
      return GLib.SOURCE_REMOVE;
    }));
  }
  _Layout() {
    const s = getInputSourceManager().currentSource;
    return [s?.type === 'xkb' ? s.id : s?.xkbId ?? ''];
  }

  // MARK: the hand of the person

  _Watch([on], guest) {
    if (on) this._watchers.add(guest);
    else this._watchers.delete(guest);
    this._follow();
  }
  _follow() {
    const on = this._watchers.size > 0;
    if (on === !!this._tick) return;
    if (!on) {
      GLib.source_remove(this._tick);
      if (this._soon) GLib.source_remove(this._soon);
      this._tick = this._soon = 0;
      this._escape(false);
      return;
    }
    const idle = global.backend.get_core_idle_monitor(), [x0, y0, held0] = global.get_pointer();
    this._last = {input: now(), moved: 0, x: x0, y: y0, held: held0};
    // No program may listen to the keys, and this one does not: it only learns that something was pressed.
    this._tick = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 25, () => {
      const at = now(), input = at - idle.get_idletime(), last = this._last, sent = this._sent;
      const [x, y, held] = global.get_pointer(), changed = held ^ last.held;
      if (x !== last.x || y !== last.y) {
        Object.assign(last, {x, y, moved: at});
        // Where Hover has just put it, it is Hover's.
        if (at - sent.move > 1000 || !sent.path.some(p => Math.abs(x - p.x) <= 1.5 && Math.abs(y - p.y) <= 1.5)) this._hand('move', x, y);
      }
      last.held = held;
      const mine = Math.max(sent.key, sent.button, sent.move);
      if (changed & BUTTONS && at - sent.button > ECHO) this._hand(held & changed & BUTTONS ? 'press' : 'release', x, y, changed & BUTTONS);
      else if (changed & HELD && at - sent.key > ECHO) this._hand('held', x, y, held & HELD);
      else if (input > last.input + 8 && input - last.moved > 60 && input - mine > ECHO && !changed) this._hand('key', x, y);
      last.input = Math.max(last.input, input);
      return GLib.SOURCE_CONTINUE;
    });
    this._escape(true);
  }
  _hand(what, x, y, detail = 0) { this._tell('Hand', '(siiu)', [what, Math.round(x), Math.round(y), detail >>> 0], this._watchers); }

  /** Escape is heard only while Hover works or waits for the person, and goes on to the program it was for. */
  _escape(on) {
    if (on === !!this._esc) return;
    if (on) this._esc = this._grab('Escape');
    else {
      global.display.ungrab_accelerator(this._esc);
      this._esc = 0;
    }
  }
  _escapeSoon() {
    if (this._soon) GLib.source_remove(this._soon);
    this._soon = GLib.timeout_add(GLib.PRIORITY_HIGH, 15, () => {
      this._soon = 0;
      this._escape(this._watchers.size > 0);
      return GLib.SOURCE_REMOVE;
    });
  }
  _grab(keys) {
    const action = global.display.grab_accelerator(keys, Meta.KeyBindingFlags.IGNORE_AUTOREPEAT);
    if (action) Main.wm.allowKeybinding(Meta.external_binding_name_for_action(action), Shell.ActionMode.ALL);
    return action;
  }
  _heard(action) {
    if (action === this._esc) {
      const [x, y] = global.get_pointer();
      this._hand('escape', x, y);
      this._Key([ESCAPE, true]);
      this._Key([ESCAPE, false]);
      return;
    }
    const s = this._shortcuts.get(action);
    if (!s) return;
    // Its keys are not a hand on the work under way.
    this._sent.key = now();
    this._tell('Pressed', '(i)', [s.id], [s.guest]);
  }
  /** `keys`: as GNOME writes them, empty to give them back. False when another program has them. */
  _Shortcut([id, keys], guest) {
    for (const [action, s] of this._shortcuts) if (s.guest === guest && s.id === id) this._drop(action);
    if (!keys) return [true];
    const action = this._grab(keys);
    if (action) this._shortcuts.set(action, {id, guest});
    return [!!action];
  }
  _drop(action) {
    global.display.ungrab_accelerator(action);
    this._shortcuts.delete(action);
  }
}
