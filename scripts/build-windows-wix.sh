#!/bin/sh
# Builds the WiX Windows installer: the client MSI, one small MSI per library, manifest.json and the Burn bootstrapper
# WayPointMU-Setup-<version>.exe, plus SHA256SUMS, into --out. Needs: python3, gh (GH_TOKEN set), 7z, go + git (to build
# gmcpkg), and the WiX 5 CLI (`dotnet tool install -g wix --version 5.0.2`) with its extensions. Runs on a Windows CI runner
# (under bash); on macOS/Linux everything up to the MSI/bundle binding runs (wix itself supports only Windows).
#
#   scripts/build-windows-wix.sh [--out DIR] [--base-url URL] [--qa-base-url URL] [--work DIR] [--webview2-file FILE]
#
#   --base-url   where the MSIs will be published, i.e. what manifest.json's urls start with.
#                Default: the GitHub release of this repository for the installer's tag (v<INSTALLER_VERSION>).
#   --qa-base-url  also build WayPointMU-Setup-QA-<ver>.exe, an online bundle whose download URLs start at URL (for example
#                http://127.0.0.1:8099 served from the folder holding the MSIs), plus manifest-qa.json. For testing the
#                download path without publishing anything. Never attach these to a release.
#   GMCPKG_SRC   a gmcpkg checkout at GMCPKG_REF   (default ../gmcpkg)
#   PACKAGES_DIR a waypointmu-packages checkout     (default ../waypointmu-packages)
#   WIX_EXE      the wix executable                 (default: wix; not WIX, which the Windows runners set to the WiX 3 folder)
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
. ./versions.env

out="$here/dist"; work="$here/build/windows-wix"; base=""; wv2=""; qa=""
while [ $# -gt 0 ]; do
  case $1 in
    --out) out=$2; shift 2 ;;
    --work) work=$2; shift 2 ;;
    --base-url) base=$2; shift 2 ;;
    --qa-base-url) qa=$2; shift 2 ;;
    --webview2-file) wv2=$2; shift 2 ;;
    *) echo "usage: $0 [--out DIR] [--base-url URL] [--qa-base-url URL] [--work DIR] [--webview2-file FILE]" >&2; exit 2 ;;
  esac
done
GMCPKG_SRC=${GMCPKG_SRC:-$here/../gmcpkg}
PACKAGES_DIR=${PACKAGES_DIR:-$here/../waypointmu-packages}
WIX=${WIX_EXE:-wix}
die() { echo "build-windows-wix: $*" >&2; exit 1; }
sum() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
command -v python3 >/dev/null || die "python3 is needed"
"$WIX" --version >/dev/null 2>&1 || die "wix is needed (dotnet tool install -g wix --version 5.0.2)"
py="python3 $here/scripts/windows-manifest.py"
wx=packages/windows-wix
exts="-ext WixToolset.Util.wixext"
# WiX prints one warning on non-Windows hosts (WIX0000: undefined behaviour); keep the rest
wixrun() { "$WIX" "$@"; }

iv_tag=v${INSTALLER_VERSION:-${CLIENT_TAG#v}}
[ -n "$base" ] || base="https://github.com/waypointmu/waypointmu-installer/releases/download/$iv_tag"

echo "== inputs (client, libraries, signatures)"
$py fetch --work "$work" --packages "$PACKAGES_DIR" --gmcpkg-src "$GMCPKG_SRC"
. "$work/build.env"
mkdir -p "$out"; rm -f "$out"/WayPointMU-Setup-*.exe "$out"/*.msi "$out"/manifest*.json "$out"/SHA256SUMS
icon="$here/packages/windows/icon.ico"

echo "== client MSI $CLIENT_MSI_VERSION"
wixrun build "$wx/Client.wxs" -arch x64 $exts \
  -d ClientExe="$work/waypointmu-client.exe" -d ClientVersion="$CLIENT_MSI_VERSION" -d IconFile="$icon" \
  -o "$work/msi/WayPointMU-Client-$CLIENT_VERSION.msi"

echo "== library MSIs"
tab=$(printf '\t')
while IFS="$tab" read -r id ver file uc title; do
  [ -n "$id" ] || continue
  wixrun build "$wx/Library.wxs" -arch x64 \
    -d LibId="$id" -d LibTitle="$title" -d LibVersion="$ver" -d LibFile="$work/libs/$file" -d LibFileName="$file" \
    -d LibUpgradeCode="$uc" -o "$work/msi/lib-$id-$ver.msi"
done < "$work/libs.tsv"

echo "== theme, manifest and the includes it feeds"
$py theme --work "$work"
if [ -n "$wv2" ]; then $py manifest --work "$work" --out "$out" --base-url "$base" --webview2-file "$wv2"
else $py manifest --work "$work" --out "$out" --base-url "$base"; fi

echo "== bundle WayPointMU-Setup-$INSTALLER_VERSION.exe"
name="WayPointMU-Setup-$INSTALLER_VERSION.exe"
wixrun build "$wx/Bundle.wxs" -arch x64 -ext WixToolset.BootstrapperApplications.wixext $exts \
  -i "$work/gen" -d GenDir="$work/gen" -d IconFile="$icon" -o "$out/$name"

echo "== offline bundle (every package embedded, needs no network): WayPointMU-Setup-Offline-$INSTALLER_VERSION.exe"
oname="WayPointMU-Setup-Offline-$INSTALLER_VERSION.exe"
if [ -n "$wv2" ]; then $py manifest --work "$work" --out "$work/offline-manifest" --base-url "$base" --webview2-file "$wv2" --embed
else $py manifest --work "$work" --out "$work/offline-manifest" --base-url "$base" --embed; fi
wixrun build "$wx/Bundle.wxs" -arch x64 -ext WixToolset.BootstrapperApplications.wixext $exts \
  -i "$work/gen-offline" -d GenDir="$work/gen-offline" -d IconFile="$icon" -o "$out/$oname"

if [ -n "$qa" ]; then
  echo "== QA online bundle (downloads from $qa): WayPointMU-Setup-QA-$INSTALLER_VERSION.exe"
  qname="WayPointMU-Setup-QA-$INSTALLER_VERSION.exe"
  if [ -n "$wv2" ]; then $py manifest --work "$work" --out "$work/qa-manifest" --base-url "$qa" --webview2-file "$wv2" --variant qa
  else $py manifest --work "$work" --out "$work/qa-manifest" --base-url "$qa" --variant qa; fi
  wixrun build "$wx/Bundle.wxs" -arch x64 -ext WixToolset.BootstrapperApplications.wixext $exts \
    -i "$work/gen-qa" -d GenDir="$work/gen-qa" -d IconFile="$icon" -o "$out/$qname"
  cp "$work/qa-manifest/manifest.json" "$out/manifest-qa.json"
fi

echo "== outputs"
for f in "$work"/msi/*.msi; do b=$(basename "$f"); [ -f "$out/$b" ] && cmp -s "$f" "$out/$b" || cp "$f" "$out/$b"; done
ls -l "$out"
$py check --manifest "$out/manifest.json" --dir "$out"
(cd "$out" && sum "$name" "$oname" manifest.json *.msi > SHA256SUMS && cat SHA256SUMS)
# the QA files are checksummed apart, so SHA256SUMS lists exactly what a release would carry
[ -z "$qa" ] || (cd "$out" && sum "$qname" manifest-qa.json > SHA256SUMS-QA && cat SHA256SUMS-QA)
