#!/bin/bash
# The person's session. Alone, it starts the desktop; with a command, it runs it there.
export XDG_RUNTIME_DIR=/run/user/$(id -u) XDG_CURRENT_DESKTOP=ubuntu:GNOME XDG_SESSION_TYPE=wayland
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
if [ $# -gt 0 ]; then
    for _ in $(seq 60); do gdbus call --session -d org.gnome.Shell -o /org/gnome/Shell -m org.freedesktop.DBus.Peer.Ping >/dev/null 2>&1 && break; sleep 0.3; done
    sleep 1
    export WAYLAND_DISPLAY=wayland-0 DISPLAY=:0 XAUTHORITY=$(ls -t "$XDG_RUNTIME_DIR"/.mutter-Xwaylandauth* | head -1)
    exec "$@"
fi
gsettings set org.gnome.shell welcome-dialog-last-shown-version 99
gsettings set org.gnome.desktop.interface toolkit-accessibility true
systemctl --user start pipewire wireplumber
exec gnome-shell --headless --virtual-monitor 1600x1000 >/tmp/shell.log 2>&1
