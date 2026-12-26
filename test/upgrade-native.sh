#!/bin/sh
# The upgrade path, with no Docker and no Linux: a FAKE old install tree in a temporary HOME, the player's data in
# ~/.wpmu, then the current installer script run over it. Runs natively on macOS or Linux. usage:
#
#   test/upgrade-native.sh                  (OLD_REF=v0.4.0-alpha.1 NEW=the working copy)
#   OLD_REF=v0.3.1-beta.8 LSINST=/path/to/lsinst test/upgrade-native.sh
#
# What it uses: lsinst built from ../lsinst (or $LSINST), the installer.lua of the old git tag and of the working
# copy, and stand-in payloads (small scripts and dummy library files named as the scripts' `seed =` lines say; the
# stand-in wpmu does what `wpmu --install-libs` does to the index: it ADDS entries). It cannot show that the real
# programs run: the Docker test in the QA note does that. It checks what the INSTALLER does to a home folder:
#   - versions change (record, wpmu's VERSION, the programs), the new libraries arrive;
#   - the player's data (worlds, settings, gmcpkg/state.json, widget files, .wpmurc) is byte for byte the same;
#   - a running WayPointMU stops the upgrade (and the install is unchanged), unless it may be asked to close;
#   - uninstall leaves the player's data, and removes what the installer put there.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
OLD_REF=${OLD_REF:-v0.4.0-alpha.1}
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT INT TERM
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

if [ -n "${LSINST:-}" ]; then lsinst=$LSINST; else
  lsinst=$scratch/lsinst
  (cd "$here/../lsinst" && GOWORK=off go build -o "$lsinst" ./cmd/lsinst) || fail "could not build lsinst from $here/../lsinst"
fi

sum() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

# mkpkg DIR LUA-FILE VERSION: the installer package with that script, its constants set to VERSION, stand-in payloads
mkpkg() {
  dir=$1; lua=$2; ver=$3
  rm -rf "$dir"; cp -R "$here/packages/WayPointMU" "$dir"
  sed -e "s/^local INSTALLER_VERSION = .*/local INSTALLER_VERSION = \"$ver\"/" \
      -e "s/^local VERSION = .*/local VERSION = \"$ver\"/" \
      -e "s/^local WPMU_VERSION = .*/local WPMU_VERSION = \"$ver\"/" "$lua" > "$dir/installer.lua"
  mkdir -p "$dir/payload/client/icons" "$dir/payload/wpmu/bin" "$dir/payload/wpmu/lib/wpmu/wpmu" "$dir/payload/libs" "$dir/payload/tools"
  printf '#!/bin/sh\necho client %s\n' "$ver" > "$dir/payload/client/WaypointMU"; chmod +x "$dir/payload/client/WaypointMU"
  printf '[Desktop Entry]\nType=Application\nName=WaypointMU\nExec=waypointmu-client\n' > "$dir/payload/client/WaypointMU.desktop"
  cp "$dir/brand/icon.png" "$dir/payload/client/WaypointMU.png"
  for s in 16 24 32 48 64 128 256 512; do cp "$dir/brand/icon.png" "$dir/payload/client/icons/${s}x${s}.png"; done
  cat > "$dir/payload/wpmu/bin/wpmu" <<'STUB'
#!/bin/sh
# stand-in: --install-libs puts each file in ~/.wpmu/pkgs/<name>/<version>/ and ADDS a line to packages.json
case "${1:-}" in
  --install-libs) shift; for f in "$@"; do b=$(basename "$f" .mudcpk); n=${b%-*}; v=${b##*-}
      mkdir -p "$HOME/.wpmu/pkgs/$n/$v"; cp "$f" "$HOME/.wpmu/pkgs/$n/$v/package"
      grep -qx "$n $v" "$HOME/.wpmu/packages.json" 2>/dev/null || echo "$n $v" >> "$HOME/.wpmu/packages.json"; echo "installed $n $v"; done ;;
  --uninstall-libs) shift; for n in "$@"; do rm -rf "$HOME/.wpmu/pkgs/$n"; [ -f "$HOME/.wpmu/packages.json" ] && { grep -v "^$n " "$HOME/.wpmu/packages.json" > "$HOME/.wpmu/p.tmp" || true; mv "$HOME/.wpmu/p.tmp" "$HOME/.wpmu/packages.json"; }; echo "removed $n"; done ;;
  *) echo "wpmu stand-in" ;;
