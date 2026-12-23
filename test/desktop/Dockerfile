# A real desktop over RDP (xrdp) with the installer on the Desktop and in Downloads, for a manual test (run.sh).
# BASE is a LinuxServer rdesktop image; DESKTOP=xfce installs XFCE on top of it
# (used when the ubuntu-xfce image cannot be pulled). DESKTOP=kde expects BASE to be
# lscr.io/linuxserver/rdesktop:ubuntu-kde, which already has Plasma and Dolphin.
# Build context: this folder, with the installer copied beside it as WayPointMU-Setup (run.sh does that), and with OLD an older one as WayPointMU-Setup.old.
ARG BASE=lscr.io/linuxserver/rdesktop:ubuntu-openbox
FROM ${BASE}
ARG DESKTOP=openbox
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    libwayland-egl1 libwayland-client0 libegl1 libglu1-mesa libgl1 libxinerama1 libxfixes3 \
    libxcursor1 libpango-1.0-0 libpangocairo-1.0-0 libcairo2 libx11-6 libwayland-cursor0 \
    libxkbcommon0 libdbus-1-3 libbsd0 policykit-1 xterm libgtk-3-0t64 libwebkit2gtk-4.1-0 \
    && if [ "$DESKTOP" != kde ]; then DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends pcmanfm; fi \
    && if [ "$DESKTOP" = xfce ]; then DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
         xfce4 xfce4-terminal thunar dbus-x11 policykit-1-gnome adwaita-icon-theme gnome-icon-theme; fi \
    && rm -rf /var/lib/apt/lists/*
RUN if [ "$DESKTOP" = xfce ]; then printf '%s\n' '#!/bin/bash' \
      '/usr/bin/with-contenv /usr/bin/env | sed "s/^/export /g" > /defaults/env.sh' \
      'source /defaults/env.sh; rm /defaults/env.sh' \
      '/startpulse.sh &' \
      'exec dbus-launch --exit-with-session startxfce4' > /defaults/startwm.sh && chmod 0755 /defaults/startwm.sh; fi
# a real-looking account: the image's user lives in /config, which is not where a person's home is
RUN mkdir -p /home/abc && chown 1000:1000 /home/abc && usermod -d /home/abc abc
ENV DESKTOP=${DESKTOP}
COPY WayPointMU-Setup* /defaults/
COPY init.sh /custom-cont-init.d/10-installer
RUN chmod 0755 /defaults/WayPointMU-Setup* /custom-cont-init.d/10-installer
