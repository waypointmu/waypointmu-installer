#!/bin/sh
# Needs a display (a real session, or xvfb-run) and the GTK3 and WebKit libraries the desktop client uses.
# usage: SETUP=/path/to/WayPointMU-Setup test/gui-install.sh
# Installs with the defaults, which include the desktop client and the object editor, into a scratch home, then
# checks that the client, wpmu, the libraries and the object editor are all there, and that the object editor is
# recorded as the desktop client's: the client's package manager takes it (GMCPKG, the package tool, runs what the
# client does at start) and wpmu does not.
set -eu
setup=${SETUP:-/opt/WayPointMU-Setup}
fail() { echo "FAIL: $*" >&2; exit 1; }
[ -n "${DISPLAY:-}" ] || fail "no display: run it under xvfb-run"
HOME=$(mktemp -d); export HOME

"$setup" --yes --front console --offline --no-add-path >"$HOME/install.log" 2>&1 || { cat "$HOME/install.log"; fail "install"; }
[ -x "$HOME/.local/bin/waypointmu-client" ] || { cat "$HOME/install.log"; fail "the desktop client was not installed"; }
[ -x "$HOME/.local/bin/wpmu" ] || fail "wpmu was not installed"
for l in cairn-gtf help; do [ -d "$HOME/.wpmu/pkgs/$l" ] || fail "$l missing"; done

# the index says what each package is for; the object editor is the desktop client's, not wpmu's
idx="$HOME/.wpmu/packages.json"
grep -q '"c/waypointmu/object-editor-client"' "$idx" || { cat "$HOME/install.log"; fail "the object editor is not in $idx"; }
ls "$HOME"/.wpmu/pkgs/object-editor-client/*/mudpackage.json >/dev/null 2>&1 || fail "the object editor's files and manifest are not in pkgs/"
# the desktop client's widget libraries are carried too (those the client declares)
# (offline: the carried copies; with a connection the newest of each is installed instead, so only the names are checked)
for w in waypoint-chat waypoint-room waypoint-quickbar layout-core waypoint-art-kit waypoint-vitals waypoint-mapper waypoint-favlayouts waypoint-contrib; do
  [ -d "$HOME/.wpmu/pkgs/$w" ] || fail "the widget library $w is not in pkgs/ (every waypointmu library is selected by default)"
  grep -q "\"c/waypointmu/$w\"" "$idx" || fail "$w is not in $idx"
done
"$HOME/.local/bin/wpmu" --libs | grep -q "^cairn-gtf .*: $HOME/.wpmu/pkgs/cairn-gtf" || fail "wpmu does not find its library"
"$HOME/.local/bin/wpmu" --libs | grep -q object-editor && fail "the desktop client's package shows up as one of wpmu's libraries"

# the desktop client's package manager takes it, read where it is (what the client does at start)
G=${GMCPKG:-}
if [ -n "$G" ]; then
  root=${ROOT:-"$(dirname "$0")/../packages/WayPointMU/trust/gmcp-root-1.json"}
  out=$("$G" adopt -shared "user=$HOME/.wpmu" -data "$HOME/.wpmu/gmcpkg" -root "$root" -platform waypointmu-client -lang lua,js,tf -contained lua,js -platform-version 0.3.1 2>&1) || { echo "$out"; fail "the desktop client could not adopt the shared packages"; }
  echo "$out" | grep -q "adopted c/waypointmu/object-editor-client .* from user" || { echo "$out"; fail "the desktop client did not adopt the object editor"; }
  [ ! -d "$HOME/.wpmu/gmcpkg/store/c+waypointmu/object-editor-client" ] || fail "the object editor was copied into the account's store"
  # and the terminal client leaves it alone
  out=$("$G" adopt -shared "user=$HOME/.wpmu" -data "$HOME/.wpmu/gmcpkg" -root "$root" -platform waypointmu-engine -lang lua,js,tf -contained lua,js -platform-version 0.3.1 2>&1) || { echo "$out"; fail "wpmu could not adopt"; }
  echo "$out" | grep -q object-editor && fail "the terminal client adopted the desktop client's package"
fi
echo "OK: desktop client, wpmu, libraries and the object editor"

# leaving the editor out leaves it out
HOME=$(mktemp -d); export HOME
"$setup" --yes --front console --offline --no-add-path --exclude lib-object-editor >"$HOME/install.log" 2>&1 || { cat "$HOME/install.log"; fail "install without the editor"; }
! grep -q object-editor-client "$HOME/.wpmu/packages.json" || fail "the object editor was installed though it was excluded"
echo "OK: --exclude lib-object-editor"

# a library another selected one needs cannot be left out: layout-core and the art kit come back for the widgets
HOME=$(mktemp -d); export HOME
"$setup" --yes --front console --offline --no-add-path --exclude lib-layout-core --exclude lib-waypoint-art-kit >"$HOME/install.log" 2>&1 || { cat "$HOME/install.log"; fail "install excluding needed libraries"; }
for w in layout-core waypoint-art-kit waypoint-chat; do
  [ -d "$HOME/.wpmu/pkgs/$w" ] || fail "$w missing: it is needed by the widgets, so --exclude must not remove it"
done
echo "OK: a needed library is pulled in whatever is excluded"

# leaving out one widget leaves only that one out
HOME=$(mktemp -d); export HOME
"$setup" --yes --front console --offline --no-add-path --exclude lib-waypoint-vitals >"$HOME/install.log" 2>&1 || { cat "$HOME/install.log"; fail "install without vitals"; }
[ ! -d "$HOME/.wpmu/pkgs/waypoint-vitals" ] || fail "vitals installed though excluded"
[ -d "$HOME/.wpmu/pkgs/waypoint-chat" ] || fail "excluding one widget removed another"
echo "OK: --exclude lib-waypoint-vitals"
