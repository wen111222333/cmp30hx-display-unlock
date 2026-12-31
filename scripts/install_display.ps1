<#
.SYNOPSIS
Install the CMP 30HX (TU116) NOFLR display unlock on Windows.

.DESCRIPTION
Run from an elevated PowerShell. Steps:
  1. Copy the built EFI (cmp40-unlock-full.efi) to <ESP>\EFI\30HX\BOOTX64.EFI.
  2. Build the patched software VBIOS override from your own stock 30HX VBIOS
     dump (or its 327,168-byte Option ROM copy) and verify its SHA-256.
     Nothing is written to SPI flash.
  3. Apply the GPU registry profile (software `vbios` override + display/RM keys).
  4. Install helper scripts to C:\ProgramData\cmp-display and register the
     SYSTEM AtStartup task "CMP30HX-DisplayBootNext" which re-arms a one-shot
     BootNext for the next boot (the MSI H81M-E33 firmware rewrites BootOrder).
  5. Arm BootNext for the next boot.

.NOTES
Never flashes SPI, never programs fuses. Never sets RmDisableSec2/RMDisableAcr/
RmAllowPrivSecDisabled/RmDisableFsp/RmDisableGsp (high-risk keys).
Uninstall with uninstall_display.ps1.
#>
param(
    [Parameter(Mandatory = $true)][string]$EfiPath,
    [Parameter(Mandatory = $true)][string]$StockVbios,
    [string]$EspDrive = 'Q:',
    [string]$InstallDir = 'C:\ProgramData\cmp-display',
    [switch]$SkipVerify,
    [switch]$TpcUnlock,
    [switch]$NoTpcUnlock
)
$ErrorActionPreference = 'Stop'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script from an elevated (Administrator) PowerShell.'
}

$here = $PSScriptRoot
$repoRoot = Split-Path -Parent $here
$EfiSha = 'F3132B44F8EB1B9431870FCFE8F8E04CDDE00BF53CCF3F1F91F5C76E775925D3'
$VbiosSha = '8E958D2811F50475CD7367AE88BFBB011ADEE645E18ECB42E442A58F49BE27EE'

