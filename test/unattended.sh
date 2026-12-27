#!/bin/sh
# Runs inside a distro container. usage: unattended.sh user|global
# Installs with flags only, checks the files and the record, runs it again, then uninstalls.
set -eu
scope=${1:-user}
setup=${SETUP:-/opt/WayPointMU-Setup}
. /etc/os-release
echo "== ${PRETTY_NAME:-$ID} ($scope)"

fail() { echo "FAIL: $*" >&2; exit 1; }

if [ "$scope" = global ]; then
  [ "$(id -u)" = 0 ] || fail "global needs root"
  bin=/usr/local/bin; share=/usr/local/share; wlib=/usr/local/lib/wpmu; pk=/usr/local/share/waypointmu/pkgs
else
  [ "$(id -u)" != 0 ] || exec su tester -c "$0 user"
  bin=$HOME/.local/bin; share=$HOME/.local/share; wlib=$HOME/.local/lib/wpmu; pk=$HOME/.wpmu/pkgs
fi

"$setup" --version
"$setup" --yes --scope "$scope" --front console --offline --no-add-path >/tmp/install.log 2>&1 || { cat /tmp/install.log; fail "install"; }
[ -x "$bin/wpmu" ] || fail "wpmu missing"
[ -f "$wlib/wpmu/startup.tf" ] || fail "wpmu scripts are not in $wlib"
for f in tf-lib-5.0.8 cairn-tf-0.1.6 help-0.3.4; do
  [ -d "$pk/${f%-*}/${f##*-}" ] || fail "$f missing in $pk"
  [ -f "$pk/${f%-*}/${f##*-}/mudpackage.json" ] || fail "$f has no manifest in its folder"
done
index="$(dirname "$pk")/packages.json"
[ -f "$index" ] || fail "no packages.json beside $pk"
grep -q '"c/waypointmu/tf-lib"' "$index" || fail "tf-lib is not in the index"
[ ! -e "$bin/waypointmu-client" ] || fail "GUI client installed without a display"
"$bin/wpmu" --version | head -1

# a global install is read in place by every user: a different account must find the libraries
if [ "$scope" = global ]; then
  [ -f /etc/wpmu/common.rc ] || fail "no /etc/wpmu/common.rc"
  other=$(getent passwd | awk -F: '$3>=1000 && $1!="nobody"{print $1; exit}')
  [ -n "$other" ] || fail "no ordinary user to test with"
  su "$other" -c "$bin/wpmu --libs" >/tmp/other.txt 2>&1 || true
  grep -q "tf-lib .*: /usr/local/share/waypointmu/pkgs/tf-lib" /tmp/other.txt || { cat /tmp/other.txt; fail "another user cannot see the system libraries"; }
  [ ! -e "/home/$other/.wpmu/pkgs" ] || fail "the system libraries were copied into a user's home"
else
  "$bin/wpmu" --libs | grep -q "tf-lib .*: $HOME/.wpmu/pkgs/tf-lib" || fail "user libraries not found by wpmu --libs"
  grep -q . "$HOME/.local/lib/wpmu/VERSION" || fail "no VERSION beside wpmu's scripts"
fi

# the terminal client alone: only what applies to wpmu is selected, nothing of the desktop client's
for g in waypoint-chat waypoint-vitals layout-core object-editor-client; do
  [ ! -e "$pk/$g" ] || fail "$g (the desktop client's) was installed with no desktop client"
done
! grep -q 'object-editor' "$index" || fail "the object editor is in wpmu's index"

# with a connection: the newest of everything the registry has for wpmu is selected by default, each decision is
# logged, and a package that cannot be installed is skipped, never failing the install. (The network is not
# available everywhere: when the registry cannot be reached the copies are used and the test still passes.)
"$setup" --yes --scope "$scope" --front console --no-add-path >/tmp/online.log 2>&1 || { cat /tmp/online.log; fail "online install"; }
for f in tf-lib cairn-tf help; do [ -d "$pk/$f" ] || fail "$f missing after an online install"; done
if grep -q "(latest, downloaded)" /tmp/online.log; then
  # the registry was reached: the library it has beyond the carried ones is selected for both clients and installed
  grep -q "mudlet-lua .* selected" /tmp/online.log || { cat /tmp/online.log; fail "mudlet-lua (in the registry, not carried) was not selected by default"; }
  grep -q '"c/waypointmu/mudlet-lua"' "$index" || { cat /tmp/online.log; fail "mudlet-lua was selected but is not installed"; }
  grep -q "not selected: replaced by the Object Editor" /tmp/online.log || fail "the replaced world-scoped object editor was not reported as skipped"
  ! grep -q '"c/waypointmu/object-editor"' "$index" || fail "the replaced world-scoped object editor was installed"
  ! grep -q '"c/waypointmu/cairn-js"' "$index" || fail "a library the clients have built in was installed from the registry"
