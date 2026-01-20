$ErrorActionPreference = 'Stop'

$ProgressPreference = 'SilentlyContinue'

$logPath = Join-Path $env:TEMP 'noVNC-oneclick-start.log'
try { Stop-Transcript | Out-Null } catch {}
try { Start-Transcript -Path $logPath -Append | Out-Null } catch {}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isSystem = ($identity.Name -eq 'NT AUTHORITY\SYSTEM')
$isAdmin = $isSystem -or ([Security.Principal.WindowsPrincipal] $identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

function Get-PrimaryIPv4 {
  $defaultRoute = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
    Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' } |
    Sort-Object RouteMetric, ifMetric |
    Select-Object -First 1

  if ($null -ne $defaultRoute) {
    $candidate = Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $defaultRoute.IfIndex -ErrorAction SilentlyContinue |
      Where-Object { $_.IPAddress -and $_.IPAddress -ne '127.0.0.1' -and $_.IPAddress -notlike '169.254*' } |
      Select-Object -First 1
    if ($null -ne $candidate) {
      return $candidate.IPAddress
    }
  }

  $fallback = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -and $_.IPAddress -ne '127.0.0.1' -and $_.IPAddress -notlike '169.254*' -and $_.PrefixLength -lt 32 } |
    Select-Object -First 1
  if ($null -ne $fallback) {
    return $fallback.IPAddress
  }

  return '127.0.0.1'
}

function Reverse-BitsInByte([byte] $b) {
  $r = 0
  for ($i = 0; $i -lt 8; $i++) {
    $r = ($r -shl 1) -bor (($b -shr $i) -band 1)
  }
  return [byte] $r
}

function Get-TightVncEncryptedPasswordBytes([string] $plainPassword) {
  $fixedKey = [byte[]] (0x17, 0x52, 0x6b, 0x06, 0x23, 0x4e, 0x58, 0x07)
  $key = [byte[]] ($fixedKey | ForEach-Object { Reverse-BitsInByte $_ })

  $pwBytes = [Text.Encoding]::ASCII.GetBytes($plainPassword)
  if ($pwBytes.Length -gt 8) { $pwBytes = $pwBytes[0..7] }
  if ($pwBytes.Length -lt 8) {
    $padded = New-Object byte[] 8
    [Array]::Copy($pwBytes, $padded, $pwBytes.Length)
    $pwBytes = $padded
  }

  $des = [System.Security.Cryptography.DES]::Create()
  $des.Mode = [System.Security.Cryptography.CipherMode]::ECB
  $des.Padding = [System.Security.Cryptography.PaddingMode]::None
  $des.Key = $key
  $des.IV = (New-Object byte[] 8)

  $encryptor = $des.CreateEncryptor()
  return $encryptor.TransformFinalBlock($pwBytes, 0, $pwBytes.Length)
}

function Ensure-Websockify {
  $here = Split-Path -Parent $PSCommandPath
  $venvPython = Join-Path $here '.venv\Scripts\python.exe'

  if (Test-Path $venvPython) {
    return $venvPython
  }

  $python = Get-Command python -ErrorAction SilentlyContinue
  if ($null -eq $python) { throw 'Python not found.' }
  return $python.Source

  $ok = $false
  try {
    python -c "import websockify" | Out-Null
    $ok = $true
  } catch {
    $ok = $false
  }

  if (-not $ok) {
    python -m pip install --user websockify | Out-Host
  }
}

function Ensure-FirewallRule([int] $port) {
  $ruleName = "noVNC (TCP $port)"
  $existing = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
  if ($null -eq $existing) {
    New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Action Allow -Protocol TCP -LocalPort $port -Profile Any | Out-Null
  }
}

function Ensure-TightVncPassword([string] $password) {
  $svc = Get-Service -Name tvnserver -ErrorAction SilentlyContinue
  if ($null -eq $svc) {
    throw 'TightVNC Server service (tvnserver) not found. Please install TightVNC Server first.'
  }

  $encBytes = Get-TightVncEncryptedPasswordBytes $password

  Stop-Service -Name tvnserver -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 800

  $regPath = 'HKLM:\SOFTWARE\TightVNC\Server'
  New-Item -Path $regPath -Force | Out-Null
  New-ItemProperty -Path $regPath -Name 'UseVncAuthentication' -PropertyType DWord -Value 1 -Force | Out-Null
  New-ItemProperty -Path $regPath -Name 'Password' -PropertyType Binary -Value $encBytes -Force | Out-Null
  New-ItemProperty -Path $regPath -Name 'ControlPassword' -PropertyType Binary -Value $encBytes -Force | Out-Null

  Start-Service -Name tvnserver
}

function Stop-WebsockifyOnPort([int] $port) {
  $conns = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
  foreach ($c in $conns) {
    try { Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue } catch {}
  }
}

$listenPort = 6080
$vncPort = 5900
$password = 'zhicheng'

$here = Split-Path -Parent $PSCommandPath
$novncRoot = Join-Path $here 'novnc'
if (-not (Test-Path (Join-Path $novncRoot 'vnc.html'))) {
  throw "noVNC entry not found: $novncRoot\\vnc.html"
}

$localIp = '127.0.0.1'
$deadline = (Get-Date).AddSeconds(120)
do {
  $candidate = Get-PrimaryIPv4
  if ($candidate -and $candidate -ne '127.0.0.1') {
    $localIp = $candidate
    break
  }
  Start-Sleep -Seconds 2
} while ((Get-Date) -lt $deadline)

$pythonExe = Ensure-Websockify
if ($isAdmin) {
  Ensure-TightVncPassword $password
  Ensure-FirewallRule $listenPort
  Stop-WebsockifyOnPort $listenPort
} else {
  Write-Host "Not elevated. Log: $logPath"
}

$args = @('-m', 'websockify', '--web', $novncRoot, "$listenPort", "$localIp`:$vncPort")
$proc = Start-Process -FilePath $pythonExe -ArgumentList $args -WorkingDirectory $here -PassThru

$pidFile = Join-Path $here 'websockify.pid'
Set-Content -Path $pidFile -Value $proc.Id -Encoding ASCII

Write-Host "Started noVNC:"
Write-Host ('  http://{0}:{1}/vnc.html?host={0}&port={1}&path=websockify' -f $localIp, $listenPort)

try { Stop-Transcript | Out-Null } catch {}

