#!/bin/sh
# Bakes WayPointMU-Setup-<version>.exe, the Windows installer, from released parts. Runs on Linux (or Windows CI under
# bash) and needs: gh (GH_TOKEN set), go, makensis, sha256sum or shasum; 7z only if the client release has no bare .exe.
#
#   scripts/build-windows.sh [--out DIR]
#
# It reads versions.env (INSTALLER_VERSION, CLIENT_TAG, SEED_LIBS, GMCPKG_REF), downloads the client's Windows program
# from its release (checking its checksum), takes the seed libraries and the trust root from a waypointmu-packages
# checkout and checks each library's signature with gmcpkg, then runs makensis on packages/windows/WayPointMU.nsi.
# SEED_LIBS is the one list for both installers: this script reads it and nothing else names libraries.
#
#   GMCPKG_SRC      a gmcpkg checkout at GMCPKG_REF          (default ../gmcpkg)
#   PACKAGES_DIR    a waypointmu-packages checkout           (default ../waypointmu-packages)
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
. ./versions.env

out="$here/dist"
[ "${1:-}" = "--out" ] && out=$2
GMCPKG_SRC=${GMCPKG_SRC:-$here/../gmcpkg}
PACKAGES_DIR=${PACKAGES_DIR:-$here/../waypointmu-packages}
work="$here/build/windows"
rm -rf "$work"; mkdir -p "$work/dl" "$work/libs" "$out"

die() { echo "build-windows: $*" >&2; exit 1; }
sum() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
command -v gh >/dev/null || die "gh is needed"
command -v makensis >/dev/null || die "makensis is needed (apt-get install nsis; choco install nsis)"
command -v go >/dev/null || die "go is needed (to build gmcpkg, which checks the libraries' signatures)"

# fetch REPO TAG PATTERN...  into build/windows/dl/REPO-TAG/, checking every file against the release's SHA256SUMS or,
# for a release without one, the digest GitHub recorded for the asset (same as scripts/build.sh)
fetch() {
  repo=$1; tag=$2; shift 2
  d="$work/dl/$(basename "$repo")-$tag"; mkdir -p "$d"
  for p in "$@"; do gh release download "$tag" -R "$repo" -D "$d" -p "$p" --clobber; done
  if gh release download "$tag" -R "$repo" -D "$d" -p SHA256SUMS --clobber 2>/dev/null; then
    (cd "$d" && for f in *; do [ "$f" = SHA256SUMS ] && continue
       want=$(grep "  $f\$" SHA256SUMS | cut -d' ' -f1); [ -n "$want" ] || { echo "no checksum for $f"; exit 1; }
       got=$(sum "$f" | cut -d' ' -f1); [ "$want" = "$got" ] || { echo "checksum mismatch: $f"; exit 1; }
     done) || die "$repo $tag: checksum check failed"
  else
    (cd "$d" && for f in *; do
       want=$(gh api "repos/$repo/releases/tags/$tag" --jq ".assets[] | select(.name==\"$f\") | .digest" | sed 's/^sha256://')
       [ -n "$want" ] || { echo "no checksum published for $f"; exit 1; }
       got=$(sum "$f" | cut -d' ' -f1); [ "$want" = "$got" ] || { echo "checksum mismatch: $f"; exit 1; }
     done) || die "$repo $tag: checksum check failed"
  fi
}

cv=${CLIENT_TAG#v}
iv=${INSTALLER_VERSION:-$cv}
# the file's version resource wants a.b.c.d: 0.4.5-beta.3 -> 0.4.5.3, 0.4.5 -> 0.4.5.0
num=$(printf '%s' "$iv" | sed -n 's/^\([0-9][0-9]*\)\.\([0-9][0-9]*\)\.\([0-9][0-9]*\)\(-[A-Za-z]*\.\{0,1\}\([0-9][0-9]*\)\)\{0,1\}.*$/\1.\2.\3.\5/p')
[ -n "$num" ] || die "INSTALLER_VERSION '$iv' is not like 0.4.5 or 0.4.5-beta.3"
case $num in *.) num="${num}0" ;; esac

