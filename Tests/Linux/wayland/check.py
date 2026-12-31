"""Hover on Wayland, with the keyboard of a person. The keys come from GNOME's own remote desktop: no way in for Hover."""

import datetime
import json
import os
import plistlib
import subprocess
import sys
import time
from pathlib import Path

from gi.repository import Gio, GLib

BUS = Gio.bus_get_sync(Gio.BusType.SESSION)
DESK = "ai.hcompany.Hover.Desk"
HAND = "org.gnome.Mutter.RemoteDesktop"
WORDS = "déjà vu, œuf 日本"
failed = 0


def check(ok: bool, what: str) -> None:
    global failed
    failed += not ok
    print("✓" if ok else "✗", what, flush=True)


def call(name: str, path: str, method: str, given: GLib.Variant | None = None):
    interface, _, member = method.rpartition(".")
    return BUS.call_sync(name, path, interface, member, given, None, 0, 5000, None).unpack()


def until(true, seconds: float = 10) -> bool:
    end = time.time() + seconds
    while time.time() < end:
        if true():
            return True
        time.sleep(0.2)
    return False


person = call(HAND, "/org/gnome/Mutter/RemoteDesktop", f"{HAND}.CreateSession")[0]
call(HAND, person, f"{HAND}.Session.Start")


def press(*keys: int) -> None:
    for key, down in [(k, True) for k in keys] + [(k, False) for k in reversed(keys)]:
        call(HAND, person, f"{HAND}.Session.NotifyKeyboardKeysym", GLib.Variant("(ub)", (key, down)))
        time.sleep(0.03)


def refused() -> bool:
    """This program is not Hover."""
    try:
        call(DESK, "/ai/hcompany/Hover/Desk", f"{DESK}.Open")
    except GLib.Error as e:
        return "AccessDenied" in e.message
    return False


def enabled() -> bool:
    return (
        "hover@hcompany.ai"
        in subprocess.run(
            ["gsettings", "get", "org.gnome.shell", "enabled-extensions"], capture_output=True, text=True
        ).stdout
    )


def hover() -> subprocess.Popen:
    environment = {**os.environ, "HOLO_BASE_URL": "http://127.0.0.1:18863/v1", "HOLO_BASE_KEY": "test"}
    return subprocess.Popen(["hover"], stdout=open("/tmp/hover.log", "a"), stderr=subprocess.STDOUT, env=environment)


press(0xFF1B)  # the overview GNOME opens at login
app = hover()
time.sleep(4)
check(not enabled(), "nothing is on before the person says yes")
press(0xFF0D)
check(until(enabled), "Return says yes: GNOME's extension is on")
check(until(refused), "and it refuses another program")
check(app.poll() is None, "Hover goes on")
app.terminate()
app.wait(10)

settings = Path.home() / ".local/share/Hover/settings.plist"
settings.parent.mkdir(parents=True, exist_ok=True)
terms = {"version": os.environ["TERMS"], "date": datetime.datetime(2026, 1, 1)}
settings.write_bytes(
    plistlib.dumps(
        {"setup.done": True, "terms": terms, "baseURL": "http://127.0.0.1:18863/v1", "checkForUpdates": False}
    )
)
seen = Path("/tmp/seen")
subprocess.Popen([sys.executable, "/tests/wayland/window.py", str(seen)])
steps = [
    ("click", {"element": "the big button", "x": 500, "y": 300}),
    ("write", {"element": "the field", "x": 500, "y": 883, "text": WORDS, "mode": "replace"}),
    ("answer", {"content": "Clicked and written."}),
]
subprocess.Popen(
    [sys.executable, "/tests/fake_holo.py", "18863"],
    env={**os.environ, "STEPS": json.dumps(steps)},
    stderr=open("/tmp/fake.log", "w"),
)
app = hover()
time.sleep(5)
press(0xFFE3, 0xFFEB, ord("j"))
time.sleep(1.5)
for letter in "click and write":
    press(ord(letter))
press(0xFF0D)
what = lambda: seen.read_text().splitlines() if seen.exists() else []
check(until(lambda: "clicked" in what(), 20), "a request typed to Hover clicks in a Wayland window")
check(until(lambda: f"text {WORDS}" in what(), 15), f"and writes there: {what()[-1:]}")
check(app.poll() is None, "Hover is still there")
app.terminate()
sys.exit(failed > 0)
