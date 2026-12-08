<#  Show KVMem backend status: port, model, context, VRAM, RAM, uptime. #>
[CmdletBinding()]
param([int]$Port = 0)
$ErrorActionPreference = 'SilentlyContinue'
$Root = Split-Path -Parent $PSScriptRoot
$portFile = Join-Path $Root "logs\kvmem.port"
$pidFile = Join-Path $Root "logs\kvmem.pid"
if (-not $Port -and (Test-Path $portFile)) { $Port = [int](Get-Content -LiteralPath $portFile -Raw).Trim() }
if (-not $Port) { $Port = 18200 }
$up = $false
$info = $null
$hdr = @{}
$keyFile = Join-Path $Root "logs\kvmem.apikey"
if (Test-Path $keyFile) { $hdr["Authorization"] = "Bearer " + (Get-Content -LiteralPath $keyFile -Raw).Trim() }
try {
    $r = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/v1/models" -UseBasicParsing -TimeoutSec 4 -Headers $hdr
    if ($r.StatusCode -eq 200) { $up = $true; $info = $r.Content | ConvertFrom-Json }
} catch { }
if (-not $up) { Write-Host "STATUS  : stopped (nothing listening on port $Port)"; return }
$lp = ""
if (Test-Path $pidFile) { $lp = (Get-Content -LiteralPath $pidFile -Raw).Trim() }
$worker = Get-Process strata-poly -ErrorAction SilentlyContinue | Select-Object -First 1
$upt = "unknown"
if ($worker) { try { $upt = ((Get-Date) - $worker.StartTime).ToString("hh\:mm\:ss") } catch { $upt = "unknown" } }
$vram = "n/a"
$smi = & nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader 2>$null | Select-Object -First 1
if ($smi) { $parts = $smi -split ","; $vram = (($parts[0].Trim() -replace " ?MiB$","") + " / " + ($parts[1].Trim() -replace " ?MiB$","")) + " MiB" }
$freeMB = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1024)
Write-Host "STATUS  : running"
Write-Host "API     : http://127.0.0.1:$Port/v1"
Write-Host "Model   : $($info.data[0].id)"
Write-Host "Context : $($info.data[0].context_length) (nominal)"
Write-Host "Launcher: $lp"
Write-Host "Worker  : $(if ($worker) { $worker.Id } else { "none" })"
Write-Host "Uptime  : $upt"
Write-Host "VRAM    : $vram"
Write-Host "RAM free: $freeMB MB"
$uiPort = 18199
try {
    $ui = Invoke-WebRequest -Uri ("http://127.0.0.1:" + $uiPort + "/monitor/") -UseBasicParsing -TimeoutSec 3 -Headers @{ "Accept-Encoding" = "gzip" }
    if ($ui.StatusCode -eq 200) { Write-Host "Console : http://127.0.0.1:$uiPort/monitor/" }
} catch { Write-Host "Console : stopped (start-kvmem-ui.cmd)" }
