<#  Stop the KVMem backend started by kvmem-start.ps1. #>
[CmdletBinding()]
param([int]$Port = 0)
$ErrorActionPreference = 'SilentlyContinue'
$Root = Split-Path -Parent $PSScriptRoot
$pidFile = Join-Path $Root "logs\kvmem.pid"
$portFile = Join-Path $Root "logs\kvmem.port"
if (-not $Port -and (Test-Path $portFile)) { $Port = [int](Get-Content -LiteralPath $portFile -Raw).Trim() }
$killed = @()
if (Test-Path $pidFile) {
    $lp = (Get-Content -LiteralPath $pidFile -Raw).Trim()
    if ($lp) {
        $p = Get-Process -Id ([int]$lp) -ErrorAction SilentlyContinue
        if ($p) { & taskkill.exe /PID $lp /T /F | Out-Null; $killed += "launcher $lp" }
    }
    Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
}
if ($Port) {
    $conns = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
    foreach ($c in $conns) {
        $proc = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
        if ($proc) { & taskkill.exe /PID $c.OwningProcess /T /F | Out-Null; $killed += ("{0} ({1})" -f $proc.ProcessName, $c.OwningProcess) }
    }
}
Get-Process strata-poly -ErrorAction SilentlyContinue | ForEach-Object {
    & taskkill.exe /PID $_.Id /T /F | Out-Null
    $killed += "strata-poly $($_.Id)"
}
if ($killed.Count -eq 0) { Write-Host "Nothing to stop (no KVMem process found)." }
else { Write-Host ("Stopped: " + ($killed -join ", ")) }
