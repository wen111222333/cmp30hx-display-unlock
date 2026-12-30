<#
.SYNOPSIS
Optional: keep the CMP 30HX at high GPU clocks to stop display flicker when
the GPU switches power states (idle, opening apps).

.DESCRIPTION
A "black for a moment then recover" blink while the desktop is idle or when
apps are opened is usually the display link losing lock for a moment during a
GPU P-state / clock transition (300 MHz idle <-> boost).  Keeping the GPU in
its high-performance state avoids the transition.

This script registers a SYSTEM AtStartup task "CMP30HX-MaxPerf" that runs:
    nvidia-smi -lgc <MinClock>,<MaxClock>          (default 1500,2100)
and applies it immediately.  The NVIDIA Control Panel setting
"Power management mode = Prefer maximum performance" does the same thing.

Trade-off: idle power rises (~26 W -> ~35 W) and the GPU runs warmer; when
running on battery/for power saving use -Disable.

.PARAMETER Disable
Remove the task and release the clock lock (nvidia-smi -rgc).

.PARAMETER MinClock
Minimum graphics clock in MHz (default 1500).

.PARAMETER MaxClock
Maximum graphics clock in MHz (default 2100).
#>
param(
    [switch]$Disable,
    [int]$MinClock = 1500,
    [int]$MaxClock = 2100
)
$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $q = { param($s) '"' + ($s -replace '"', '\"') + '"' }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (& $q $PSCommandPath))
    if ($Disable) { $argList += '-Disable' } else { $argList += @('-MinClock', $MinClock, '-MaxClock', $MaxClock) }
    $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -PassThru -Wait
    exit $p.ExitCode
}

$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
$taskName = 'CMP30HX-MaxPerf'
if (-not (Test-Path -LiteralPath $smi)) { throw "nvidia-smi not found: $smi" }

if ($Disable) {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $smi -rgc | Out-Null
    $ErrorActionPreference = $prev
    Write-Host '[+] CMP30HX-MaxPerf removed; GPU clocks unlocked (nvidia-smi -rgc)'
    exit 0
}

Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
$action = New-ScheduledTaskAction -Execute $smi -Argument "-lgc $MinClock,$MaxClock"
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force `
    -Description 'CMP 30HX: keep GPU clocks high (nvidia-smi -lgc) to avoid display flicker during P-state transitions' | Out-Null
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& $smi -lgc "$MinClock,$MaxClock" 2>&1 | ForEach-Object { Write-Host ("    " + $_) }
$ErrorActionPreference = $prev
Write-Host ("[+] task registered: {0}  (nvidia-smi -lgc {1},{2})" -f $taskName, $MinClock, $MaxClock)
Write-Host '    rollback: powershell -ExecutionPolicy Bypass -File scripts\performance_mode.ps1 -Disable'
