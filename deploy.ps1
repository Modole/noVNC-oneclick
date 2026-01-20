param(
  [switch] $DryRun,
  [switch] $KeepOpen
)

$ErrorActionPreference = 'Stop'

$ProgressPreference = 'SilentlyContinue'

$logPath = Join-Path $env:TEMP 'noVNC-oneclick-deploy.log'
try { Stop-Transcript | Out-Null } catch {}
try { Start-Transcript -Path $logPath -Append | Out-Null } catch {}
Write-Host "Log: $logPath"

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
  if ($DryRun) { $argsList += @('-DryRun') }
  if ($KeepOpen) { $argsList += @('-KeepOpen') }
  Start-Process -FilePath 'powershell' -Verb RunAs -ArgumentList $argsList | Out-Null
  Write-Host 'Elevation requested: check the new window.'
  if ($KeepOpen) { Read-Host 'Press Enter to close' | Out-Null }
  exit 0
}

function Enable-Tls12 {
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  } catch {}
}

function Get-Winget {
  $wg = Get-Command winget -ErrorAction SilentlyContinue
  if ($null -eq $wg) { return $null }
  return $wg.Source
}

function Download-File([string] $url, [string] $outFile) {
  Enable-Tls12
  if ($DryRun) { Write-Host "DRYRUN: would download $url -> $outFile"; return }
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $outFile) | Out-Null
  Write-Host "Downloading: $url"
  Invoke-WebRequest -Uri $url -OutFile $outFile -UseBasicParsing
}

function Download-FileFromAny([string[]] $urls, [string] $outFile) {
  $errors = @()
  foreach ($u in $urls) {
    try {
      Download-File $u $outFile
      return $u
    } catch {
      $errors += ($_ | Out-String)
    }
  }
  throw ("All download URLs failed:`n" + ($urls -join "`n") + "`n`n" + ($errors -join "`n"))
}

function Find-Python {
  $cmd = Get-Command python -ErrorAction SilentlyContinue
  if ($null -ne $cmd) {
    if ($cmd.Source -notlike "*\\WindowsApps\\python.exe") {
      return $cmd.Source
    }
  }

  $candidates = @(
    (Join-Path $env:ProgramFiles 'Python312\python.exe'),
    (Join-Path $env:LocalAppData 'Programs\Python\Python312\python.exe'),
    (Join-Path $env:ProgramFiles 'Python313\python.exe'),
    (Join-Path $env:LocalAppData 'Programs\Python\Python313\python.exe'),
    (Join-Path $env:ProgramFiles 'Python311\python.exe'),
    (Join-Path $env:LocalAppData 'Programs\Python\Python311\python.exe')
  )
  foreach ($p in $candidates) {
    if (Test-Path $p) { return $p }
  }
  return $null
}

function Test-RealPython([string] $pythonExe) {
  if ([string]::IsNullOrWhiteSpace($pythonExe)) { return $false }
  if ($pythonExe -like "*\\WindowsApps\\python.exe") { return $false }
  if (-not (Test-Path $pythonExe)) { return $false }
  try {
    $out = & $pythonExe -c "import sys; print(sys.executable)" 2>$null
    if ($LASTEXITCODE -ne 0) { return $false }
    if ([string]::IsNullOrWhiteSpace($out)) { return $false }
    if ($out -like "*\\WindowsApps\\python.exe*") { return $false }
    return $true
  } catch {
    return $false
  }
}

function Ensure-Python {
  $existing = Find-Python
  if ($null -ne $existing -and (Test-RealPython $existing)) { return $existing }

  $wg = Get-Winget
  if ($null -ne $wg) {
    if ($DryRun) {
      Write-Host 'DRYRUN: would install Python via winget'
      return 'python'
    }
    winget install --id Python.Python.3.12 -e --scope machine --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "winget install Python failed with exit code $LASTEXITCODE" }
    $after = Find-Python
    if ($null -ne $after -and (Test-RealPython $after)) { return $after }
  }

  $archFolder = 'win32'
  $archTag = 'win32'
  try {
    $osArch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
    if ($osArch -eq 'arm64') { $archFolder = 'arm64'; $archTag = 'arm64' }
    elseif ([Environment]::Is64BitOperatingSystem) { $archFolder = 'amd64'; $archTag = 'amd64' }
  } catch {
    if ([Environment]::Is64BitOperatingSystem) { $archFolder = 'amd64'; $archTag = 'amd64' }
  }

  $pythonVersions = @(
    '3.12.12','3.12.11','3.12.10','3.12.9','3.12.8','3.12.7','3.12.6','3.12.5','3.12.4','3.12.3','3.12.2','3.12.1','3.12.0'
  )

  $downloaded = $false
  $tmp = $null
  foreach ($v in $pythonVersions) {
    $fileName = "python-$v-$archTag.exe"
    $tmp = Join-Path $env:TEMP $fileName
    $urls = @(
      "https://www.python.org/ftp/python/$v/$fileName",
      "https://www.python.org/ftp/python/$v/$archFolder/$fileName"
    )
    try {
      Download-FileFromAny $urls $tmp | Out-Null
      $downloaded = $true
      break
    } catch {
    }
  }
  if (-not $downloaded) {
    throw "Python download failed for all candidate versions."
  }

  if ($DryRun) { return 'python' }

  $args = @(
    '/quiet',
    'InstallAllUsers=1',
    'PrependPath=1',
    'Include_pip=1',
    'Include_test=0',
    'Shortcuts=0'
  )
  $p = Start-Process -FilePath $tmp -ArgumentList $args -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "Python installer failed with exit code $($p.ExitCode)" }

  $after2 = Find-Python
  if ($null -eq $after2 -or -not (Test-RealPython $after2)) { throw "Python installation completed but python.exe was not found or not runnable: $after2" }
  return $after2
}

