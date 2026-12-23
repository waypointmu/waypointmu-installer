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
  $code = 500
  try {
    $name = [IO.Path]::GetFileName($c.Request.Url.LocalPath)
    $p = Join-Path $Root $name
    if ($name -and (Test-Path -LiteralPath $p -PathType Leaf)) {
      $len = (Get-Item -LiteralPath $p).Length
      $c.Response.ContentLength64 = $len
      if ($c.Request.HttpMethod -ne "HEAD") {   # Burn asks for size and time with HEAD first
        $fs = [IO.File]::OpenRead($p)
        try { $fs.CopyTo($c.Response.OutputStream) } finally { $fs.Dispose() }
      }
      $code = 200
    } else { $c.Response.StatusCode = 404; $code = 404 }
  } catch { $code = "ERR " + $_.Exception.Message }
  try { $c.Response.Close() } catch { }
  if ($Log) { Add-Content $Log ("{0} {1} {2} {3}" -f (Get-Date -Format s), $code, $c.Request.HttpMethod, $c.Request.Url.LocalPath) }
}
