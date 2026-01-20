param(
  [switch] $DryRun
)

$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
  if ($DryRun) { $argsList += @('-DryRun') }
  Start-Process -FilePath 'powershell' -Verb RunAs -ArgumentList $argsList | Out-Null
  exit 0
}

$installDir = Join-Path $env:ProgramData 'noVNC-oneclick'
$taskName = 'noVNC-OneClick'

if ($DryRun) {
  Write-Host "DRYRUN: would stop service in $installDir"
  Write-Host "DRYRUN: would delete scheduled task $taskName"
  Write-Host "DRYRUN: would remove $installDir"
  exit 0
}

if (Test-Path (Join-Path $installDir 'stop.ps1')) {
  & (Join-Path $installDir 'stop.ps1') | Out-Host
}

schtasks /Delete /TN $taskName /F 2>$null | Out-Null

if (Test-Path $installDir) {
  Remove-Item $installDir -Recurse -Force
}

Write-Host 'Uninstalled.'