esac
STUB
  chmod +x "$dir/payload/wpmu/bin/wpmu"
  echo "scripts $ver" > "$dir/payload/wpmu/lib/wpmu/wpmu/startup.tf"
  for b in $(sed -n 's/.*seed = "\([^"]*\)\.mudcpk".*/\1/p' "$dir/installer.lua"); do echo "$b" > "$dir/payload/libs/$b.mudcpk"; done
}

OLD=$(git -C "$here" show "$OLD_REF:packages/WayPointMU/installer.lua" > "$scratch/old.lua" && echo "$scratch/old.lua") || fail "no installer.lua at $OLD_REF"
mkpkg "$scratch/pk-old" "$scratch/old.lua" 0.4.0-alpha.1
mkpkg "$scratch/pk-new" "$here/packages/WayPointMU/installer.lua" 0.4.6-beta.3

HOME=$scratch/home; export HOME; mkdir -p "$HOME"
run() { pkg=$1; shift; "$lsinst" run "$pkg/installer.lua" --yes --scope user --front console --offline --no-add-path "$@"; }

# 1. the old install
run "$scratch/pk-old" --component gui --component tui >"$scratch/old.log" 2>&1 || { cat "$scratch/old.log"; fail "the old install"; }
[ "$(cat "$HOME/.local/lib/wpmu/VERSION")" = "0.4.0-alpha.1" ] || fail "old install has the wrong version"
grep -q '"version": "0.4.0-alpha.1"' "$HOME/.local/state/lsinst/records/org.waypointmu.json" || fail "old record version"
ok "old install in place (0.4.0-alpha.1)"

# 2. the player's data
w=$HOME/.wpmu
mkdir -p "$w/worlds" "$w/gmcpkg" "$w/widgets" "$w/history"
echo '{"worlds":[{"name":"Test","host":"mush.example","port":4201}]}' > "$w/worlds/worlds.json"
echo 'saved_login_hint=player' > "$w/settings.json"
echo '{"enabled":["c/waypointmu/waypoint-chat"],"pins":{}}' > "$w/gmcpkg/state.json"
echo '{"chat":{"x":10,"y":20,"w":300,"h":200}}' > "$w/widgets/chat.json"
echo '/set my_setting=1' > "$HOME/.wpmurc"
echo 'line one' > "$w/history/Test.log"
mkdir -p "$HOME/Desktop"
( cd "$HOME" && find .wpmu .wpmurc -type f ! -path '.wpmu/pkgs/*' ! -name packages.json | sort | xargs sum ) > "$scratch/data.before"
cp "$w/packages.json" "$scratch/packages.before"
[ -s "$scratch/data.before" ] || fail "no data to compare"

# 3. a running WayPointMU stops the upgrade; nothing changes
proc=$scratch/proc; mkdir -p "$proc"; WPMU_SETUP_PROC=$proc; export WPMU_SETUP_PROC
mkdir -p "$proc/4242"; ln -s "$HOME/.local/bin/wpmu" "$proc/4242/exe"
if run "$scratch/pk-new" >"$scratch/run.log" 2>&1; then cat "$scratch/run.log"; fail "the upgrade went ahead over a running wpmu"; fi
grep -q "WayPointMU is running" "$scratch/run.log" || { cat "$scratch/run.log"; fail "no clear message about the running program"; }
grep -q "stop_running" "$scratch/run.log" || fail "the message does not say how to let setup close it"
[ "$(cat "$HOME/.local/lib/wpmu/VERSION")" = "0.4.0-alpha.1" ] || fail "a refused upgrade changed the install"
ok "a running wpmu stops the upgrade and changes nothing"