fi

# a second run replaces the first without error
"$setup" --yes --scope "$scope" --front console --offline --no-add-path >/tmp/again.log 2>&1 || { cat /tmp/again.log; fail "second install"; }

# component selection from flags: leaving a library out removes nothing the client needs
"$setup" --yes --scope "$scope" --front console --offline --no-add-path --component tui --exclude lib-help >/tmp/ex.log 2>&1 || { cat /tmp/ex.log; fail "exclude"; }
[ -d "$pk/tf-lib/5.0.8" ] || fail "required library missing after --exclude"

shared_before=""
[ "$scope" = global ] && for d in /usr/local/bin /usr/local/lib /usr/local/share; do [ -d "$d" ] && shared_before="$shared_before $d"; done
"$setup" uninstall --app org.waypointmu --scope "$scope" --yes --front console >/tmp/un.log 2>&1 || { cat /tmp/un.log; fail "uninstall"; }
# the shared folders are not an install's to remove, even when its last file was the only thing in them
for d in $shared_before; do [ -d "$d" ] || fail "uninstall removed the shared folder $d"; done
[ ! -e "$bin/wpmu" ] || fail "wpmu left behind"
[ ! -e "$wlib/VERSION" ] || fail "wpmu scripts left behind"
[ ! -d "$pk/tf-lib" ] && [ ! -d "$pk/cairn-tf" ] || fail "the libraries were left behind in $pk"
! grep -q '"waypointmu/' "$index" || fail "the index still names packages that were uninstalled"

# a terminal opened without logging in again (a non-login shell, which reads .bashrc and not .profile) finds wpmu
if [ "$scope" = user ] && command -v bash >/dev/null 2>&1; then
  # (with ~/.local/bin already on PATH, as on some CI runners, there is nothing to add: start from a PATH without it)
  env PATH=/usr/bin:/bin "$setup" --yes --scope user --front console --offline --add-path --shell bash >/tmp/path.log 2>&1 || { cat /tmp/path.log; fail "install with PATH"; }
  grep -q "lsinst path" "$HOME/.bashrc" || fail "no PATH block in ~/.bashrc"
  # the login profile is the first of these that exists (a CI runner has a ~/.bash_profile)
  grep -q "lsinst path" "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile" 2>/dev/null || fail "no PATH block in the login profile"
  got=$(env -i HOME="$HOME" TERM=dumb PATH=/usr/bin:/bin bash -ic 'command -v wpmu' 2>/dev/null | tail -1)
  [ "$got" = "$bin/wpmu" ] || fail "a new terminal does not find wpmu (got: $got)"
  got=$(env -i HOME="$HOME" PATH=/usr/bin:/bin bash -lc 'command -v wpmu' 2>/dev/null | tail -1)
  [ "$got" = "$bin/wpmu" ] || fail "a login shell does not find wpmu (got: $got)"
fi
if [ "$scope" = user ] && command -v bash >/dev/null 2>&1; then
  "$setup" uninstall --app org.waypointmu --scope user --yes --front console >/tmp/un2.log 2>&1 || { cat /tmp/un2.log; fail "uninstall after PATH"; }
  ! grep -q "lsinst path" "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile" 2>/dev/null || fail "the PATH block was left behind after uninstall"
  grep -q . "$HOME/.bashrc" || fail "the player's .bashrc was emptied"
fi

# nothing extracted may remain
if find "${XDG_RUNTIME_DIR:-/nonexistent}" "$HOME/.cache/lsinst/run" /tmp -maxdepth 1 -name 'lsinst-run-*' 2>/dev/null | grep -q .; then
  fail "temporary installer directory was not cleaned up"
fi
echo "OK ${PRETTY_NAME:-$ID} ($scope)"