function Find-Python {
    $auto = @((Join-Path $InstallDir 'python\python.exe'))
    $pf = Join-Path $InstallDir 'python-path.txt'
    if (Test-Path -LiteralPath $pf) { $auto += ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim() }
    foreach ($c in $auto) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cands = @(Get-ChildItem 'C:\Users\*\AppData\Local\Python\pythoncore-*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Program Files\Python*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

$py = Find-Python
if (-not $py) { throw 'python.exe not found' }
# Remember the Python path for the SYSTEM startup task (display_bootnext_arm.py)
try { Set-Content -LiteralPath (Join-Path $InstallDir 'python-path.txt') -Value $py -Encoding ASCII } catch { }

if (-not (Test-Path -LiteralPath $EfiPath)) { throw "EFI not found: $EfiPath" }
if (-not (Test-Path -LiteralPath $StockVbios)) { throw "stock VBIOS not found: $StockVbios" }

New-Item -ItemType Directory -Force -Path $InstallDir, (Join-Path $InstallDir 'backup') | Out-Null

# 1. Mount ESP if needed and copy the EFI.  The drive letter is released in the
#    finally block below when this script added it, so Explorer does not keep
#    showing the EFI System Partition as Q: (or block other tools from mounting it).
$espAdded = $false
if (-not (Test-Path "$EspDrive\")) {
    $esp = Get-Partition | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' } | Select-Object -First 1
    if (-not $esp) { throw 'EFI System Partition not found' }
    $esp | Add-PartitionAccessPath -AccessPath "$EspDrive\" -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    if (Test-Path "$EspDrive\") { $espAdded = $true }
}
if (-not (Test-Path "$EspDrive\")) { throw "ESP drive $EspDrive not accessible" }
try {
New-Item -ItemType Directory -Force -Path "$EspDrive\EFI\30HX" | Out-Null
Copy-Item -LiteralPath $EfiPath -Destination "$EspDrive\EFI\30HX\BOOTX64.EFI" -Force
$gotEfi = (Get-FileHash "$EspDrive\EFI\30HX\BOOTX64.EFI" -Algorithm SHA256).Hash
Write-Host ("[+] EFI  -> {0}\EFI\30HX\BOOTX64.EFI  len={1} sha256={2}" -f $EspDrive, (Get-Item "$EspDrive\EFI\30HX\BOOTX64.EFI").Length, $gotEfi)
if ($gotEfi -ne $EfiSha) {
    Write-Warning "EFI SHA-256 differs from the tested build ($EfiSha); continuing with your local build."
}

# 1b. TPC/SM core-unlock option (开核): EFI policy file \EFI\40HX\TPC.CFG.
#     "=1" unlocks non-defective TPCs (24 SM on this card), "=0" keeps the stock
#     fuse configuration (no TPC disable bits cleared).
#     Default (no switch) = OFF (stock 22 SM).  -TpcUnlock opts in; -NoTpcUnlock
#     is still accepted for compatibility and wins if both are given.
$policyDir = "$EspDrive\EFI\40HX"
New-Item -ItemType Directory -Force -Path $policyDir | Out-Null
$tpcCfg = Join-Path $policyDir 'TPC.CFG'
if ($TpcUnlock -and -not $NoTpcUnlock) {
    [IO.File]::WriteAllText($tpcCfg, "CMP30HX_TPC_UNLOCK_V1=1`n", [Text.Encoding]::ASCII)
    Write-Host '[+] TPC/SM core unlock (开核): ON   (EFI\40HX\TPC.CFG=1, opted in)'
} else {
    [IO.File]::WriteAllText($tpcCfg, "CMP30HX_TPC_UNLOCK_V1=0`n", [Text.Encoding]::ASCII)
    Write-Host '[+] TPC/SM core unlock (开核): OFF  (EFI\40HX\TPC.CFG=0, default stock 22 SM)'
}

# 2. Build the software VBIOS override.
$romOut = Join-Path $InstallDir '30hx-display-override-final.rom'
& $py (Join-Path $repoRoot 'vbios\build_30hx_display_vbios.py') $StockVbios -o $romOut
if ($LASTEXITCODE -ne 0) { throw 'VBIOS override build failed' }
$gotRom = (Get-FileHash -LiteralPath $romOut -Algorithm SHA256).Hash
if ((Get-Item -LiteralPath $romOut).Length -ne 327168) { throw "built VBIOS override has unexpected size $((Get-Item -LiteralPath $romOut).Length)" }
if ($gotRom -eq $VbiosSha) {
    Write-Host "[+] vbios override built: $romOut sha256=$gotRom (tested 90.16.58.00.21 override)"
} else {
    Write-Host "[+] vbios override built (adapted to this card's VBIOS): $romOut sha256=$gotRom"
}

# 3. Locate the GPU class key (PCI 10de:2189) and apply registry profile.
$classRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
$classKey = $null
Get-ChildItem $classRoot -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.PSChildName -match '^\d{4}$') {
        $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
        if ($p.MatchingDeviceId -and ($p.MatchingDeviceId -match '(?i)VEN_10DE&DEV_2189')) { $classKey = $_.PSPath }
    }
}
if (-not $classKey) { throw 'NVIDIA CMP 30HX (10de:2189) display class key not found' }
$short = $classKey -replace '^Microsoft\.PowerShell\.Core\\Registry::', ''
$backupReg = Join-Path $InstallDir 'backup\reg-before-display.reg'
if (-not (Test-Path -LiteralPath $backupReg)) {
    # Keep the FIRST (pre-unlock, clean) backup across re-installs so uninstall
    # always has a clean state to restore.
    & reg.exe export $short $backupReg /y | Out-Null
    Write-Host "[+] registry backup: $backupReg"
} else {
    Write-Host "[+] registry backup already exists (pre-unlock state kept): $backupReg"
}

Set-ItemProperty -Path $classKey -Name 'vbios' -Value ([IO.File]::ReadAllBytes($romOut)) -Type Binary
$dwords = @{
    AdapterType = 1; EnableMsHybrid = 0; EnableGpuFirmware = 0; RmDisableGspLoad = 1
    RmDpuHdcpOffload = 0; RmDisableHdcp22 = 1; RMHdcpOffload = 0; RMDisableDispNotifyCfgCmd = 1
    RMEnableIMP = 0; RmDisableDisplayMux = 17; RMDisableOptimalPowerForPadlinkPll = 1
    RMDisableDispClkDisablement = 1; RmDispLowPowerFeatures = 0
    RmDispInitLatencyDispclkOptimization = 0; RMI2cValidatedPortMask = 0x3ff
    RMI2cRevalidateDdcPortWAR = 1; RMPcieLinkSpeed = 5
}
foreach ($kv in $dwords.GetEnumerator()) {
    Set-ItemProperty -Path $classKey -Name $kv.Key -Value ([int]$kv.Value) -Type DWord
}
foreach ($n in 'DevicesConnected', 'RmDisableGsp', 'RmDisableDisplay', 'EdidLock') {
    Remove-ItemProperty -Path $classKey -Name $n -ErrorAction SilentlyContinue
}
Write-Host "[+] registry profile applied under $short"

# 4. Install helper scripts and the SYSTEM startup task.
foreach ($f in 'display_autostart.ps1', 'display_bootnext_arm.py', 'uefi_boot_helper.py', 'verify_display.ps1', 'pcie_bw_test.py', 'performance_mode.ps1', 'collect_report.ps1', 'check_and_fix.ps1') {
    Copy-Item -LiteralPath (Join-Path $here $f) -Destination (Join-Path $InstallDir $f) -Force
}
$taskName = 'CMP30HX-DisplayBootNext'
Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f (Join-Path $InstallDir 'display_autostart.ps1'))
$trigger = New-ScheduledTaskTrigger -AtStartup
$trigger.Delay = 'PT8S'
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force `
    -Description 'Re-arm one-shot BootNext for CMP 30HX NOFLR display EFI' | Out-Null
Write-Host "[+] scheduled task registered: $taskName"

# 4b. PCIe Gen3 link setter.  After the EFI handoff the link comes up Gen1/Gen2
#     (RM reports cap=Gen3/max=Gen3 with RMPcieLinkSpeed=5); a SYSTEM boot task
#     runs CMP30HX-Gen3Set.exe --gen 3 --wait 120, which asks RM
#     (NV2080_CTRL_CMD_BUS_SET_PCIE_SPEED) to train the link at Gen3 (8.0 GT/s).
#     Source: tools\gen3set\Gen3Set.cs,
#     compiled with the Windows built-in .NET Framework C# compiler.
$gen3Exe = Join-Path $InstallDir 'CMP30HX-Gen3Set.exe'
$gen3Src = Join-Path $repoRoot 'tools\gen3set\Gen3Set.cs'
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if ((Test-Path -LiteralPath $gen3Src) -and (Test-Path -LiteralPath $csc)) {
    & $csc /nologo /optimize+ "/out:$gen3Exe" $gen3Src | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $gen3Exe)) { throw 'Gen3Set.exe compile failed' }
    Write-Host ("[+] Gen3 link setter built: {0} ({1} bytes)" -f $gen3Exe, (Get-Item -LiteralPath $gen3Exe).Length)
    $gen3Task = 'CMP30HX-Gen3Speed'
    Unregister-ScheduledTask -TaskName $gen3Task -Confirm:$false -ErrorAction SilentlyContinue
    # Wait up to 120 s for the driver/RM to become ready (slow boots), and run
    # once more at logon (covers links reset after boot).  If RM reports the link
    # is Gen2-limited, CMP30HX-Gen3Set.exe fails fast with a clear message in
    # gen3-set.log; a link that came up at Gen2 is bounced via Gen1 first.
    $gen3Action = New-ScheduledTaskAction -Execute $gen3Exe -Argument '--gen 3 --wait 120'
    $gen3Trigger = New-ScheduledTaskTrigger -AtStartup
    $gen3Logon = New-ScheduledTaskTrigger -AtLogOn
    $gen3Logon.Delay = 'PT15S'
    $gen3Principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $gen3Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    Register-ScheduledTask -TaskName $gen3Task -Action $gen3Action -Trigger @($gen3Trigger, $gen3Logon) -Principal $gen3Principal -Settings $gen3Settings -Force `
        -Description 'CMP 30HX PCIe Gen3 link setter (RM BUS_SET_PCIE_SPEED 3)' | Out-Null
    Write-Host "[+] scheduled task registered: $gen3Task"
} else {
    Write-Warning 'tools\gen3set\Gen3Set.cs or csc.exe missing; Gen3 boot task NOT registered'
}
# Retire the old third-party CMP30HXUnlocker Gen3 task if it is still enabled.
$oldGen3 = Get-ScheduledTask -TaskName 'CMP30HX-PCIe-Speed' -ErrorAction SilentlyContinue
if ($oldGen3 -and $oldGen3.State -ne 'Disabled') {
    Disable-ScheduledTask -TaskName 'CMP30HX-PCIe-Speed' -ErrorAction SilentlyContinue | Out-Null
    Write-Host '[+] old task CMP30HX-PCIe-Speed disabled (replaced by CMP30HX-Gen3Speed)'
}

# 5. Arm BootNext for the next boot.
Remove-Item -LiteralPath (Join-Path $InstallDir 'display-autostart.log') -Force -ErrorAction SilentlyContinue
& powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File (Join-Path $InstallDir 'display_autostart.ps1')
if (Test-Path -LiteralPath (Join-Path $InstallDir 'display-autostart.log')) {
    Get-Content -LiteralPath (Join-Path $InstallDir 'display-autostart.log') -Encoding UTF8 | Select-Object -Last 2 | ForEach-Object { Write-Host "    $_" }
}

# 6. Post-install self-check.  Before the first reboot the GPU may still be in
# its pre-unlock state, so run it again after the reboot to confirm the result:
#   powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
if (-not $SkipVerify) {
    Write-Host ''
    Write-Host '[+] post-install self-check (run verify_display.ps1 again after the next reboot):'
    $verify = Join-Path $InstallDir 'verify_display.ps1'
    if (Test-Path -LiteralPath $verify) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $verify -OutFile (Join-Path $InstallDir 'verify-last.txt')
        Write-Host ("    verify exit={0} (0=PASS, 2=FAIL); details in {1}" -f $LASTEXITCODE, (Join-Path $InstallDir 'verify-last.txt'))
    }
}

Write-Host ''
Write-Host 'Install complete. Reboot now. Requirements for the next boot:'
Write-Host '  * Display connected to the 30HX DisplayPort (J1) (DVI/J5 tables are patched too).'
Write-Host '  * The EFI runs before Windows, unlocks the GPU/display, then chainloads Windows.'
Write-Host '  * The startup task re-arms BootNext each boot; BootOrder keeps Windows Boot Manager first.'
Write-Host '  * If the newest EFI log has no HANDOFF_READY, the task skips arming BootNext (no boot loop);'
Write-Host '    after fixing the EFI run "python C:\ProgramData\cmp-display\display_bootnext_arm.py" manually.'
Write-Host '  * After the reboot run: powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1'
Write-Host 'Rollback: run uninstall_display.ps1 (elevated), then reboot.'
} finally {
    if ($espAdded) {
        try {
            $p = Get-Partition -DriveLetter ($EspDrive.TrimEnd(':', '\')) -ErrorAction SilentlyContinue
            if ($p) { Remove-PartitionAccessPath -InputObject $p -AccessPath "$EspDrive\" -ErrorAction SilentlyContinue }
        } catch { }
        Write-Host "[+] ESP drive letter $EspDrive released"
    }
}