echo "== client $CLIENT_TAG (Windows)"
bare="WaypointMU-$cv-windows-amd64.exe"
setup="WaypointMU-$cv-windows-amd64-setup.exe"
have=$(gh release view "$CLIENT_TAG" -R waypointmu/waypointmu-client --json assets --jq '.assets[].name' 2>/dev/null) ||
  die "waypointmu-client has no release $CLIENT_TAG (tag pushed? CI finished and published it?)"
exe="$work/waypointmu-client.exe"
if printf '%s\n' "$have" | grep -qx -- "$bare"; then
  fetch waypointmu/waypointmu-client "$CLIENT_TAG" "$bare"
  cp "$work/dl/waypointmu-client-$CLIENT_TAG/$bare" "$exe"
elif printf '%s\n' "$have" | grep -qx -- "$setup"; then
  # the client's CI publishes only its own setup (made by Wails); the program is inside it as waypointmu-client.exe
  echo "no bare $bare in the release; taking the program out of $setup"
  command -v 7z >/dev/null || die "7z is needed to unpack $setup (apt-get install p7zip-full)"
  fetch waypointmu/waypointmu-client "$CLIENT_TAG" "$setup"
  mkdir -p "$work/unpack"
  7z x -y -o"$work/unpack" "$work/dl/waypointmu-client-$CLIENT_TAG/$setup" waypointmu-client.exe >/dev/null ||
    die "could not unpack $setup"
  cp "$work/unpack/waypointmu-client.exe" "$exe"
else
  die "release $CLIENT_TAG of waypointmu-client has neither $bare nor $setup. It has: $(printf '%s' "$have" | tr '\n' ' ')"
fi
[ "$(head -c2 "$exe")" = MZ ] || die "$exe is not a Windows program"
[ "$(wc -c < "$exe")" -gt 1000000 ] || die "$exe is too small to be the client"

echo "== gmcpkg $GMCPKG_REF"
[ "$(git -C "$GMCPKG_SRC" rev-parse HEAD)" = "$GMCPKG_REF" ] || die "$GMCPKG_SRC is not at $GMCPKG_REF"
gmcpkg="$work/gmcpkg-host"
(cd "$GMCPKG_SRC" && GOWORK=off CGO_ENABLED=0 go build -trimpath -o "$gmcpkg" ./cmd/gmcpkg)

echo "== trust root and seed libraries"
root="$PACKAGES_DIR/root/1.json"
[ -f "$root" ] || die "no trust root at $root"
cmp -s "$root" packages/WayPointMU/trust/gmcp-root-1.json || die "the registry's root/1.json differs from packages/WayPointMU/trust/gmcp-root-1.json"
[ -n "${SEED_LIBS:-}" ] || die "SEED_LIBS is empty in versions.env"
for f in $SEED_LIBS; do
  src="$PACKAGES_DIR/packages/$f.mudcpk"
  [ -f "$src" ] || die "$f is not in $PACKAGES_DIR/packages (is the registry checkout at the sequence that published it?)"
  "$gmcpkg" verify -root "$root" "$src" || die "$f does not verify against the root"
  cp "$src" "$work/libs/"
done

echo "== baking WayPointMU-Setup-$iv.exe (client $cv)"
name="WayPointMU-Setup-$iv.exe"
makensis -V2 \
  -DOUT_FILE="$out/$name" -DCLIENT_EXE="$exe" -DLIBS_DIR="$work/libs" \
  -DAPP_VERSION="$iv" -DAPP_VERSION_NUM="$num" -DCLIENT_VERSION="$cv" \
  -DICON_FILE="$here/packages/windows/icon.ico" packages/windows/WayPointMU.nsi
ls "$work/libs" > "$out/CONTENTS-windows.txt"
(cd "$out" && sum "$name" > "$name.sha256" && cat "$name.sha256")
