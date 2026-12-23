#!/bin/bash
# A desktop you can connect to with an RDP client, with the installer on the Desktop and in ~/Downloads, to try it by hand.
#
#   test/desktop/run.sh [kde|xfce|openbox] [path/to/WayPointMU-Setup]
#
# kde (the default) and xfce are ordinary Ubuntu desktops. The installer is dist/WayPointMU-Setup (scripts/build.sh) unless
# you name one, for example the one you downloaded from a release. Needs Docker. On an Apple-silicon Mac it runs as x86-64
# under emulation (the installer is x86-64), which is slow but works; if KWin crashes there, the dialog is the emulation's.
#
# Environment: NAME (container name, wpmu-installer-desktop), PORT (the RDP port on this machine, 3389),
# OLD (an OLDER installer to put beside the new one, for an upgrade test: a path, or 'release' to download last week's
# v0.4.0-alpha.1 from the installer's release page with gh). With OLD the Desktop and Downloads get
# WayPointMU-Setup-1-OLD (install this first) and WayPointMU-Setup-2-NEW (then run this over it).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
wm=${1:-kde}
setup=${2:-$here/../../dist/WayPointMU-Setup}
name=${NAME:-wpmu-installer-desktop}
port=${PORT:-3389}
[ -f "$setup" ] || { echo "no installer at $setup (build one with scripts/build.sh, or name the file)" >&2; exit 1; }
case "$wm" in
  kde) base=lscr.io/linuxserver/rdesktop:ubuntu-kde ;;
  xfce|openbox) base=lscr.io/linuxserver/rdesktop:ubuntu-openbox ;;
  *) echo "usage: run.sh [kde|xfce|openbox] [installer]" >&2; exit 2 ;;
esac
ctx=$(mktemp -d); trap 'rm -rf "$ctx"' EXIT
cp "$here/Dockerfile" "$here/init.sh" "$ctx/"
cp "$setup" "$ctx/WayPointMU-Setup"
if [ -n "${OLD:-}" ]; then
  if [ "$OLD" = release ]; then
    ( cd "$ctx" && gh release download v0.4.0-alpha.1 -R waypointmu/waypointmu-installer -p WayPointMU-Setup.tar.gz \
      && tar xzf WayPointMU-Setup.tar.gz && mv WayPointMU-Setup WayPointMU-Setup-old-dl && rm -f WayPointMU-Setup.tar.gz ) >&2 || { echo "could not download the old installer (gh release download)" >&2; exit 1; }
    cp "$ctx/WayPointMU-Setup-old-dl" "$ctx/WayPointMU-Setup.old"; rm -f "$ctx/WayPointMU-Setup-old-dl"
  else
    [ -f "$OLD" ] || { echo "no old installer at $OLD" >&2; exit 1; }
    cp "$OLD" "$ctx/WayPointMU-Setup.old"
  fi
fi
docker rm -f "$name" >/dev/null 2>&1 || true
docker build -q --platform linux/amd64 --build-arg "DESKTOP=$wm" --build-arg "BASE=$base" -t "$name" "$ctx" >/dev/null
docker run -d --platform linux/amd64 --name "$name" --security-opt seccomp=unconfined \
  -e PUID=1000 -e PGID=1000 -e TZ=Etc/UTC --shm-size=1g -p "$port:3389" "$name" >/dev/null
cat <<MSG
Desktop: $wm   user abc / password abc   port $port   (home is /home/abc)
The installer is on the Desktop and in ~/Downloads (WayPointMU-Setup, and a copy without the executable bit).
Give it half a minute to start, then connect:

  macOS:  sdl-freerdp /v:127.0.0.1:$port /u:abc /p:abc /cert:ignore /size:1280x800 /dynamic-resolution
  Linux:  xfreerdp   /v:127.0.0.1:$port /u:abc /p:abc /cert:ignore /size:1280x800 /dynamic-resolution
  Windows: mstsc, to 127.0.0.1:$port

Stop it with: docker rm -f $name
MSG
