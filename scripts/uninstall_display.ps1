<#
.SYNOPSIS
Rollback the CMP 30HX NOFLR display unlock installation.
Run from an elevated PowerShell, then reboot.
#>
param(
    [string]$EspDrive = 'Q:',
    [string]$InstallDir = 'C:\ProgramData\cmp-display'
)
$ErrorActionPreference = 'Continue'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script from an elevated (Administrator) PowerShell.'
}

function Find-Python {
    $cands = @(Get-ChildItem 'C:\Users\*\AppData\Local\Python\pythoncore-*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Program Files\Python*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

# 1. Remove the startup tasks.
Unregister-ScheduledTask -TaskName 'CMP30HX-DisplayBootNext' -Confirm:$false -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -Confirm:$false -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $InstallDir 'CMP30HX-Gen3Set.exe') -Force -ErrorAction SilentlyContinue
Write-Host '[+] tasks removed (if present)'

# 2. Clear BootNext and drop our one-shot slots from BootOrder.
$py = Find-Python
if ($py -and (Test-Path -LiteralPath (Join-Path $InstallDir 'display_bootnext_arm.py'))) {
    & $py (Join-Path $InstallDir 'display_bootnext_arm.py') --uninstall
}

# 3. Remove the registry values we install, then restore the pre-install backup if present.
$classRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
$names = 'vbios', 'AdapterType', 'EnableMsHybrid', 'EnableGpuFirmware', 'RmDisableGspLoad',
         'RmDpuHdcpOffload', 'RmDisableHdcp22', 'RMHdcpOffload', 'RMDisableDispNotifyCfgCmd',
         'RMEnableIMP', 'RmDisableDisplayMux', 'RMDisableOptimalPowerForPadlinkPll',
         'RMDisableDispClkDisablement', 'RmDispLowPowerFeatures', 'RmDispInitLatencyDispclkOptimization',
         'RMI2cValidatedPortMask', 'RMI2cRevalidateDdcPortWAR', 'RMPcieLinkSpeed'
$classKey = $null
Get-ChildItem $classRoot -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.PSChildName -match '^\d{4}$') {
        $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
        if ($p.MatchingDeviceId -and ($p.MatchingDeviceId -match '(?i)VEN_10DE&DEV_2189')) { $classKey = $_.PSPath }
    }
}
if ($classKey) {
    foreach ($n in $names) { Remove-ItemProperty -Path $classKey -Name $n -ErrorAction SilentlyContinue }
}
$backupReg = Join-Path $InstallDir 'backup\reg-before-display.reg'
if (Test-Path -LiteralPath $backupReg) {
    & reg.exe import $backupReg | Out-Null
    Write-Host "[+] registry backup restored: $backupReg"
} else {
    Write-Host '[!] no registry backup found; values removed only'
}

# 4. Remove the installed EFI from the ESP (only our file/folder).
if (Test-Path "$EspDrive\EFI\30HX\BOOTX64.EFI") {
    $sha = (Get-FileHash "$EspDrive\EFI\30HX\BOOTX64.EFI" -Algorithm SHA256).Hash
    Remove-Item -LiteralPath "$EspDrive\EFI\30HX\BOOTX64.EFI" -Force
    Write-Host "[+] removed $EspDrive\EFI\30HX\BOOTX64.EFI (sha256=$sha)"
    if (-not (Get-ChildItem "$EspDrive\EFI\30HX" -ErrorAction SilentlyContinue)) {
        Remove-Item -LiteralPath "$EspDrive\EFI\30HX" -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host 'Uninstall complete. Reboot to return to the previous GPU state.'
