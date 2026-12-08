<#  Start the KVMem monitor console (web UI) on port 18199. #>
[CmdletBinding()]
param(
    [ValidateSet('local','lan')][string]$Bind = 'local',
    [int]$Port = 18199,
    [switch]$NoBrowser,
    [switch]$Status,
    [switch]$Stop
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$kv = Join-Path $Root 'kvmem'
$startUi = Join-Path $kv 'scripts\windows\start-ui.ps1'
$portFile = Join-Path $Root 'logs\kvmem-ui.port'
$errLog = Join-Path $Root 'logs\kvmem-ui.err.log'
$outLog = Join-Path $Root 'logs\kvmem-ui.out.log'

function Test-Ui([string]$hostIp, [int]$p) {
    $u = 'http://' + $hostIp + ':' + $p + '/monitor/'
    try {
        $r = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 3 -Headers @{ 'Accept-Encoding' = 'gzip' }
        return ($r.StatusCode -eq 200)
    } catch { return $false }
}

$listen = if ($Bind -eq 'lan') { '0.0.0.0' } else { '127.0.0.1' }
$lanIps = @()
foreach ($c in @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
    if ($c.IPAddress -notlike '127.*' -and $c.AddressState -eq 'Preferred') { $lanIps += $c.IPAddress }
}

if ($Stop) {
    $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $conn) { Write-Host "Console : not running (port $Port)"; return }
    $procId = $conn.OwningProcess
    Start-Process -FilePath 'taskkill.exe' -ArgumentList '/F', '/PID', "$procId" -Wait -WindowStyle Hidden | Out-Null
    Start-Sleep -Seconds 2
    if (Test-Ui '127.0.0.1' $Port) { Write-Host "Console : still listening on port $Port (pid $procId)" }
    else { Write-Host "Console : stopped (pid $procId)" }
    return
}

if ($Status) {
    if (Test-Ui '127.0.0.1' $Port) {
        Write-Host "Console : running on port $Port"
        Write-Host "Local   : http://127.0.0.1:$Port/monitor/"
        foreach ($ip in $lanIps) { Write-Host "LAN     : http://${ip}:$Port/monitor/" }
    } else { Write-Host "Console : stopped (port $Port)" }
    return
}

if (Test-Ui '127.0.0.1' $Port) {
    Write-Host "Already running: http://127.0.0.1:$Port/monitor/"
    if (-not $NoBrowser) { Start-Process ('http://127.0.0.1:' + $Port + '/monitor/#config') }
    return
}

$keyFile = Join-Path $Root 'logs\kvmem.apikey'
if ((Test-Path $keyFile) -and -not $env:STRATA_API_KEY) { $env:STRATA_API_KEY = (Get-Content -LiteralPath $keyFile -Raw).Trim() }
$psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $startUi, '-ListenHost', $listen, '-Port', "$Port")
if ($NoBrowser) { $psArgs += '-NoBrowser' }
$sp = @{ FilePath = 'powershell.exe'; ArgumentList = $psArgs; WindowStyle = 'Hidden'; PassThru = $true; RedirectStandardOutput = $outLog; RedirectStandardError = $errLog }
$p = Start-Process @sp
Set-Content -LiteralPath $portFile -Value $Port -Encoding ASCII

$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 800
    if (Test-Ui '127.0.0.1' $Port) { break }
}
if (-not (Test-Ui '127.0.0.1' $Port)) {
    Write-Host 'Console did not come up within 60 s. Errors:'
    Get-Content -LiteralPath $errLog -Tail 10 -ErrorAction SilentlyContinue
    return
}
Write-Host "Console : http://127.0.0.1:$Port/monitor/   (pid $($p.Id))"
if ($listen -eq '0.0.0.0') {
    foreach ($ip in $lanIps) { Write-Host "LAN     : http://${ip}:$Port/monitor/" }
}
$apiUp = $false
try { $h = Invoke-WebRequest -Uri 'http://127.0.0.1:18200/health' -UseBasicParsing -TimeoutSec 3; $apiUp = ($h.StatusCode -eq 200) } catch { $apiUp = $false }
if ($apiUp) {
    Write-Host "Model   : running on http://127.0.0.1:18200/v1"
} else {
    Write-Host "Model   : not running - click Start on the config page, or run start-kvmem.cmd"
}
if (-not $NoBrowser) { Start-Process ('http://127.0.0.1:' + $Port + '/monitor/#config') }
