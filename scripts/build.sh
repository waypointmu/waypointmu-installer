#!/bin/sh
# Bakes WayPointMU-Setup from released parts. Needs: gh (GH_TOKEN set), go, tar, sha256sum or shasum.
#
#   scripts/build.sh [--out DIR]
#
# It reads versions.env, downloads the lsinst, wpmu and client releases (checking their checksums),
# builds gmcpkg from the pinned commit, takes the seed libraries and the trust root from a checkout of
# packages and checks each library's signature, then runs `lsinst build`.
#
# Where the other repositories are (CI checks them out; on a workstation they are beside this one):
#   GMCPKG_SRC      a gmcpkg checkout at GMCPKG_REF          (default ../gmcpkg)
#   PACKAGES_DIR    a packages checkout           (default ../packages)
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
. ./versions.env

out="$here/dist"
[ "${1:-}" = "--out" ] && out=$2
GMCPKG_SRC=${GMCPKG_SRC:-$here/../gmcpkg}
PACKAGES_DIR=${PACKAGES_DIR:-$here/../packages}
work="$here/build"
rm -rf "$work"; mkdir -p "$work/dl" "$out"

die() { echo "build: $*" >&2; exit 1; }
sum() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
command -v gh >/dev/null || die "gh is needed"

# fetch REPO TAG PATTERN...  into build/dl/REPO-TAG/, then check every file against the release's SHA256SUMS, or, for a
# release that publishes none, against the checksum GitHub recorded for the asset when it was uploaded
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
  echo "$d"
}

# need REPO TAG ASSET...  stops with a clear message unless the release exists and carries every asset (the assets of
# wpmu and the client are made by CI when their tag is pushed: build only after that run has finished)
need() {
  repo=$1; tag=$2; shift 2
  have=$(gh release view "$tag" -R "$repo" --json assets --jq '.assets[].name' 2>/dev/null) ||
    die "$repo has no release $tag (tag pushed? CI finished and published it?)"
  for a in "$@"; do
    printf '%s\n' "$have" | grep -qx -- "$a" ||
      die "release $tag of $repo has no asset $a (CI still running, or it failed?). It has: $(printf '%s' "$have" | tr '\n' ' ')"
  done
}

echo "== checking the releases are complete"
wv=${WPMU_TAG#v}; cv=${CLIENT_TAG#v}
need waypointmu/lsinst "$LSINST_TAG" lsinst-linux-amd64 lsinst-linux-arm64 lsinst-gui-linux-amd64
need waypointmu/gmcpkg "$GMCPKG_TAG" gmcpkg-linux-amd64
need waypointmu/wpmu "$WPMU_TAG" "wpmu-$wv-linux-amd64.tar.gz"
need waypointmu/waypointmu-client "$CLIENT_TAG" "WaypointMU-$cv-linux-amd64.tar.gz"
# the libraries named in versions.env and in installer.lua are the same set, and each is in the registry checkout
lua_seeds=$(sed -n 's/.*seed = "\([^"]*\)\.mudcpk".*/\1/p' packages/WayPointMU/installer.lua | sort | tr '\n' ' ')
env_seeds=$(printf '%s\n' $SEED_LIBS | sort | tr '\n' ' ')
[ "$lua_seeds" = "$env_seeds" ] || die "SEED_LIBS (versions.env) and the seed = lines of installer.lua differ:
  versions.env: $env_seeds
  installer.lua: $lua_seeds"
for f in $SEED_LIBS; do
  [ -f "$PACKAGES_DIR/packages/$f.mudcpk" ] || die "$f is not in $PACKAGES_DIR/packages (is the registry checkout at the sequence that published it?)"
done

echo "== lsinst $LSINST_TAG"
ls_dir=$(fetch waypointmu/lsinst "$LSINST_TAG" 'lsinst-linux-*' 'lsinst-gui-linux-amd64')
chmod +x "$ls_dir"/lsinst-*
case "$(uname -m)" in x86_64|amd64) hostarch=amd64 ;; aarch64|arm64) hostarch=arm64 ;; *) die "unsupported builder" ;; esac
[ "$(uname -s)" = Linux ] || die "run this on Linux (the baker is the linux lsinst)"
lsinst="$ls_dir/lsinst-linux-$hostarch"
"$lsinst" version

pkg="$work/WayPointMU"
cp -R packages/WayPointMU "$pkg"
mkdir -p "$pkg/payload/client" "$pkg/payload/wpmu/bin" "$pkg/payload/wpmu/lib/wpmu" "$pkg/payload/libs" "$pkg/payload/tools" "$pkg/trust"

