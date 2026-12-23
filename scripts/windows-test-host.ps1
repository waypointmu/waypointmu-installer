# Serves a folder over HTTP on loopback so the QA bundle (WayPointMU-Setup-QA-<ver>.exe, built with
# --qa-base-url http://127.0.0.1:8099) can download its MSIs without any release existing. For test machines only.
#   powershell -File windows-test-host.ps1 -Root C:\qa\dist [-Port 8099] [-Log C:\qa\host.log]
# Run elevated or as SYSTEM (an HttpListener prefix needs it). Stop with Stop-Process on its id.
param([Parameter(Mandatory)][string]$Root, [int]$Port = 8099, [string]$Log = "")
$ErrorActionPreference = "Stop"
$Root = (Resolve-Path $Root).Path
$l = New-Object System.Net.HttpListener
$l.Prefixes.Add("http://127.0.0.1:$Port/")
$l.Start()
while ($l.IsListening) {
  $c = $l.GetContext()
  $name = [IO.Path]::GetFileName($c.Request.Url.LocalPath)
  $p = Join-Path $Root $name
  if ($name -and (Test-Path -LiteralPath $p -PathType Leaf)) {
    $b = [IO.File]::ReadAllBytes($p)
    $c.Response.ContentLength64 = $b.Length
    $c.Response.OutputStream.Write($b, 0, $b.Length)
    $code = 200
  } else { $c.Response.StatusCode = 404; $code = 404 }
  $c.Response.Close()
  if ($Log) { Add-Content $Log ("{0} {1} {2}" -f (Get-Date -Format s), $code, $c.Request.Url.LocalPath) }
}
