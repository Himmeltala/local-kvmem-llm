<#  Start the KVMem (PolyStrata) backend with the Qwen4-35B-A3B model.
    Defaults: 64K budget, q8_0 KV, 6 GB host tier, port 18200. #>
[CmdletBinding()]
param(
    [int]$Port = 18200,
    [ValidateSet('local','lan')][string]$Bind = 'local',
    [int]$Budget = 98304,
    [int]$Reserve = 8192,
    [int]$Context = 262144,
    [int]$HostMiB = 6144,
    [ValidateSet('f16','q8_0','int8','int8k','fp8')][string]$KvType = 'q8_0',
    [int]$MaxTokens = 1024,
    [int]$Sessions = 1,
    [ValidateSet('none','minimal','low','medium','high','xhigh','max')][string]$Effort = 'medium',
    [string]$Model = '',
    [string]$ApiKey = '',
    [switch]$Vision,
    [string]$Mmproj = '',
    [ValidateSet('cpu','gpu')][string]$VisionDevice = 'cpu',
    [switch]$VisionElastic,
    [switch]$Foreground
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$kv = Join-Path $Root 'kvmem'
$py = Join-Path $kv ("runtime" + [IO.Path]::DirectorySeparatorChar + "python" + [IO.Path]::DirectorySeparatorChar + "python.exe")
$detachPy = Join-Path $PSScriptRoot 'detach.py'
$logDir = Join-Path $Root 'logs'
$log = Join-Path $logDir 'kvmem-server.log'
$pidFile = Join-Path $logDir 'kvmem.pid'
$portFile = Join-Path $logDir 'kvmem.port'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
if (-not (Test-Path $py)) { throw "Missing KVMem python: $py" }
if (-not $Model) {
    $dir = Join-Path $Root 'models'
    $dir = Join-Path $dir "Qwen4-35B-A3B"
    $cand = @(Get-ChildItem -LiteralPath $dir -Filter '*-00001-of-00002.gguf' -File -ErrorAction SilentlyContinue | Sort-Object Length)
    if ($cand.Count -eq 0) { throw "No model found under $dir (expected *-00001-of-00002.gguf)" }
    $Model = $cand[0].FullName
}
if (-not (Test-Path $Model)) { throw "Missing model: $Model" }
$modelDir = Split-Path -Parent $Model
$part2 = @(Get-ChildItem -LiteralPath $modelDir -Filter '*-00002-of-00002.gguf' -File -ErrorAction SilentlyContinue)
if ($part2.Count -eq 0) { Write-Warning "No *-00002-of-00002.gguf next to the model; long-context tiering may be degraded" }
$listen = if ($Bind -eq 'lan') { '0.0.0.0' } else { '127.0.0.1' }
if ($Bind -eq 'lan' -and -not $ApiKey) {
    $keyFile = Join-Path $logDir 'kvmem.apikey'
    if (Test-Path $keyFile) { $ApiKey = (Get-Content -LiteralPath $keyFile -Raw).Trim() }
    if (-not $ApiKey -or $ApiKey.Length -lt 8) {
        $chars = 'abcdefghijkmnpqrstuvwxyz23456789'.ToCharArray()
        $ApiKey = -join (1..24 | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] })
        Set-Content -LiteralPath $keyFile -Value $ApiKey -Encoding ASCII
        Write-Host "API key : generated once (saved to logs\kvmem.apikey)"
    } else {
        Write-Host "API key : reusing logs\kvmem.apikey (fixed until you change it)"
    }
}
if ($ApiKey) { $env:STRATA_API_KEY = $ApiKey }
$healthUrl = "http://127.0.0.1:$Port/v1/models"
$hdr = @{}
if ($ApiKey) { $hdr["Authorization"] = "Bearer " + $ApiKey }
try {
    $probe = Invoke-WebRequest -Uri $healthUrl -UseBasicParsing -TimeoutSec 3 -Headers $hdr
    if ($probe.StatusCode -eq 200) {
        Write-Host "Already running on port $Port  ->  http://127.0.0.1:$Port/v1"
        return
    }
} catch {
    $resp = $_.Exception.Response
    if ($resp -and [int]$resp.StatusCode -eq 401) {
        Write-Warning "Port $Port is already in use by a KVMem instance using a DIFFERENT API key."
        Write-Warning "Stop it first (stop-kvmem.cmd or the console page), or pass the matching key via -ApiKey."
        return
    }
}
$gpu = (& nvidia-smi --query-gpu=uuid --format=csv,noheader 2>$null | Select-Object -First 1)
if (-not $gpu) { throw "nvidia-smi not found; this KVMem package is the NVIDIA build" }
$gpu = $gpu.Trim()
if ($Vision) {
    if (-not $Mmproj) {
        $cand = @()
        foreach ($d in @($modelDir, (Join-Path $Root 'downloads'))) {
            if (Test-Path $d) { $cand += @(Get-ChildItem -LiteralPath $d -Filter 'mmproj*.gguf' -File -ErrorAction SilentlyContinue) }
        }
        if ($cand.Count -eq 0) { throw "Vision requested but no mmproj*.gguf found (pass -Mmproj <path>)" }
        $Mmproj = $cand[0].FullName
    }
    if (-not (Test-Path $Mmproj)) { throw "Missing mmproj: $Mmproj" }
    $visionWorker = Join-Path $kv "workers\polystrata\strata-vision.exe"
    if (-not (Test-Path $visionWorker)) { throw "Missing vision worker: $visionWorker" }
    Write-Host "Vision  : $Mmproj  device=$VisionDevice"
}
$pyArgs = @(
    (Join-Path $kv "tools\polystrata\server.py"),
    "--source", (Join-Path $kv "backends\polystrata"),
    "--worker", (Join-Path $kv "workers\polystrata\strata-poly.exe"),
    "--model", $Model,
    "--gpu", $gpu,
    "--host", $listen,
    "--port", "$Port",
    "--context", "$Context",
    "--budget", "$Budget",
    "--reserve", "$Reserve",
    "--host-mib", "$HostMiB",
    "--prefill", "512",
    "--max-tokens", "$MaxTokens",
    "--kv-type", $KvType,
    "--vram-reserve-mib", "256",
    "--retained-sessions", "$Sessions",
    "--thinking-mode", "on",
    "--reasoning-effort", $Effort
)
if ($Vision) {
    $pyArgs += @('--vision-worker', $visionWorker, '--mmproj', $Mmproj, '--vision-device', $VisionDevice, '--vision-tokens', '1024')
    if ($VisionElastic) { $pyArgs += '--vision-elastic' }
}
Write-Host "Model   : $Model"
Write-Host "Bind    : $listen : $Port   (API http://127.0.0.1:$Port/v1)"
Write-Host ("Context : {0} nominal, budget {1}, reserve {2}, KV {3}, host {4} MiB, sessions {5}" -f $Context, $Budget, $Reserve, $KvType, $HostMiB, $Sessions)
if ($Foreground) {
    Push-Location $kv
    try { & $py @pyArgs } finally { Pop-Location }
    return
}
if (Test-Path $pidFile) { Remove-Item $pidFile -Force -ErrorAction SilentlyContinue }
Push-Location $kv
try { $lp = & $py $detachPy $log $pidFile $py @pyArgs } finally { Pop-Location }
$lp = "$lp".Trim()
Set-Content -LiteralPath $portFile -Value $Port -Encoding ASCII
Write-Host "Launcher PID: $lp  (log: $log)"
$deadline = (Get-Date).AddSeconds(300)
$ready = $false
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 1500
    try {
        $r = Invoke-WebRequest -Uri $healthUrl -UseBasicParsing -TimeoutSec 3 -Headers $hdr
        if ($r.StatusCode -eq 200) { $ready = $true; break }
    } catch { }
}
if (-not $ready) {
    Write-Host "Model did not become ready within 300 s. Last log lines:"
    Get-Content -LiteralPath $log -Tail 20 -ErrorAction SilentlyContinue
    exit 1
}
$info = (Invoke-WebRequest -Uri $healthUrl -UseBasicParsing -TimeoutSec 5 -Headers $hdr).Content | ConvertFrom-Json
$mid = $info.data[0].id
$nctx = $info.data[0].context_length
Write-Host "Ready: $healthUrl  model=$mid  n_ctx=$nctx"
if ($Bind -eq 'lan') {
    Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
        ForEach-Object { Write-Host ("LAN: http://{0}:{1}/v1" -f $_.IPAddress, $Port) }
    Write-Host "Firewall: add an inbound rule for TCP $Port (see README)."
}
