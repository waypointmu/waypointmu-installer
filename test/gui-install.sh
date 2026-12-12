#!/bin/sh
# Needs a display (a real session, or xvfb-run) and the GTK3 and WebKit libraries the desktop client uses.
# usage: SETUP=/path/to/WayPointMU-Setup test/gui-install.sh
# Installs with the defaults, which include the desktop client and the object editor, into a scratch home, then
# checks that the client, wpmu, the libraries and the object editor are all there, and that the editor is in the
# package store the desktop client reads (the platform it is for is the client's, not wpmu's).
set -eu
setup=${SETUP:-/opt/WayPointMU-Setup}
fail() { echo "FAIL: $*" >&2; exit 1; }
[ -n "${DISPLAY:-}" ] || fail "no display: run it under xvfb-run"
HOME=$(mktemp -d); export HOME

"$setup" --yes --front console --offline --no-add-path >"$HOME/install.log" 2>&1 || { cat "$HOME/install.log"; fail "install"; }
[ -x "$HOME/.local/bin/waypointmu-client" ] || { cat "$HOME/install.log"; fail "the desktop client was not installed"; }
[ -x "$HOME/.local/bin/wpmu" ] || fail "wpmu was not installed"
for l in tf-lib cairn-tf help; do [ -d "$HOME/.wpmu/pkgs/$l" ] || fail "$l missing"; done

editor="$HOME/.wpmu/gmcpkg/store/waypointmu/object-editor-client"
[ -d "$editor" ] || { cat "$HOME/install.log"; fail "the object editor is not in the desktop client's package store"; }
grep -q "installed for the desktop client" "$HOME/install.log" || fail "the installer did not say it installed the object editor"
echo "OK: desktop client, wpmu, libraries and the object editor"

# leaving the editor out leaves it out
HOME=$(mktemp -d); export HOME
"$setup" --yes --front console --offline --no-add-path --exclude lib-object-editor >"$HOME/install.log" 2>&1 || { cat "$HOME/install.log"; fail "install without the editor"; }
[ ! -d "$HOME/.wpmu/gmcpkg/store/waypointmu/object-editor-client" ] || fail "the object editor was installed though it was excluded"
echo "OK: --exclude lib-object-editor"
