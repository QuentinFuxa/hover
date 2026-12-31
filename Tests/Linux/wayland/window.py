"""The window of the test: a big button above a field, on the whole screen. What reaches it is written to a file."""

import sys

import gi

gi.require_version("Gtk", "4.0")
from gi.repository import Gtk  # noqa: E402


def open_window(app: Gtk.Application) -> None:
    out = open(sys.argv[1], "a", buffering=1)
    window = Gtk.ApplicationWindow(application=app, title="Test")
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    button = Gtk.Button(label="The big button", vexpand=True)
    button.connect("clicked", lambda _: out.write("clicked\n"))
    field = Gtk.Entry(margin_top=100, margin_bottom=100)
    field.connect("changed", lambda e: out.write(f"text {e.get_text()}\n"))
    box.append(button)
    box.append(field)
    window.set_child(box)
    window.fullscreen()
    window.present()


application = Gtk.Application(application_id="ai.hcompany.Test")
application.connect("activate", open_window)
application.run()
