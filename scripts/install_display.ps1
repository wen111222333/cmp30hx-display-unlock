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
    [switch]$NoTpcUnlock,
    [switch]$Rebar,
    [switch]$NoRebar,
    [switch]$Audio,
    [switch]$NoAudio,
    [switch]$SignEfi,
    [switch]$NoSignEfi,
    [switch]$NoEfiGen3,
    [switch]$PowerLimit145,
    [switch]$NoPowerLimit145,
    [switch]$NoPowerTweaks
)
$ErrorActionPreference = 'Stop'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script from an elevated (Administrator) PowerShell.'
}

$here = $PSScriptRoot
$repoRoot = Split-Path -Parent $here
$EfiSha = '752AFCF4D1FA61D2D5A5A94A849808EA9009677BBFC0CB95444DFD8AC4096401'
$VbiosSha = '585ECB871016A4F02D64BB7E16BD32CE2F260115BB197C89AF4FDC93ECBA24CD'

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
# The same EFI binary is copied twice: BOOTX64.EFI (stage 1: EFI Gen3 stage when
# GEN3.CFG=1, otherwise directly the display stage) and DISPLAY.EFI (stage 2:
# display unlock + Windows handoff, always display stage by own-path check).
Copy-Item -LiteralPath $EfiPath -Destination "$EspDrive\EFI\30HX\BOOTX64.EFI" -Force
Copy-Item -LiteralPath $EfiPath -Destination "$EspDrive\EFI\30HX\DISPLAY.EFI" -Force
$gotEfi = (Get-FileHash "$EspDrive\EFI\30HX\BOOTX64.EFI" -Algorithm SHA256).Hash
Write-Host ("[+] EFI  -> {0}\EFI\30HX\BOOTX64.EFI + DISPLAY.EFI  len={1} sha256={2}" -f $EspDrive, (Get-Item "$EspDrive\EFI\30HX\BOOTX64.EFI").Length, $gotEfi)
if ($gotEfi -ne $EfiSha) {
    Write-Warning "EFI SHA-256 differs from the tested build ($EfiSha); continuing with your local build."
}