echo "== wpmu $WPMU_TAG"
w_dir=$(fetch waypointmu/wpmu "$WPMU_TAG" "wpmu-$wv-linux-amd64.tar.gz")
tar -xzf "$w_dir/wpmu-$wv-linux-amd64.tar.gz" -C "$work"
w="$work/wpmu-$wv-linux-amd64"
[ -x "$w/bin/wpmu" ] || die "the wpmu archive has no bin/wpmu"
cp "$w/bin/wpmu" "$pkg/payload/wpmu/bin/wpmu"
cp -R "$w/lib/wpmu/wpmu" "$pkg/payload/wpmu/lib/wpmu/wpmu"
[ -d "$w/lib/wpmu/docs" ] && cp -R "$w/lib/wpmu/docs" "$pkg/payload/wpmu/lib/wpmu/docs"

echo "== client $CLIENT_TAG"
c_dir=$(fetch waypointmu/waypointmu-client "$CLIENT_TAG" "WaypointMU-*-linux-amd64.tar.gz")
tar -xzf "$c_dir"/WaypointMU-*-linux-amd64.tar.gz -C "$work"
c=$(ls -d "$work"/WaypointMU-*-linux-amd64 | head -1)
[ -x "$c/WaypointMU" ] || die "the client archive has no WaypointMU"
cp -R "$c"/. "$pkg/payload/client/"
# the client's own libs/ is replaced by the signed seed libraries below; anything in it the installer would not carry is a mistake
if [ -d "$pkg/payload/client/libs" ]; then
  for f in "$pkg"/payload/client/libs/*.mudcpk; do
    [ -f "$f" ] || continue
    b=$(basename "$f" .mudcpk)
    # by name: the client may carry an older version than the seeds (a library published after the client was built); check-libs.py pins the seeds to the registry's latest
    n=${b%-*}
    case " $SEED_LIBS " in *" $n-"*) ;; *) die "the client carries $b.mudcpk but SEED_LIBS has no $n (update SEED_LIBS and installer.lua to the client's set)";; esac
  done
fi
rm -rf "$pkg/payload/client/libs" "$pkg/payload/client/install.sh"
# guard: the installer must pack current libraries (staged set and the client's embedded cairn = the registry's latest)
python3 scripts/check-libs.py --packages "$PACKAGES_DIR" --client-binary "$pkg/payload/client/WaypointMU" \
  --seed-libs "$SEED_LIBS" --lua packages/WayPointMU/installer.lua || die "library drift (see above)"

echo "== gmcpkg $GMCPKG_REF"
[ "$(git -C "$GMCPKG_SRC" rev-parse HEAD)" = "$GMCPKG_REF" ] || die "$GMCPKG_SRC is not at $GMCPKG_REF"
g_dir=$(fetch waypointmu/gmcpkg "$GMCPKG_TAG" gmcpkg-linux-amd64)
cp "$g_dir/gmcpkg-linux-amd64" "$pkg/payload/tools/gmcpkg-amd64"
chmod 755 "$pkg/payload/tools/gmcpkg-amd64"
gmcpkg="$work/gmcpkg-host"
(cd "$GMCPKG_SRC" && GOWORK=off CGO_ENABLED=0 go build -trimpath -o "$gmcpkg" ./cmd/gmcpkg)

echo "== trust root and seed libraries"
cp "$PACKAGES_DIR/root/1.json" "$pkg/trust/gmcp-root-1.json"
for f in $SEED_LIBS; do
  src="$PACKAGES_DIR/packages/$f.mudcpk"
  [ -f "$src" ] || die "$f is not in $PACKAGES_DIR/packages"
  "$gmcpkg" verify -root "$pkg/trust/gmcp-root-1.json" "$src" || die "$f does not verify against the root"
  cp "$src" "$pkg/payload/libs/"
done

echo "== versions"
# installer.lua names the client's and wpmu's versions on two lines; they come from the tags here
awk -v c="$cv" -v w="$wv" -v i="${INSTALLER_VERSION:-$cv}" '
  /^local INSTALLER_VERSION = / { print "local INSTALLER_VERSION = \"" i "\""; next }
  /^local VERSION = /      { print "local VERSION = \"" c "\""; next }
  /^local WPMU_VERSION = / { print "local WPMU_VERSION = \"" w "\""; next }
  { print }' "$pkg/installer.lua" > "$pkg/installer.lua.new" && mv "$pkg/installer.lua.new" "$pkg/installer.lua"
grep -n '^local \(INSTALLER_\|WPMU_\)\?VERSION' "$pkg/installer.lua"

echo "== baking"
"$lsinst" build "$pkg" -o "$out/WayPointMU-Setup" \
  --runtime "$ls_dir/lsinst-linux-amd64" --gui "$ls_dir/lsinst-gui-linux-amd64" \
  --platform linux/amd64 --force
"$lsinst" inspect-bundle "$out/WayPointMU-Setup" > "$out/CONTENTS.txt"
# the same file in a tarball, which keeps the executable bit (a browser download of the bare file does not)
(cd "$out" && chmod 755 WayPointMU-Setup && tar -czf WayPointMU-Setup.tar.gz WayPointMU-Setup)
(cd "$out" && sum WayPointMU-Setup WayPointMU-Setup.tar.gz > SHA256SUMS && cat SHA256SUMS)
