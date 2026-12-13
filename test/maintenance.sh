#!/bin/sh
# Runs inside a distro container or on a CI runner, as an ordinary user, with python3. usage: maintenance.sh
# A second run of the installer offers update/repair, change and uninstall; repair brings back a deleted program;
# uninstall (from that page, and unattended without --app) removes everything it made, folders too.
set -eu
setup=${SETUP:-/opt/WayPointMU-Setup}
here=$(cd "$(dirname "$0")" && pwd)
HOME=$(mktemp -d); export HOME
fail() { echo "FAIL: $*" >&2; exit 1; }
drive() { python3 "$here/pty-drive.py" "$@"; }
bin=$HOME/.local/bin

"$setup" --yes --front console --offline --no-add-path --component tui >/tmp/m-install.log 2>&1 || { cat /tmp/m-install.log; fail "first install"; }
"$setup" list | grep -q '^org.waypointmu' || fail "the install is not listed"

# what the page says and offers; quitting changes nothing
out=$(drive "$setup --front plain --offline" "Choose [1]=>4" || true)
for want in "is installed for you" "Repair" "Change what is installed" "Uninstall" "Quit"; do
  echo "$out" | grep -q "$want" || { echo "$out"; fail "the maintenance page lacks: $want"; }
done
[ -x "$bin/wpmu" ] || fail "quitting changed the install"

# repair keeps the choices (the terminal client only: no GUI was added) and puts back what was deleted
rm "$bin/wpmu"
drive "$setup --front plain --offline" "Choose [1]=>1" "Repair now?=>y" >/tmp/m-repair.log 2>&1 || { cat /tmp/m-repair.log; fail "repair"; }
[ -x "$bin/wpmu" ] || fail "repair did not put wpmu back"
[ ! -e "$bin/waypointmu-client" ] || fail "repair added the desktop client, which was not chosen"
n=$(wc -c < "$HOME/.local/state/lsinst/records/org.waypointmu.json")
drive "$setup --front plain --offline" "Choose [1]=>1" "Repair now?=>y" >/dev/null 2>&1 || fail "second repair"
m=$(wc -c < "$HOME/.local/state/lsinst/records/org.waypointmu.json")
[ "$m" -lt $((n + 300)) ] || fail "the install record grows with every run ($n -> $m bytes)"

# declining the uninstall confirmation changes nothing; accepting removes everything
drive "$setup --front plain --offline" "Choose [1]=>3" "Uninstall WayPointMU?=>n" >/dev/null 2>&1 || true
[ -x "$bin/wpmu" ] || fail "a declined uninstall removed wpmu"
drive "$setup --front plain --offline" "Choose [1]=>3" "Uninstall WayPointMU?=>y" >/tmp/m-un.log 2>&1 || { cat /tmp/m-un.log; fail "uninstall from the page"; }
[ ! -e "$bin/wpmu" ] || fail "wpmu is still there after uninstall"
[ ! -e "$HOME/.local/lib/wpmu" ] || fail "the folders the install made are still there: $(find "$HOME/.local/lib/wpmu" | head -3)"
! "$setup" list | grep -q '^org.waypointmu' || fail "still listed after uninstall"

# and unattended, with no --app
"$setup" --yes --front console --offline --no-add-path --component tui >/dev/null 2>&1 || fail "install again"
"$setup" uninstall --yes >/tmp/m-un2.log 2>&1 || { cat /tmp/m-un2.log; fail "uninstall --yes"; }
[ ! -e "$bin/wpmu" ] || fail "uninstall --yes left wpmu"
echo "OK maintenance: offered, repair, uninstall"