# 1a. Optional Secure Boot self-signing (default OFF).  Signs the ESP EFI with a
#     self-signed code-signing certificate kept in LocalMachine\My
#     (CN=CMP30HX-EFI-SelfSign) and exports the public cert to
#     C:\ProgramData\cmp-display\CMP30HX-SB.cer.  Firmware Secure Boot only
#     accepts the signed EFI after the user appends this .cer to Authorized
#     Signatures (db) in BIOS Key Management (manual step; may need to clear
#     the PK / enter Setup Mode first).  The certificate is reused on
#     re-sign, so the BIOS enrollment survives EFI updates.
$signTmp = "$EspDrive\EFI\30HX\BOOTX64.EFI.tmp_sign"
if ($SignEfi -and -not $NoSignEfi) {
    try {
        $certSubject = 'CN=CMP30HX-EFI-SelfSign'
        $cert = Get-ChildItem Cert:\LocalMachine\My -ErrorAction SilentlyContinue | Where-Object { $_.Subject -eq $certSubject -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date).AddDays(30) } | Sort-Object NotAfter -Descending | Select-Object -First 1
        if (-not $cert) {
            $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $certSubject -CertStoreLocation 'Cert:\LocalMachine\My' -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(10)
        }
        $cerPath = Join-Path $InstallDir 'CMP30HX-SB.cer'
        Export-Certificate -Cert $cert -FilePath $cerPath -Type CERT -Force | Out-Null
        foreach ($efiName in 'BOOTX64.EFI', 'DISPLAY.EFI') {
            $efiOnEsp = "$EspDrive\EFI\30HX\$efiName"
            $signTmp = "$efiOnEsp.tmp_sign"
            Copy-Item -LiteralPath $efiOnEsp -Destination $signTmp -Force
            $sigRes = Set-AuthenticodeSignature -FilePath $signTmp -Certificate $cert -HashAlgorithm SHA256 -ErrorAction Stop
            if (-not $sigRes -or -not $sigRes.SignerCertificate) { throw ('Set-AuthenticodeSignature failed: ' + $(if ($sigRes) { $sigRes.Status } else { 'no result' })) }
            Move-Item -LiteralPath $signTmp -Destination $efiOnEsp -Force
        }
        Write-Host ("[+] Secure Boot self-sign: ON  EFI signed with {0} (thumbprint {1})" -f $cert.Subject, $cert.Thumbprint)
        Write-Host ("    public cert -> {0}" -f $cerPath)
        Write-Host '    Manual step: BIOS -> Key Management -> Secure Boot -> Authorized Signatures (db) -> Append this .cer, then enable Secure Boot.'
        Write-Host '    (If the db menu is greyed out, clear the PK / enter Setup Mode first; menu names vary by motherboard.)'
    } catch {
        if (Test-Path -LiteralPath $signTmp) { Remove-Item -LiteralPath $signTmp -Force -ErrorAction SilentlyContinue }
        throw ('Secure Boot self-sign failed: ' + $_.Exception.Message)
    }
} else {
    Write-Host '[+] Secure Boot self-sign: OFF  (EFI is unsigned; keep Secure Boot disabled in BIOS)'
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

# 1c. Optional 8 GiB ReBAR (experimental, default OFF): EFI policy file
#     \EFI\40HX\REBAR.CFG.  "CMP40HX_REBAR_V1=1" lets the EFI relocate BAR1
#     to an 8 GiB-aligned 64-bit MMIO window (needs BIOS Above 4G Decoding and
#     a free 8 GiB-aligned MMIO span; otherwise the EFI logs SKIPPED and keeps
#     the stock BARs).  Default (no switch) = OFF (REBAR.CFG=0).  -Rebar opts
#     in; -NoRebar wins if both are given.
$rebarCfg = Join-Path $policyDir 'REBAR.CFG'
if ($Rebar -and -not $NoRebar) {
    [IO.File]::WriteAllText($rebarCfg, "CMP40HX_REBAR_V1=1`n", [Text.Encoding]::ASCII)
    Write-Host '[+] ReBAR 8 GiB (experimental): ON   (EFI\40HX\REBAR.CFG=1, opted in)'
} else {
    [IO.File]::WriteAllText($rebarCfg, "CMP40HX_REBAR_V1=0`n", [Text.Encoding]::ASCII)
    Write-Host '[+] ReBAR 8 GiB (experimental): OFF  (EFI\40HX\REBAR.CFG=0, default)'
}

# 1c-2. Optional HDA audio output (experimental, default OFF): policy file
#       \EFI\40HX\AUDIO.CFG "CMP40HX_AUDIO_V1=1" lets the display-stage EFI
#       expose the hidden HDA function (PCI function 1) and assign its BAR.
#       Default (no switch) = OFF (AUDIO.CFG=0). -Audio opts in; -NoAudio wins.
$audioCfg = Join-Path $policyDir 'AUDIO.CFG'
if ($Audio -and -not $NoAudio) {
    [IO.File]::WriteAllText($audioCfg, "CMP40HX_AUDIO_V1=1`n", [Text.Encoding]::ASCII)
    Write-Host '[+] HDA audio output (experimental): ON    (EFI\40HX\AUDIO.CFG=1, opted in)'
} else {
    [IO.File]::WriteAllText($audioCfg, "CMP40HX_AUDIO_V1=0`n", [Text.Encoding]::ASCII)
    Write-Host '[+] HDA audio output (experimental): OFF   (EFI\40HX\AUDIO.CFG=0, default)'
}

# 1d. EFI-stage Gen3 (default ON): policy file \EFI\40HX\GEN3.CFG.
#     "CMP40HX_EFI_GEN3_V1=1": BOOTX64.EFI runs as stage 1 (4-gate Gen3
#     policy/TLS + post-FLR) and chains to \EFI\30HX\DISPLAY.EFI (stage 2:
#     display unlock, then Windows).  "=0" (-NoEfiGen3): BOOTX64.EFI runs the
#     display stage directly; Gen3 then only via the Windows CMP30HX-Gen3Speed task.
$gen3Cfg = Join-Path $policyDir 'GEN3.CFG'
if (-not $NoEfiGen3) {
    [IO.File]::WriteAllText($gen3Cfg, "CMP40HX_EFI_GEN3_V1=1`n", [Text.Encoding]::ASCII)
    Write-Host '[+] EFI Gen3 stage (2-stage boot): ON   (EFI\40HX\GEN3.CFG=1 -> DISPLAY.EFI -> Windows)'
} else {
    [IO.File]::WriteAllText($gen3Cfg, "CMP40HX_EFI_GEN3_V1=0`n", [Text.Encoding]::ASCII)
    Write-Host '[+] EFI Gen3 stage (2-stage boot): OFF  (EFI\40HX\GEN3.CFG=0; Gen3 via Windows task only)'
}

# 2. Build the software VBIOS override.
$romOut = Join-Path $InstallDir '30hx-display-override-final.rom'
& $py (Join-Path $repoRoot 'vbios\build_30hx_display_vbios.py') $StockVbios -o $romOut
if ($LASTEXITCODE -ne 0) { throw 'VBIOS override build failed' }
$gotRom = (Get-FileHash -LiteralPath $romOut -Algorithm SHA256).Hash
if ((Get-Item -LiteralPath $romOut).Length -ne 327168) { throw "built VBIOS override has unexpected size $((Get-Item -LiteralPath $romOut).Length)" }
if ($gotRom -eq $VbiosSha) {
    Write-Host "[+] vbios override built: $romOut sha256=$gotRom (tested full-TU116 90.16.58.00.21 override)"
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
foreach ($f in 'display_autostart.ps1', 'display_bootnext_arm.py', 'uefi_boot_helper.py', 'verify_display.ps1', 'pcie_bw_test.py', 'performance_mode.ps1', 'bench_gpu.py', 'set_pcie_gen.ps1', 'check_and_fix.ps1', 'status_summary.ps1', 'emergency_restore.ps1', 'collect_reports.ps1', 'power_mode.ps1', 'boot_health.ps1', 'clean_old_tools.ps1', 'uninstall_display.ps1') {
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
    $gen3Action = New-ScheduledTaskAction -Execute $gen3Exe -Argument '--gen 3 --wait 120 --fallback-gen2'
    # Six triggers (same action/args): boot, boot+10s early safety net, boot+45s,
    # logon+5s, logon+60s and wake-from-sleep, so a slow boot or a link drop after
    # logon still gets another chance.  CMP30HX-Gen3Set.exe itself polls every
    # 200 ms during the first 20 s after it starts, so the normal boot succeeds as
    # soon as the driver/RM appears; the extra triggers only cover missed runs
    # (overlapping runs are skipped by MultipleInstances=IgnoreNew).
    $gen3Trigger = New-ScheduledTaskTrigger -AtStartup
    $gen3TriggerEarly = New-ScheduledTaskTrigger -AtStartup; $gen3TriggerEarly.Delay = 'PT10S'
    $gen3Trigger2 = New-ScheduledTaskTrigger -AtStartup; $gen3Trigger2.Delay = 'PT45S'
    $gen3Logon = New-ScheduledTaskTrigger -AtLogOn; $gen3Logon.Delay = 'PT5S'
    $gen3Logon2 = New-ScheduledTaskTrigger -AtLogOn; $gen3Logon2.Delay = 'PT60S'
    # Wake-from-sleep/hibernate retry: Power-Troubleshooter event 1 (System log)
    $gen3WakeSub = '<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name="Microsoft-Windows-Power-Troubleshooter"] and EventID=1]]</Select></Query></QueryList>'
    $gen3Wake = New-CimInstance -ClassName MSFT_TaskEventTrigger -Namespace root/Microsoft/Windows/TaskScheduler -Property @{ Enabled = $true; Subscription = $gen3WakeSub } -ClientOnly
    # Register-ScheduledTask requires the base MSFT_TaskTrigger PSTypeName on the event trigger too
    $gen3Wake.PSObject.TypeNames.Insert(0, 'Microsoft.Management.Infrastructure.CimInstance#MSFT_TaskTrigger')
    $gen3Principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $gen3Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    Register-ScheduledTask -TaskName $gen3Task -Action $gen3Action -Trigger @($gen3Trigger, $gen3TriggerEarly, $gen3Trigger2, $gen3Logon, $gen3Logon2, $gen3Wake) -Principal $gen3Principal -Settings $gen3Settings -Force `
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

# 4b2. Boot health log task: append one line per boot to work\boot-health.log
#      (EFI log ran / HANDOFF_READY / Display Attached-Active / PCIe link / SM count).
$bhScript = Join-Path $InstallDir 'boot_health.ps1'
if (Test-Path -LiteralPath $bhScript) {
    $bhTask = 'CMP30HX-BootHealth'
    Unregister-ScheduledTask -TaskName $bhTask -Confirm:$false -ErrorAction SilentlyContinue
    $bhAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $bhScript)
    $bhTrigger = New-ScheduledTaskTrigger -AtStartup; $bhTrigger.Delay = 'PT70S'
    $bhPrincipal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $bhSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
    Register-ScheduledTask -TaskName $bhTask -Action $bhAction -Trigger $bhTrigger -Principal $bhPrincipal -Settings $bhSettings -Force -Description 'CMP 30HX boot health log (work\boot-health.log)' | Out-Null
    Write-Host "[+] scheduled task registered: $bhTask"
}

# 4c. Power tweaks for Gen3 stability (default ON; -NoPowerTweaks opts out).
#     Disable Fast Startup (HiberbootEnabled=0) and PCIe ASPM (AC/DC = 0) so a
#     shutdown/hibernate resume or ASPM power saving does not drop the link back
#     to Gen1/Gen2.  The pre-install values are saved once (kept across
#     re-installs) to power-before-unlock.json and restored by
#     uninstall_display.ps1 (or by re-running with -NoPowerTweaks).
$powerBackup = Join-Path $InstallDir 'power-before-unlock.json'
$hibKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
function Get-AspmIndex {
    param([string]$Kind)
    try {
        $q = (& "$env:SystemRoot\System32\powercfg.exe" /query SCHEME_CURRENT SUB_PCIEXPRESS ASPM 2>$null | Out-String)
        if ($Kind -eq 'AC') { $pat = '(?:当前交流电源设置索引|Current AC Power Setting Index)\s*[:：]\s*0x([0-9a-fA-F]+)' }
        else { $pat = '(?:当前直流电源设置索引|Current DC Power Setting Index)\s*[:：]\s*0x([0-9a-fA-F]+)' }
        $m = [regex]::Match($q, $pat)
        if ($m.Success) { return [int64][Convert]::ToInt64($m.Groups[1].Value, 16) }
    } catch { }
    return $null
}
function Restore-PowerTweaks {
    if (-not (Test-Path -LiteralPath $powerBackup)) { return $false }
    try {
        $b = Get-Content -LiteralPath $powerBackup -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($b.HiberbootPresent -eq $true) {
            Set-ItemProperty -Path $hibKey -Name 'HiberbootEnabled' -Value ([int]$b.HiberbootEnabled) -Type DWord -ErrorAction SilentlyContinue
        } elseif ($b.HiberbootPresent -eq $false) {
            Remove-ItemProperty -Path $hibKey -Name 'HiberbootEnabled' -ErrorAction SilentlyContinue
        }
        if ($b.AspmCaptured -eq $true) {
            if ($null -ne $b.AspmAc) { & "$env:SystemRoot\System32\powercfg.exe" /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM ([string][int]$b.AspmAc) 2>$null | Out-Null }
            if ($null -ne $b.AspmDc) { & "$env:SystemRoot\System32\powercfg.exe" /setdcvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM ([string][int]$b.AspmDc) 2>$null | Out-Null }
            & "$env:SystemRoot\System32\powercfg.exe" /setactive SCHEME_CURRENT 2>$null | Out-Null
        }
        Write-Host ("[+] power tweaks restored from {0} (HiberbootEnabled={1}, ASPM AC={2}/DC={3})" -f $powerBackup, $b.HiberbootEnabled, $b.AspmAc, $b.AspmDc)
        return $true
    } catch { Write-Warning ('restore power tweaks failed: ' + $_.Exception.Message); return $false }
}
if ($NoPowerTweaks) {
    if (-not (Restore-PowerTweaks)) { Write-Host '[+] power tweaks: OFF  (-NoPowerTweaks; Fast Startup / PCIe ASPM left unchanged)' }
} else {
    if (-not (Test-Path -LiteralPath $powerBackup)) {
        $hp = $false; $hv = $null
        $curP = Get-ItemProperty -Path $hibKey -Name 'HiberbootEnabled' -ErrorAction SilentlyContinue
        if ($null -ne $curP -and $null -ne $curP.HiberbootEnabled) { $hp = $true; $hv = [int]$curP.HiberbootEnabled }
        $aspAc = Get-AspmIndex 'AC'; $aspDc = Get-AspmIndex 'DC'
        $pb = [ordered]@{ HiberbootPresent = $hp; HiberbootEnabled = $hv; AspmCaptured = (($null -ne $aspAc) -or ($null -ne $aspDc)); AspmAc = $aspAc; AspmDc = $aspDc; CapturedAt = (Get-Date).ToString('o') }
        ($pb | ConvertTo-Json) | Set-Content -LiteralPath $powerBackup -Encoding UTF8
        Write-Host ("[+] power backup saved: {0} (HiberbootEnabled={1}, ASPM AC={2}/DC={3})" -f $powerBackup, $hv, $aspAc, $aspDc)
    } else {
        Write-Host ("[+] power backup already exists (pre-install state kept): {0}" -f $powerBackup)
    }
    try {
        Set-ItemProperty -Path $hibKey -Name 'HiberbootEnabled' -Value 0 -Type DWord -ErrorAction Stop
        & "$env:SystemRoot\System32\powercfg.exe" /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null | Out-Null
        & "$env:SystemRoot\System32\powercfg.exe" /setdcvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null | Out-Null
        & "$env:SystemRoot\System32\powercfg.exe" /setactive SCHEME_CURRENT 2>$null | Out-Null
        Write-Host '[+] power tweaks: Fast Startup disabled (HiberbootEnabled=0) and PCIe ASPM Off (AC/DC=0)'
    } catch { Write-Warning ('apply power tweaks failed (not fatal): ' + $_.Exception.Message) }
}

# 4c. Optional 145 W power limit with boot persistence (default: leave stock 125 W).
#     GUI / installer passes -PowerLimit145 or -NoPowerLimit145; CLI callers that
#     omit both leave any existing power-limit setting untouched.
$powerScript = Join-Path $InstallDir 'power_mode.ps1'
if (Test-Path -LiteralPath $powerScript) {
    if ($PowerLimit145 -and -not $NoPowerLimit145) {
        Write-Host '[+] 145 W power limit: applying and registering CMP30HX-PowerLimit boot task...'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $powerScript -Limit 145
        if ($LASTEXITCODE -ne 0) {
            Write-Warning ("power_mode.ps1 -Limit 145 failed (exit {0}); you can retry after reboot with: powershell -ExecutionPolicy Bypass -File `"$powerScript`" -Limit 145" -f $LASTEXITCODE)
        }
    } elseif ($NoPowerLimit145) {
        $plBackup = Join-Path $InstallDir 'power-limit-before.json'
        $plTask = Get-ScheduledTask -TaskName 'CMP30HX-PowerLimit' -ErrorAction SilentlyContinue
        if ((Test-Path -LiteralPath $plBackup) -or $plTask) {
            Write-Host '[+] 145 W power limit: restoring original limit and removing CMP30HX-PowerLimit...'
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $powerScript -Restore
            if ($LASTEXITCODE -ne 0) {
                Write-Warning ("power_mode.ps1 -Restore failed (exit {0}); retry after reboot with: powershell -ExecutionPolicy Bypass -File `"$powerScript`" -Restore" -f $LASTEXITCODE)
            }
        } else {
            Write-Host '[+] 145 W power limit: OFF (stock 125 W default, no saved target)'
        }
    }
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
if ($Rebar -and -not $NoRebar) { Write-Host '  * ReBAR 8 GiB requested (EFI\40HX\REBAR.CFG=1): needs BIOS Above 4G Decoding and a free' ; Write-Host '    8 GiB-aligned MMIO window; run Check-And-Fix.cmd / bench_gpu.py after reboot to see BAR1.' }
if ($Audio -and -not $NoAudio) { Write-Host '  * HDA audio (experimental, EFI\40HX\AUDIO.CFG=1): after reboot check Device Manager / playback devices' ; Write-Host '    for an NVIDIA HDA audio function (not yet hardware-verified on 30HX; may not work on all boards).' }
if ($SignEfi -and -not $NoSignEfi) { Write-Host '  * Secure Boot self-sign requested: append C:\ProgramData\cmp-display\CMP30HX-SB.cer to BIOS' ; Write-Host '    Key Management -> Authorized Signatures (db) before enabling Secure Boot.' }
if (-not $NoEfiGen3) { Write-Host '  * EFI Gen3 stage enabled: BOOTX64.EFI (Gen3 policy/TLS + post-Gen3 FLR) chains to DISPLAY.EFI' ; Write-Host '    (display unlock, NOFLR) which then chainloads Windows.' }
if ($NoPowerTweaks) { Write-Host '  * Power tweaks: OFF (-NoPowerTweaks); Fast Startup / PCIe ASPM left unchanged.' } else { Write-Host '  * Power tweaks: Fast Startup disabled and PCIe ASPM Off (saved in power-before-unlock.json; uninstall restores them).' }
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