# 3b. with the option, setup asks the program to close (TERM) and goes on once it has
rm -rf "$proc/4242"
sh -c 'd=$1/$$; mkdir -p "$d"; ln -s "$2" "$d/exe"; trap "rm -rf \"$d\"; exit 0" TERM; while :; do sleep 0.1; done' x "$proc" "$HOME/.local/bin/waypointmu-client" &
bg=$!
sleep 1
run "$scratch/pk-new" --opt stop_running=true >"$scratch/run.log" 2>&1 || { cat "$scratch/run.log"; kill "$bg" 2>/dev/null || true; fail "the upgrade with stop_running failed"; }
wait "$bg" 2>/dev/null || true
grep -q "Asking WayPointMU to close" "$scratch/run.log" || { cat "$scratch/run.log"; fail "setup did not say it asked the program to close"; }
ok "stop_running asks a running client to close, then upgrades"

# 4. what the upgrade did
[ "$(cat "$HOME/.local/lib/wpmu/VERSION")" = "0.4.6-beta.3" ] || fail "wpmu's VERSION did not change"
grep -q '"version": "0.4.6-beta.3"' "$HOME/.local/state/lsinst/records/org.waypointmu.json" || fail "the record's version did not change"
grep -q "client 0.4.6-beta.3" "$HOME/.local/bin/waypointmu-client" || fail "the client program was not replaced"
grep -q "scripts 0.4.6-beta.3" "$HOME/.local/lib/wpmu/wpmu/startup.tf" || fail "wpmu's scripts were not replaced"
for b in $(sed -n 's/.*seed = "\([^"]*\)\.mudcpk".*/\1/p' "$scratch/pk-new/installer.lua"); do
  n=${b%-*}; v=${b##*-}
  [ -f "$HOME/.wpmu/pkgs/$n/$v/package" ] || fail "library $n $v did not arrive"
done
ok "versions changed, the new libraries arrived"

( cd "$HOME" && find .wpmu .wpmurc -type f ! -path '.wpmu/pkgs/*' ! -name packages.json | sort | xargs sum ) > "$scratch/data.after"
cmp -s "$scratch/data.before" "$scratch/data.after" || { diff "$scratch/data.before" "$scratch/data.after" || true; fail "the player's data changed"; }
# the index may gain entries (the real wpmu adds the new libraries to it); what was there stays
while IFS= read -r line; do grep -qxF "$line" "$w/packages.json" || fail "packages.json lost the entry: $line"; done < "$scratch/packages.before"
ok "worlds, settings, gmcpkg/state.json, widget files, .wpmurc, history: byte-identical; packages.json kept its entries"

# 5. a second run over the new install is quiet and changes nothing it should not (repair)
run "$scratch/pk-new" >"$scratch/again.log" 2>&1 || { cat "$scratch/again.log"; fail "a second run"; }
( cd "$HOME" && find .wpmu .wpmurc -type f ! -path '.wpmu/pkgs/*' ! -name packages.json | sort | xargs sum ) > "$scratch/data.again"
cmp -s "$scratch/data.before" "$scratch/data.again" || fail "the player's data changed on a repeat run"
ok "a repeat run keeps the data"

# 6. uninstall: the installer's files go, the player's data stays
"$lsinst" uninstall --app org.waypointmu --scope user --yes --front console >"$scratch/un.log" 2>&1 || { cat "$scratch/un.log"; fail "uninstall"; }
[ ! -e "$HOME/.local/bin/wpmu" ] && [ ! -e "$HOME/.local/bin/waypointmu-client" ] || fail "programs left after uninstall"
( cd "$HOME" && find .wpmu .wpmurc -type f ! -path '.wpmu/pkgs/*' ! -name packages.json | sort | xargs sum ) > "$scratch/data.un"
cmp -s "$scratch/data.before" "$scratch/data.un" || { diff "$scratch/data.before" "$scratch/data.un" || true; fail "uninstall touched the player's data"; }
ok "uninstall removes the programs and leaves the player's data"
echo "ALL OK (old $OLD_REF -> working copy)"
