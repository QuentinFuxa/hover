# A bare desktop of GNOME on Wayland, without a screen. `--build-arg FROM=ubuntu:24.04` for GNOME 46.
ARG FROM=ubuntu:26.04
FROM $FROM
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    gnome-shell gsettings-desktop-schemas xwayland pipewire wireplumber libgl1-mesa-dri libegl1 libgles2 dbus-user-session systemd systemd-sysv libpam-systemd \
    at-spi2-core python3-gi gir1.2-gtk-4.0 fonts-dejavu procps \
    && rm -rf /var/lib/apt/lists/*
RUN useradd -m -s /bin/bash person
