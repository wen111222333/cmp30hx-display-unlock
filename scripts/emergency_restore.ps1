<#
.SYNOPSIS
Emergency rollback for the CMP 30HX NOFLR display unlock.
.DESCRIPTION
Pure PowerShell + built-in Windows tools (schtasks.exe, bcdedit.exe, mountvol.exe,
reg.exe, powercfg.exe). Does not need the EFI, the GPU driver, Python or the
repo's other scripts, so it can also be run from WinRE / Safe Mode:
  powershell -ExecutionPolicy Bypass -File scripts\emergency_restore.ps1
or double-click Emergency-Restore.cmd (self-elevates).
Removes CMP30HX-* tasks, the ESP files \EFI\30HX\BOOTX64.EFI + DISPLAY.EFI
(+ dumper files), TPC.CFG / REBAR.CFG / GEN3.CFG, the "CMP30HX NOFLR Display"
firmware entry and one-shot BootNext, the display registry profile (restores
backup\reg-before-display.reg, then removes our values), and restores the saved
Fast Startup / PCIe ASPM values (power-before-unlock.json).
Keeps C:\ProgramData\cmp-display\vbios.rom and the self-signed cert / .cer.
#>
param(
    [string]$EspDrive = '',
    [string]$InstallDir = 'C:\ProgramData\cmp-display',
    [switch]$NoElevate
)
$ErrorActionPreference = 'Continue'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    if ($NoElevate) { Write-Host '[!] 需要管理员权限：请用管理员 PowerShell 运行本脚本。'; exit 1 }
    $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    if ($EspDrive) { $argsList += @('-EspDrive', $EspDrive) }
    if ($InstallDir -ne 'C:\ProgramData\cmp-display') { $argsList += @('-InstallDir', ('"' + $InstallDir + '"')) }
    try { $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argsList -PassThru -Wait; exit $p.ExitCode }
    catch { Write-Host ('[!] 提权失败: ' + $_.Exception.Message); exit 1 }
}

function Say([string]$s) { Write-Host $s }
$errors = 0

# 1. Scheduled tasks
foreach ($tn in 'CMP30HX-DisplayBootNext', 'CMP30HX-Gen3Speed', 'CMP30HX-BootHealth', 'CMP30HX-PowerLimit', 'CMP30HX-DumpResume', 'CMP30HX-MaxPerf') {
    & schtasks.exe /delete /tn $tn /f 2>$null | Out-Null
}
Say '[+] 已删除计划任务（存在则删）：CMP30HX-DisplayBootNext / CMP30HX-Gen3Speed / CMP30HX-BootHealth / CMP30HX-PowerLimit / CMP30HX-DumpResume / CMP30HX-MaxPerf'
$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (Test-Path -LiteralPath $smi) { & $smi -rgc *> $null }

# 2. BootNext + firmware entry "CMP30HX NOFLR Display"
$py = $null
foreach ($c in @((Join-Path $InstallDir 'python\python.exe'))) { if (Test-Path -LiteralPath $c) { $py = $c; break } }
if (-not $py) {
    $pf = Join-Path $InstallDir 'python-path.txt'
    if (Test-Path -LiteralPath $pf) { $s = ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim(); if ($s -and (Test-Path -LiteralPath $s)) { $py = $s } }
}
$arm = Join-Path $InstallDir 'display_bootnext_arm.py'
if ($py -and (Test-Path -LiteralPath $arm)) {
    & $py $arm --uninstall 2>&1 | ForEach-Object { Say ('    ' + ([string]$_)) }
} else {
    & bcdedit.exe /deletevalue '{fwbootmgr}' bootsequence 2>$null | Out-Null
}
# Delete the "CMP30HX NOFLR Display" firmware entry itself (display_bootnext_arm.py
# --uninstall only clears BootNext / BootOrder; the BootXXXX variable remains).
$enum = & bcdedit.exe /enum firmware 2>$null
$curId = $null; $removed = 0
foreach ($ln in $enum) {
    $m = [regex]::Match($ln, '^\s*(?:identifier|标识符)\s+(\{[^}]+\})\s*$')
    if ($m.Success) { $curId = $m.Groups[1].Value }
    if ($ln -match 'CMP30HX NOFLR Display' -and $curId) {
        & bcdedit.exe /delete $curId /f 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $removed++ }
        $curId = $null
    }
}
Say ("[+] 已清除 BootNext，移除 CMP30HX NOFLR Display 固件启动项 {0} 个" -f $removed)

