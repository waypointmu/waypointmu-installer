#!/bin/bash
H=$(getent passwd abc | cut -d: -f6)   # the account's home (/home/abc)
# The image expects the account's home to be /config and starts the session from ~/startwm.sh; with a real home
# the session files it keeps in /config are copied there, or xrdp falls back to Openbox.
mkdir -p "$H/.config/openbox"
# (and the script imports the container's environment, HOME=/config included: set it back after that)
sed "s|rm /defaults/env.sh|& ; export HOME=$H|" /defaults/startwm.sh > "$H/startwm.sh" && chmod 0755 "$H/startwm.sh"
grep -q "export HOME=$H" "$H/startwm.sh" || echo "rdp-init: startwm.sh was not patched" >&2
cp /defaults/bashrc "$H/.bashrc"
[ -f /defaults/menu.xml ] && cp /defaults/menu.xml "$H/.config/openbox/menu.xml"
# Put the installer where a user would have downloaded it.
mkdir -p $H/Downloads $H/Desktop
cp /defaults/WayPointMU-Setup $H/Downloads/WayPointMU-Setup
chmod 0755 $H/Downloads/WayPointMU-Setup
cp /defaults/WayPointMU-Setup $H/Downloads/WayPointMU-Setup-not-executable
chmod 0644 $H/Downloads/WayPointMU-Setup-not-executable
# what a person finds on the desktop: the installer, and a copy that is not executable (a file manager asks differently)
cp /defaults/WayPointMU-Setup $H/Desktop/WayPointMU-Setup
chmod 0755 $H/Desktop/WayPointMU-Setup
if [ "$DESKTOP" = openbox ]; then
  # Openbox starts with an empty black desktop: open a file manager and a terminal.
  mkdir -p $H/.config/openbox
  printf 'pcmanfm %s/Downloads &\nxterm -geometry 90x24+700+80 &\n' "$H" > $H/.config/openbox/autostart
fi
# An upgrade test (run.sh with OLD=...): the old installer first, then the new one to run over it.
if [ -f /defaults/WayPointMU-Setup.old ]; then
  for d in "$H/Desktop" "$H/Downloads"; do
    cp /defaults/WayPointMU-Setup.old "$d/WayPointMU-Setup-1-OLD"; chmod 0755 "$d/WayPointMU-Setup-1-OLD"
    cp /defaults/WayPointMU-Setup "$d/WayPointMU-Setup-2-NEW"; chmod 0755 "$d/WayPointMU-Setup-2-NEW"
  done
  rm -f "$H/Desktop/WayPointMU-Setup" "$H/Downloads/WayPointMU-Setup" "$H/Downloads/WayPointMU-Setup-not-executable"
fi
chown -R abc:abc "$H"
