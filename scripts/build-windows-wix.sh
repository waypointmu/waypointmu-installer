#!/bin/sh
# Builds the WiX Windows installer: the client MSI, the setup window (a managed Burn bootstrapper application), gmcpkg.exe
# (cross-compiled from the pinned GMCPKG_REF), manifest.json and the Burn bundle WayPointMU-Setup-<version>.exe with all of it
# inside, plus SHA256SUMS, into --out. No library MSIs: the client MSI carries the signed libraries the client declares (scripts/resolve-libs.py), and gmcpkg
# fetches newer ones from the registry at install time.
# Needs: python3, gh (GH_TOKEN set), 7z, go + git (to build gmcpkg), dotnet 8 SDK, and the WiX 5 CLI (`dotnet tool install -g wix --version 5.0.2`) with its extensions. Runs on a Windows CI runner
# (under bash); on macOS/Linux everything up to the MSI/bundle binding runs (wix itself supports only Windows).
#
#   scripts/build-windows-wix.sh [--out DIR] [--work DIR] [--webview2-file FILE]
#
#   --base-url   where the MSIs will be published, i.e. what manifest.json's urls start with.
#                Default: the GitHub release of this repository for the installer's tag (v<INSTALLER_VERSION>).
#   --qa-base-url  also build WayPointMU-Setup-QA-<ver>.exe, an online bundle whose download URLs start at URL (for example
#                http://127.0.0.1:8099 served from the folder holding the MSIs), plus manifest-qa.json. For testing the
#                download path without publishing anything. Never attach these to a release.
#   GMCPKG_SRC   a gmcpkg checkout at GMCPKG_REF   (default ../gmcpkg)
#   PACKAGES_DIR a packages checkout     (default ../packages)
#   WIX_EXE      the wix executable                 (default: wix; not WIX, which the Windows runners set to the WiX 3 folder)
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
. ./versions.env

out="$here/dist"; work="$here/build/windows-wix"; wv2=""
while [ $# -gt 0 ]; do
  case $1 in
    --out) out=$2; shift 2 ;;
    --work) work=$2; shift 2 ;;
    --webview2-file) wv2=$2; shift 2 ;;
    *) echo "usage: $0 [--out DIR] [--work DIR] [--webview2-file FILE]" >&2; exit 2 ;;
  esac
done
GMCPKG_SRC=${GMCPKG_SRC:-$here/../gmcpkg}
PACKAGES_DIR=${PACKAGES_DIR:-$here/../packages}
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
# for windows-manifest.py, which signs too
if command -v cygpath >/dev/null 2>&1; then BUILD_BASH=$(cygpath -w "$BASH"); export BUILD_BASH; fi
# a release build signs what it makes (scripts/windows-sign.sh); other builds leave WAYPOINT_SIGN unset
sign_file() { [ -z "${WAYPOINT_SIGN:-}" ] || bash "$WAYPOINT_SIGN" "$1"; }


echo "== inputs (client, libraries, signatures)"
$py fetch --work "$work" --packages "$PACKAGES_DIR" --gmcpkg-src "$GMCPKG_SRC"
. "$work/build.env"
mkdir -p "$out"; rm -f "$out"/WayPointMU-Setup-*.exe "$out"/*.msi "$out"/manifest*.json "$out"/SHA256SUMS*
icon="$here/packages/windows/icon.ico"

echo "== client MSI $CLIENT_MSI_VERSION"
wixrun build "$wx/Client.wxs" -arch x64 $exts \
  -d ClientExe="$work/waypointmu-client.exe" -d ClientVersion="$CLIENT_MSI_VERSION" -d IconFile="$icon" \
  -d LibsDir="$work/libs" \
  -o "$work/msi/WayPointMU-Client-$CLIENT_VERSION.msi"
sign_file "$work/msi/WayPointMU-Client-$CLIENT_VERSION.msi"

echo "== setup window (managed bootstrapper application)"
ba="$work/ba"; rm -rf "$ba"; mkdir -p "$ba"
dotnet build "$wx/ba/WpmuBA.csproj" -c Release -o "$ba" -v q -nologo
nugetdir=${NUGET_PACKAGES:-$HOME/.nuget/packages}
mba=$(find "$nugetdir/wixtoolset.bootstrapperapplicationapi" -path '*win-x64*' -name mbanative.dll | head -1)
[ -n "$mba" ] || die "mbanative.dll (win-x64) not found under $nugetdir"
cp "$mba" "$ba/mbanative.dll"
for f in WpmuBA.exe WixToolset.BootstrapperApplicationApi.dll mbanative.dll; do [ -f "$ba/$f" ] || die "$f was not built"; done

sign_file "$ba/WpmuBA.exe"

echo "== theme data, manifest and the includes it feeds"
$py theme --work "$work"
if [ -n "$wv2" ]; then $py manifest --work "$work" --out "$out" --webview2-file "$wv2"
else $py manifest --work "$work" --out "$out"; fi

echo "== bundle WayPointMU-Setup-$INSTALLER_VERSION.exe (client, gmcpkg, trust root and the setup window inside)"
name="WayPointMU-Setup-$INSTALLER_VERSION.exe"
wixrun build "$wx/Bundle.wxs" -arch x64 -ext WixToolset.BootstrapperApplications.wixext $exts \
  -i "$work/gen" -d GenDir="$work/gen" -d BaDir="$ba" -d WorkDir="$work" -d IconFile="$icon" -o "$out/$name"

# a Burn bundle is signed in two parts: the engine inside it, then the whole file
if [ -n "${WAYPOINT_SIGN:-}" ]; then
  wixrun burn detach "$out/$name" -engine "$work/engine.exe"
  sign_file "$work/engine.exe"
  wixrun burn reattach "$out/$name" -engine "$work/engine.exe" -o "$work/$name"
  sign_file "$work/$name"
  mv "$work/$name" "$out/$name"
fi

echo "== outputs"
ls -l "$out"
$py check --manifest "$out/manifest.json" --dir "$work"
# only the setup and its manifest are release files (the client MSI is inside the setup); SHA256SUMS lists exactly these
(cd "$out" && rm -f *.msi && sum "$name" manifest.json > SHA256SUMS && cat SHA256SUMS)