function Ensure-TightVnc {
  $svc = Get-Service -Name tvnserver -ErrorAction SilentlyContinue
  if ($null -ne $svc) { return }

  $wg = Get-Winget
  if ($null -ne $wg) {
    if ($DryRun) { Write-Host 'DRYRUN: would install TightVNC via winget'; return }
    winget install --id GlavSoft.TightVNC -e --scope machine --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "winget install TightVNC failed with exit code $LASTEXITCODE" }
    return
  }

  $tvncVersion = '2.8.85'
  $url = "https://www.tightvnc.com/download/$tvncVersion/tightvnc-$tvncVersion-gpl-setup-64bit.msi"
  $tmp = Join-Path $env:TEMP "tightvnc-$tvncVersion-x64.msi"
  Download-File $url $tmp

  if ($DryRun) { return }

  $args = @('/i', "`"$tmp`"", '/qn', '/norestart')
  $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList $args -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "TightVNC installer failed with exit code $($p.ExitCode)" }
}

function Copy-ToInstallDir([string] $sourceDir, [string] $installDir) {
  if ($DryRun) { Write-Host "DRYRUN: would copy $sourceDir -> $installDir"; return }

  New-Item -ItemType Directory -Force -Path $installDir | Out-Null
  Copy-Item -Path (Join-Path $sourceDir '*') -Destination $installDir -Recurse -Force
}

function Ensure-VenvAndWebsockify([string] $installDir, [string] $pythonExe) {
  if ($null -eq $pythonExe -or -not (Test-Path $pythonExe)) { throw "Python not found: $pythonExe" }
  $venvDir = Join-Path $installDir '.venv'
  $venvPython = Join-Path $venvDir 'Scripts\python.exe'

  if ($DryRun) {
    Write-Host "DRYRUN: would create venv at $venvDir"
    Write-Host "DRYRUN: would install websockify into venv"
    return
  }

  if (-not (Test-Path $venvPython)) {
    & $pythonExe -m venv $venvDir | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "python -m venv failed with exit code $LASTEXITCODE" }
    if (-not (Test-Path $venvPython)) { throw "Venv created but missing: $venvPython" }
  }

  & $venvPython -m pip install --upgrade pip | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "pip upgrade failed with exit code $LASTEXITCODE" }
  & $venvPython -m pip install websockify | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "pip install websockify failed with exit code $LASTEXITCODE" }
}

function Register-AutostartTask([string] $installDir) {
  $taskName = 'noVNC-OneClick'
  $startPs1 = Join-Path $installDir 'start.ps1'
  $powershellExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $taskCmd = "`"$powershellExe`" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$startPs1`""

  if ($DryRun) { Write-Host "DRYRUN: would register scheduled task $taskName"; return }

  $xmlPath = Join-Path $env:TEMP 'noVNC-OneClick.task.xml'
  $escapedStartPs1 = $startPs1.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
  $escapedInstallDir = $installDir.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
  $escapedPowerShell = $powershellExe.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')

  $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Author>noVNC-OneClick</Author>
  </RegistrationInfo>
  <Triggers>
    <BootTrigger>
      <Enabled>true</Enabled>
      <Delay>PT2M</Delay>
    </BootTrigger>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <Delay>PT30S</Delay>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>S-1-5-18</UserId>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <RestartOnFailure>
      <Interval>PT1M</Interval>
      <Count>10</Count>
    </RestartOnFailure>
    <Hidden>true</Hidden>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$escapedPowerShell</Command>
      <Arguments>-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "$escapedStartPs1"</Arguments>
      <WorkingDirectory>$escapedInstallDir</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@

  [System.IO.File]::WriteAllText($xmlPath, $xml, [Text.Encoding]::Unicode)

  try {
    schtasks /Query /TN $taskName 2>$null | Out-Null
  } catch {}
  if ($LASTEXITCODE -eq 0) {
    cmd /c "schtasks /Delete /TN ""$taskName"" /F >nul 2>nul" | Out-Null
  }
  schtasks /Create /TN $taskName /XML $xmlPath /F | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "Register scheduled task failed with exit code $LASTEXITCODE" }

  schtasks /Query /TN $taskName /V /FO LIST | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "Scheduled task exists check failed with exit code $LASTEXITCODE" }

  schtasks /Run /TN $taskName | Out-Host
}

$here = Split-Path -Parent $PSCommandPath
$installDir = Join-Path $env:ProgramData 'noVNC-oneclick'

try {
  $pythonExe = Ensure-Python
  Ensure-TightVnc
  Copy-ToInstallDir $here $installDir
  Ensure-VenvAndWebsockify $installDir $pythonExe
  Register-AutostartTask $installDir

  if ($DryRun) {
    Write-Host 'DRYRUN: done.'
    exit 0
  }

  & (Join-Path $installDir 'start.ps1') | Out-Host
} catch {
  Write-Host 'Deploy failed:'
  Write-Host ($_ | Out-String)
  Write-Host "See log: $logPath"
  exit 1
} finally {
  try { Stop-Transcript | Out-Null } catch {}
  if ($KeepOpen) { Read-Host 'Press Enter to close' | Out-Null }
}
