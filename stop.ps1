$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
  Start-Process -FilePath 'powershell' -Verb RunAs -ArgumentList $argsList | Out-Null
  exit 0
}

$here = Split-Path -Parent $PSCommandPath
$pidFile = Join-Path $here 'websockify.pid'

if (Test-Path $pidFile) {
  $pid = (Get-Content $pidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
  if ($pid -match '^\d+$') {
    try { Stop-Process -Id ([int]$pid) -Force -ErrorAction SilentlyContinue } catch {}
  }
  Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
}

$port = 6080
$conns = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
foreach ($c in $conns) {
  try { Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue } catch {}
}

Write-Host "Stopped noVNC (port $port)."
