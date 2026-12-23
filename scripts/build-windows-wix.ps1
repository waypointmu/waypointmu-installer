# PowerShell twin of scripts/build-windows-wix.sh for a Windows machine without bash. Same steps, same outputs.
#   scripts\build-windows-wix.ps1 [-Out DIR] [-Work DIR] [-BaseUrl URL] [-WebView2File FILE]
# Needs: python3, gh (GH_TOKEN set), 7z, go + git, wix 5.0.2 (dotnet tool) with its extensions.
#   $env:GMCPKG_SRC (default ..\gmcpkg), $env:PACKAGES_DIR (default ..\waypointmu-packages)
param(
  [string]$Out = "",
  [string]$Work = "",
  [string]$BaseUrl = "",
  [string]$WebView2File = ""
)
$ErrorActionPreference = "Stop"
$here = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $here
if (-not $Out)  { $Out  = Join-Path $here "dist" }
if (-not $Work) { $Work = Join-Path $here "build\windows-wix" }
$env_ = @{}
Get-Content (Join-Path $here "versions.env") | ForEach-Object {
  if ($_ -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { $env_[$Matches[1]] = $Matches[2].Trim().Trim('"').Trim("'") }
}
$gmcpkgSrc = if ($env:GMCPKG_SRC) { $env:GMCPKG_SRC } else { Join-Path $here "..\gmcpkg" }
$packages  = if ($env:PACKAGES_DIR) { $env:PACKAGES_DIR } else { Join-Path $here "..\waypointmu-packages" }
$iv = if ($env_["INSTALLER_VERSION"]) { $env_["INSTALLER_VERSION"] } else { $env_["CLIENT_TAG"].TrimStart("v") }
if (-not $BaseUrl) { $BaseUrl = "https://github.com/waypointmu/waypointmu-installer/releases/download/v$iv" }

function Run([string]$exe, [string[]]$a) {
  & $exe @a
  if ($LASTEXITCODE -ne 0) { throw "$exe failed with $LASTEXITCODE" }
}
$py = "python"; if (Get-Command python3 -ErrorAction SilentlyContinue) { $py = "python3" }
$manifest = Join-Path $here "scripts\windows-manifest.py"
$wx = Join-Path $here "packages\windows-wix"
$icon = Join-Path $here "packages\windows\icon.ico"

Write-Host "== inputs (client, libraries, signatures)"
Run $py @($manifest, "fetch", "--work", $Work, "--packages", $packages, "--gmcpkg-src", $gmcpkgSrc)
$b = @{}
Get-Content (Join-Path $Work "build.env") | ForEach-Object { $k, $v = $_ -split "=", 2; $b[$k] = $v }
New-Item -ItemType Directory -Force $Out | Out-Null
Get-ChildItem $Out -Include "WayPointMU-Setup-*.exe","*.msi","manifest.json","SHA256SUMS" -Recurse -ErrorAction SilentlyContinue | Remove-Item -Force

Write-Host "== client MSI $($b['CLIENT_MSI_VERSION'])"
Run "wix" @("build", (Join-Path $wx "Client.wxs"), "-arch", "x64", "-ext", "WixToolset.Util.wixext",
  "-d", "ClientExe=$Work\waypointmu-client.exe", "-d", "ClientVersion=$($b['CLIENT_MSI_VERSION'])", "-d", "IconFile=$icon",
  "-o", "$Work\msi\WayPointMU-Client-$($b['CLIENT_VERSION']).msi")

Write-Host "== library MSIs"
Get-Content (Join-Path $Work "libs.tsv") | Where-Object { $_ } | ForEach-Object {
  $id, $ver, $file, $uc, $title = $_ -split "`t", 5
  Run "wix" @("build", (Join-Path $wx "Library.wxs"), "-arch", "x64",
    "-d", "LibId=$id", "-d", "LibTitle=$title", "-d", "LibVersion=$ver", "-d", "LibFile=$Work\libs\$file",
    "-d", "LibFileName=$file", "-d", "LibUpgradeCode=$uc", "-o", "$Work\msi\lib-$id-$ver.msi")
}

Write-Host "== theme, manifest and the includes it feeds"
Run $py @($manifest, "theme", "--work", $Work)
$m = @($manifest, "manifest", "--work", $Work, "--out", $Out, "--base-url", $BaseUrl)
if ($WebView2File) { $m += @("--webview2-file", $WebView2File) }
Run $py $m

Write-Host "== bundle WayPointMU-Setup-$iv.exe"
$name = "WayPointMU-Setup-$iv.exe"
$gen = Join-Path $Work "gen"
Run "wix" @("build", (Join-Path $wx "Bundle.wxs"), "-arch", "x64", "-ext", "WixToolset.BootstrapperApplications.wixext",
  "-ext", "WixToolset.Util.wixext", "-i", $gen, "-d", "GenDir=$gen", "-d", "IconFile=$icon", "-o", "$Out\$name")

Write-Host "== offline bundle (every package embedded)"
$oname = "WayPointMU-Setup-Offline-$iv.exe"
$om = @($manifest, "manifest", "--work", $Work, "--out", "$Work\offline-manifest", "--base-url", $BaseUrl, "--embed")
if ($WebView2File) { $om += @("--webview2-file", $WebView2File) }
Run $py $om
$ogen = Join-Path $Work "gen-offline"
Run "wix" @("build", (Join-Path $wx "Bundle.wxs"), "-arch", "x64", "-ext", "WixToolset.BootstrapperApplications.wixext",
  "-ext", "WixToolset.Util.wixext", "-i", $ogen, "-d", "GenDir=$ogen", "-d", "IconFile=$icon", "-o", "$Out\$oname")

Write-Host "== outputs"
Copy-Item "$Work\msi\*.msi" $Out
Run $py @($manifest, "check", "--manifest", "$Out\manifest.json", "--dir", $Out)
$lines = Get-ChildItem $Out -Include $name,$oname,"manifest.json","*.msi" -Recurse |
  ForEach-Object { "{0}  {1}" -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower(), $_.Name }
$lines | Set-Content -Encoding ascii (Join-Path $Out "SHA256SUMS")
$lines