# 3. ESP files (mountvol; works without Storage cmdlets)
function Find-FreeLetter {
    foreach ($d in 'Q','R','S','T','W','V','U','P','O','N') {
        if (-not (Test-Path -LiteralPath "${d}:\")) { return $d }
    }
    return $null
}
$letter = $null
if ($EspDrive) {
    if (Test-Path -LiteralPath ("{0}\EFI" -f $EspDrive.TrimEnd(':', '\'))) { $letter = $EspDrive.TrimEnd(':', '\') }
} else {
    foreach ($d in 'Q','R','S','T','W','V','U') { if (Test-Path -LiteralPath "${d}:\EFI\30HX") { $letter = $d; break } }
}
$mountedByUs = $false
if (-not $letter) {
    $letter = Find-FreeLetter
    if ($letter) {
        & mountvol.exe "${letter}:" /S 2>$null | Out-Null
        Start-Sleep -Milliseconds 700
        if (Test-Path -LiteralPath "${letter}:\EFI") { $mountedByUs = $true }
        else { & mountvol.exe "${letter}:" /D 2>$null | Out-Null; $letter = $null }
    }
}
if ($letter) {
    try {
        $efiDir = "${letter}:\EFI\30HX"
        foreach ($f in 'BOOTX64.EFI', 'DISPLAY.EFI', 'VBIOSDUMP.EFI', 'VBIOSDUMP.TXT', 'VBIOS_RAW.ROM') {
            $p = Join-Path $efiDir $f
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue; Say "[+] 已删除 $p" }
        }
        if ((Test-Path -LiteralPath $efiDir) -and -not (Get-ChildItem -LiteralPath $efiDir -Force -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $efiDir -Force -ErrorAction SilentlyContinue
        }
        foreach ($f in 'TPC.CFG', 'REBAR.CFG', 'GEN3.CFG', 'AUDIO.CFG') {
            $p = "${letter}:\EFI\40HX\$f"
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue; Say "[+] 已删除 $p" }
        }
    } finally {
        if ($mountedByUs) { & mountvol.exe "${letter}:" /D 2>$null | Out-Null }
    }
} else {
    Say '[!] 没有找到可用的 ESP 盘符：ESP 上的 EFI / CFG 文件未清理（可在 WinRE 里手动删除 \EFI\30HX 与 \EFI\40HX\*.CFG）。'
    $errors++
}

# 4. Registry profile
$backupReg = Join-Path $InstallDir 'backup\reg-before-display.reg'
if (Test-Path -LiteralPath $backupReg) {
    & reg.exe import $backupReg 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { Say "[+] 已还原注册表备份: $backupReg" }
    else { Say ("[!] reg import 返回 {0}（继续移除我们的键值）" -f $LASTEXITCODE) }
} else {
    Say '[i] 没有找到 reg-before-display.reg，直接移除我们的注册表键值。'
}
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
        if ($p -and (($p.MatchingDeviceId -match '(?i)VEN_10DE&DEV_2189') -or ($p.DriverDesc -match '30HX|2189'))) { $classKey = $_.PSPath }
    }
}
if ($classKey) {
    foreach ($n in $names) { Remove-ItemProperty -Path $classKey -Name $n -ErrorAction SilentlyContinue }
    $still = @($names | Where-Object { $null -ne (Get-ItemProperty -Path $classKey -Name $_ -ErrorAction SilentlyContinue) })
    if ($still.Count -eq 0) { Say '[+] 显示 profile 注册表值已移除' }
    else { Say ('[!] 仍存在的键值: ' + ($still -join ', ')); $errors++ }
} else {
    Say '[!] 没找到 10de:2189 的显示类注册表键（可能驱动/设备不在此系统）'
}

# 5. Fast Startup / PCIe ASPM originals
$pbk = Join-Path $InstallDir 'power-before-unlock.json'
if (Test-Path -LiteralPath $pbk) {
    try {
        $pb = Get-Content -LiteralPath $pbk -Raw -Encoding UTF8 | ConvertFrom-Json
        $hibKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
        if ($pb.HiberbootPresent -eq $true) {
            Set-ItemProperty -Path $hibKey -Name 'HiberbootEnabled' -Value ([int]$pb.HiberbootEnabled) -Type DWord -ErrorAction SilentlyContinue
        } elseif ($pb.HiberbootPresent -eq $false) {
            Remove-ItemProperty -Path $hibKey -Name 'HiberbootEnabled' -ErrorAction SilentlyContinue
        }
        $pcfg = Join-Path $env:SystemRoot 'System32\powercfg.exe'
        if ($pb.AspmCaptured -eq $true) {
            if ($null -ne $pb.AspmAc) { & $pcfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM ([string][int]$pb.AspmAc) 2>$null | Out-Null }
            if ($null -ne $pb.AspmDc) { & $pcfg /setdcvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM ([string][int]$pb.AspmDc) 2>$null | Out-Null }
            & $pcfg /setactive SCHEME_CURRENT 2>$null | Out-Null
        }
        Remove-Item -LiteralPath $pbk -Force -ErrorAction SilentlyContinue
        Say ("[+] 已还原快速启动 / PCIe ASPM 设置（HiberbootEnabled={0}, ASPM AC={1}/DC={2}）" -f $pb.HiberbootEnabled, $pb.AspmAc, $pb.AspmDc)
    } catch { Say ('[!] 还原省电设置失败: ' + $_.Exception.Message); $errors++ }
} else {
    Say '[i] 没有 power-before-unlock.json（跳过省电设置还原）'
}

# 6. Power limit changed by power_mode.ps1
$plBackup = Join-Path $InstallDir 'power-limit-before.json'
if ((Test-Path -LiteralPath $plBackup) -and (Test-Path -LiteralPath $smi)) {
    try {
        $plb = Get-Content -LiteralPath $plBackup -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -ne $plb.OriginalLimitW) {
            & $smi -pl ([int]$plb.OriginalLimitW) *> $null
            Say ("[+] 已恢复功率墙: {0} W" -f [int]$plb.OriginalLimitW)
        }
    } catch { Say ('[!] 恢复功率墙失败: ' + $_.Exception.Message); $errors++ }
    Remove-Item -LiteralPath $plBackup -Force -ErrorAction SilentlyContinue
}

Say ''
if ($errors -eq 0) {
    Say '救急恢复完成：重启后回到未解锁状态（VBIOS 备份 vbios.rom 与自签证书保留）。'
} else {
    Say ("救急恢复完成，但有 {0} 项需要人工确认（见上面 [!] 行）。重启后如仍有异常请检查。" -f $errors)
}
exit 0
