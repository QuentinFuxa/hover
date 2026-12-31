# What Hover needs on Linux to build, and a desktop without a screen to try it on.
FROM swift:6.4.2-noble
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    pkg-config clang-format curl ca-certificates dpkg-dev patchelf \
    libx11-dev libx11-xcb-dev libxext-dev libxtst-dev libxi-dev libxfixes-dev libxrandr-dev libxres-dev libxdamage-dev libxcomposite-dev libxkbcommon-dev libxkbcommon-x11-dev \
    libcairo2-dev libpango1.0-dev libgdk-pixbuf-2.0-dev libatspi2.0-dev libpulse-dev libcurl4-openssl-dev libssl-dev libsecret-1-dev \
    libpolyclipping-dev libcld2-dev libseccomp-dev bubblewrap libsystemd-dev libpipewire-0.3-dev \
    xvfb picom openbox dbus-x11 at-spi2-core xdotool x11-utils x11-xserver-utils imagemagick xclip pulseaudio pulseaudio-utils \
    libnss3 libnspr4 gedit zenity gnome-calculator xterm gnome-keyring gnome-terminal nautilus python3-gi gir1.2-gtk-3.0 gir1.2-atspi-2.0 fonts-dejavu fonts-noto-core fonts-noto-color-emoji xdg-utils \
    && rm -rf /var/lib/apt/lists/*
