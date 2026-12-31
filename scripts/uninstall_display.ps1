<#
.SYNOPSIS
Rollback the CMP 30HX NOFLR display unlock installation.
Run from an elevated PowerShell (or click "恢复原状（卸载）" in CMP30HX-Setup.exe,
or run CMP30HX-Setup.exe --uninstall), then reboot.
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
    $auto = @((Join-Path $InstallDir 'python\python.exe'))
    $pf = Join-Path $InstallDir 'python-path.txt'
    if (Test-Path -LiteralPath $pf) { $auto += ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim() }
    foreach ($c in $auto) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cands = @(Get-ChildItem 'C:\Users\*\AppData\Local\Python\pythoncore-*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Program Files\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName })
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

# 1. Remove the startup tasks (and any leftover one-shot capture resume task).
Unregister-ScheduledTask -TaskName 'CMP30HX-DisplayBootNext' -Confirm:$false -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -Confirm:$false -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'CMP30HX-DumpResume' -Confirm:$false -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'CMP30HX-MaxPerf' -Confirm:$false -ErrorAction SilentlyContinue
# release the optional nvidia-smi clock lock if the performance-mode task was used
$prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& "$env:SystemRoot\System32\nvidia-smi.exe" -rgc *> $null
$ErrorActionPreference = $prevEap
foreach ($f in 'performance_mode.ps1', 'collect_report.ps1', 'check_and_fix.ps1') { Remove-Item -LiteralPath (Join-Path $InstallDir $f) -Force -ErrorAction SilentlyContinue }
Remove-Item -LiteralPath (Join-Path $InstallDir 'CMP30HX-Gen3Set.exe') -Force -ErrorAction SilentlyContinue
# The temporary VBIOS capture driver service is deleted by VbiosGrab itself; clean up if a run was interrupted.
foreach ($svc in 'Cmp30hxVbiosGrab') {
    & sc.exe stop $svc *> $null
    & sc.exe delete $svc *> $null
}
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
# Belt & braces: even if the backup was taken while an older profile was
# present, make sure our display-profile values are gone after the restore.
if ($classKey) {
    foreach ($n in $names) { Remove-ItemProperty -Path $classKey -Name $n -ErrorAction SilentlyContinue }
    $still = @($names | Where-Object { (Get-ItemProperty -Path $classKey -Name $_ -ErrorAction SilentlyContinue) -ne $null })
    if ($still.Count -eq 0) { Write-Host '[+] display profile values removed' }
    else { Write-Host ('[!] still present: ' + ($still -join ', ')) }
}

# 4. Remove our files from the ESP (unlock EFI + the VBIOS dumper fallback files).
#    If this script mounts the ESP to a drive letter, release that letter again
#    at the end (finally block) so Explorer does not keep showing it.
$espAdded = $false
if (-not (Test-Path "$EspDrive\")) {
    $esp = Get-Partition | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' } | Select-Object -First 1
    if ($esp) {
        $esp | Add-PartitionAccessPath -AccessPath "$EspDrive\" -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 500
        if (Test-Path "$EspDrive\") { $espAdded = $true }
    }
}
try {
$espDir = "$EspDrive\EFI\30HX"
if (Test-Path $espDir) {
    foreach ($f in 'BOOTX64.EFI', 'VBIOSDUMP.EFI', 'VBIOSDUMP.TXT', 'VBIOS_RAW.ROM') {
        $p = Join-Path $espDir $f
        if (Test-Path -LiteralPath $p) {
            if ($f -eq 'BOOTX64.EFI') {
                $sha = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
                Remove-Item -LiteralPath $p -Force
                Write-Host "[+] removed $p (sha256=$sha)"
            } else {
                Remove-Item -LiteralPath $p -Force
                Write-Host "[+] removed $p"
            }
        }
    }
    if (-not (Get-ChildItem $espDir -ErrorAction SilentlyContinue)) {
        Remove-Item $espDir -Force -ErrorAction SilentlyContinue
    }
}

# 5. Remove the TPC/SM unlock policy file (default = unlock when absent).
$tpcCfg = "$EspDrive\EFI\40HX\TPC.CFG"
if (Test-Path -LiteralPath $tpcCfg) {
    Remove-Item -LiteralPath $tpcCfg -Force
    Write-Host "[+] removed $tpcCfg"
}

Write-Host ''
Write-Host 'Uninstall complete. Reboot to return to the previous GPU state.'
Write-Host 'Kept: C:\ProgramData\cmp-display\vbios.rom (your stock VBIOS backup) and tool/build caches,'
Write-Host 'so CMP30HX-Setup.exe can reinstall later without a VBIOS file or a capture.'
} finally {
    if ($espAdded) {
        try {
            $p = Get-Partition -DriveLetter ($EspDrive.TrimEnd(':', '\')) -ErrorAction SilentlyContinue
            if ($p) { Remove-PartitionAccessPath -InputObject $p -AccessPath "$EspDrive\" -ErrorAction SilentlyContinue }
        } catch { }
        Write-Host "[+] ESP drive letter $EspDrive released"
    }
}
