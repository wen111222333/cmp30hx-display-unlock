<#
.SYNOPSIS
Uninstall old CMP 30HX unlock versions and clean leftovers of similar tools.

.DESCRIPTION
One-shot clean-up before a fresh install (GUI button "清理旧版" / CLI --clean-old /
Clean-Old.cmd):
  1. runs uninstall_display.ps1 to remove this tool's own installation (tasks,
     EFI files, policy files, registry profile, Fast Startup / ASPM / power limit)
  2. backs up and removes conflicting third-party scheduled tasks (rommel /
     CMP30HXUnlocker, ngthaihoc Gen2 AIO, Asus UnlockTool, AutoHeal, ...)
  3. backs up the firmware boot list and deletes leftover boot entries of 30HX/40HX
     unlockers (including our old "CMP30HX NOFLR Display" entry)
  4. backs up and removes leftover ESP directories (\EFI\30HX, \EFI\40HX,
     \EFI\CMP30HX*, \EFI\CMPUNLOCKER, \EFI\40HXUNLOCK*, ...)
  5. moves known third-party ProgramData folders (CMP30HXUnlocker, ...) to the backup
  6. corrects a leftover Gen2 lock RMPcieLinkSpeed = 0x80000009 -> 5
Keeps C:\ProgramData\cmp-display (vbios.rom, certificates, tool caches) so the
installer can reinstall without a VBIOS file or a capture.

Everything removed is first copied to:
  C:\ProgramData\cmp-display\work\backup\old-tools-<yyyyMMdd-HHmmss>\
#>
param(
    [string]$InstallDir = 'C:\ProgramData\cmp-display',
    [string]$EspDrive = '',
    [switch]$NoElevate
)
$ErrorActionPreference = 'Continue'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    if ($NoElevate) { Write-Host '[!] 需要管理员权限：请用管理员 PowerShell 运行本脚本。'; exit 1 }
    $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    if ($InstallDir -ne 'C:\ProgramData\cmp-display') { $argsList += @('-InstallDir', ('"' + $InstallDir + '"')) }
    if ($EspDrive) { $argsList += @('-EspDrive', ('"' + $EspDrive + '"')) }
    try { $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argsList -PassThru -Wait; exit $p.ExitCode }
    catch { Write-Host ('[!] 提权失败: ' + $_.Exception.Message); exit 1 }
}

function Say([string]$s) { Write-Host $s }
$errors = 0
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$workDir = Join-Path $InstallDir 'work'
$backup = Join-Path $workDir ('backup\old-tools-' + $stamp)
New-Item -ItemType Directory -Force -Path $backup | Out-Null
$script:removedTasks = 0
$script:removedBoot = 0
$script:removedEsp = 0
$script:removedDirs = 0
$script:fixedReg = 0

Say '================================================================'
Say ' 清理旧版 / 其它 30HX 解锁工具残留'
Say (" 备份目录: {0}" -f $backup)
Say '================================================================'

# 1. Uninstall this tool's own installation (old or current version).
Say ''
Say '[1/6] 卸载本工具当前/旧版安装（uninstall_display.ps1）...'
$uninst = Join-Path $PSScriptRoot 'uninstall_display.ps1'
if (Test-Path -LiteralPath $uninst) {
    $uArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $uninst, '-InstallDir', $InstallDir)
    if ($EspDrive) { $uArgs += @('-EspDrive', $EspDrive) }
    & powershell.exe @uArgs 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { Say ('    ' + $_.Exception.Message) }
        else { Say ('    ' + ([string]$_)) }
    }
    if ($LASTEXITCODE -eq 0) { Say '[+] 本工具卸载步骤完成（VBIOS 备份与证书保留）' }
    else { Say ("[!] uninstall_display.ps1 返回 {0}，继续清理其它残留" -f $LASTEXITCODE); $errors++ }
} else {
    Say '[!] 找不到 uninstall_display.ps1（跳过本工具卸载；若装过旧版请先用旧版卸载/救急恢复）'
    $errors++
}

# 2. Conflicting third-party scheduled tasks: export XML, then remove.
Say ''
Say '[2/6] 备份并移除其它 30HX 解锁工具的计划任务...'
$ownTasks = @('CMP30HX-DisplayBootNext', 'CMP30HX-Gen3Speed', 'CMP30HX-BootHealth', 'CMP30HX-DumpResume', 'CMP30HX-MaxPerf')
$taskPat = '(?i)PCIe[-_ ]?Speed|SetGen|Gen2Speed|Gen2_Unlock|Batch_Gen2|CMP40HX|CMP30HXUnlocker|CMP40HXUnlocker|Code43_AutoHeal|GuardConfirm|UnlockTool|CMP30HXmodtoGEN2|P104'
try {
    $allTasks = @(Get-ScheduledTask -ErrorAction Stop)
    $tasks = @($allTasks | Where-Object { ($ownTasks -notcontains $_.TaskName) -and ($_.TaskName -match $taskPat) })
    if ($tasks.Count -eq 0) { Say '[i] 没有发现其它解锁工具的计划任务' }
    foreach ($t in $tasks) {
        $safe = (($t.TaskPath.Trim('\') + '\' + $t.TaskName) -replace '[\\/:*?"<>|]', '_').TrimStart('_')
        $xmlFile = Join-Path $backup ('tasks\' + $safe + '.xml')
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $xmlFile) | Out-Null
        try {
            $xml = Export-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction Stop
            [IO.File]::WriteAllText($xmlFile, $xml, (New-Object System.Text.UTF8Encoding($true)))
        } catch { Say ('    [!] 导出任务 XML 失败: ' + $t.TaskName + ' : ' + $_.Exception.Message) }
        $act = (@($t.Actions | ForEach-Object { (($_.Execute + ' ' + $_.Arguments) -replace '\s+', ' ').Trim() }) -join ' | ')
        if ($act.Length -gt 160) { $act = $act.Substring(0, 160) + '...' }
        try {
            Unregister-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Confirm:$false -ErrorAction Stop
            Say ("[+] 已移除计划任务 {0}{1}  ({2})" -f $t.TaskPath, $t.TaskName, $act)
            $script:removedTasks++
        } catch {
            $tn = $t.TaskPath.TrimEnd('\') + '\' + $t.TaskName
            & schtasks.exe /delete /tn $tn /f 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { Say ("[+] 已移除计划任务 {0}" -f $tn); $script:removedTasks++ }
            else { Say ('[!] 移除计划任务失败: ' + $tn + ' : ' + $_.Exception.Message); $errors++ }
        }
    }
} catch { Say ('[!] 枚举计划任务失败: ' + $_.Exception.Message); $errors++ }

# 3. Firmware boot entries: back up the whole list, then delete leftover unlocker entries.
Say ''
Say '[3/6] 备份并清理残留固件启动项...'
$bcd = Join-Path $env:SystemRoot 'System32\bcdedit.exe'
try {
    $fwText = (& $bcd /enum firmware 2>&1 | Out-String)
    [IO.File]::WriteAllText((Join-Path $backup 'bcd-firmware-before.txt'), $fwText, (New-Object System.Text.UTF8Encoding($true)))
    $entries = New-Object System.Collections.Generic.List[object]
    $curId = $null; $curDesc = ''; $curPath = ''
    foreach ($ln in ($fwText -split "`r?`n")) {
        if ($ln -match '^\s*(?:identifier|标识符)\s+(\{[^}]+\})\s*$') {
            if ($curId) { $entries.Add([pscustomobject]@{ Id = $curId; Desc = $curDesc; Path = $curPath }) }
            $curId = $Matches[1]; $curDesc = ''; $curPath = ''
        } elseif ($ln -match '^\s*(?:description|描述)\s+(.+?)\s*$') { $curDesc = $Matches[1] }
        elseif ($ln -match '^\s*path\s+(\\EFI\\.+?)\s*$') { $curPath = $Matches[1] }
    }
    if ($curId) { $entries.Add([pscustomobject]@{ Id = $curId; Desc = $curDesc; Path = $curPath }) }
    $ownLeft = @($entries | Where-Object {
            ($_.Desc -and ($_.Desc -match '(?i)CMP30HX|CMP40HX|30HX.*Unlock|Unlocker')) -or
            ($_.Path -and ($_.Path -match '(?i)^\\EFI\\(CMP30HX|CMP40HX|30HXG3TEST|30HXG3|CMPUNLOCKER|40HXUNLOCK|40HX-DIAG|30HX\\)'))
        })
    if ($ownLeft.Count -eq 0) { Say '[i] 没有发现残留的解锁工具固件启动项' }
    foreach ($en in $ownLeft) {
        $o = (& $bcd /delete $en.Id /f 2>&1 | Out-String).Trim()
        $chk = (& $bcd /enum firmware 2>&1 | Out-String)
        if ($chk -notmatch [regex]::Escape($en.Id)) {
            Say ("[+] 已删除固件启动项「{0}」 {1} ({2})" -f $en.Desc, $en.Path, $en.Id)
            $script:removedBoot++
        } else {
            Say ("[!] 无法删除固件启动项「{0}」 {1}：{2}" -f $en.Desc, $en.Id, ($o -replace '\s+', ' '))
            $errors++
        }
    }
} catch { Say ('[!] 清理固件启动项失败: ' + $_.Exception.Message); $errors++ }

# 4. ESP leftover directories: mount ESP (mountvol), back up, remove.
Say ''
Say '[4/6] 备份并清理 ESP 上的旧 EFI 目录...'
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
    foreach ($d in 'Q','R','S','T','W','V','U') {
        if (Test-Path -LiteralPath "${d}:\EFI\Microsoft") { $letter = $d; break }
    }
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
        $efiRoot = "${letter}:\EFI"
        $targets = New-Object System.Collections.Generic.List[string]
        foreach ($nm in '30HX', '40HX') {
            $p = Join-Path $efiRoot $nm
            if (Test-Path -LiteralPath $p) { $targets.Add($p) }
        }
        foreach ($d in @(Get-ChildItem -LiteralPath $efiRoot -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Name -match '(?i)^(CMP30HX.*|CMP40HX.*|30HXG3TEST|30HXG3|CMPUNLOCKER|40HXUNLOCK.*|40HX-DIAG|30HX.*Unlock.*)$') {
                if (-not $targets.Contains($d.FullName)) { $targets.Add($d.FullName) }
            }
        }
        if ($targets.Count -eq 0) { Say '[i] ESP 上没有旧版/其它工具残留目录' }
        foreach ($src in $targets) {
            $rel = $src.Substring(3)  # strip "X:\"
            $dst = Join-Path $backup ('esp\' + $rel)
            try {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
                Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force -ErrorAction Stop
                Remove-Item -LiteralPath $src -Recurse -Force -ErrorAction Stop
                Say ("[+] 已备份并移除 ESP 目录 {0}" -f $rel)
                $script:removedEsp++
            } catch { Say ('[!] 移除 ESP 目录失败: ' + $rel + ' : ' + $_.Exception.Message); $errors++ }
        }
    } finally {
        if ($mountedByUs) { & mountvol.exe "${letter}:" /D 2>$null | Out-Null }
    }
} else {
    Say '[!] 没有找到可用的 ESP 盘符：ESP 残留未清理（可在 WinRE 手动删除 \EFI\30HX、\EFI\40HX 及其它 \EFI\CMP* 目录）'
    $errors++
}

# 5. Known third-party ProgramData folders: move to backup.
Say ''
Say '[5/6] 备份并移走其它解锁工具的 ProgramData 目录...'
try {
    $exclude = ''
    try { $exclude = (Resolve-Path -LiteralPath $InstallDir -ErrorAction Stop).Path.TrimEnd('\') } catch { }
    $pdPat = '(?i)^(CMP30HXUnlocker|CMP40HXUnlocker|CMP30HXUnlockerManager|CMP30HXmodtoGEN2|CMP30HX-AIO|CMP30HX.*Unlock.*|Asus_CMP30HX.*|CMP30HXUnlockTool.*)$'
    $dirs = @(Get-ChildItem -LiteralPath 'C:\ProgramData' -Directory -ErrorAction SilentlyContinue | Where-Object {
            ($_.FullName -ne $exclude) -and ($_.Name -match $pdPat)
        })
    if ($dirs.Count -eq 0) { Say '[i] 没有发现其它解锁工具的 ProgramData 目录' }
    foreach ($d in $dirs) {
        $dst = Join-Path $backup ('programdata\' + $d.Name)
        try {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
            Move-Item -LiteralPath $d.FullName -Destination $dst -Force -ErrorAction Stop
            Say ("[+] 已移走其它工具目录 {0} -> {1}" -f $d.FullName, $dst)
            $script:removedDirs++
        } catch { Say ('[!] 移走目录失败: ' + $d.FullName + ' : ' + $_.Exception.Message); $errors++ }
    }
} catch { Say ('[!] 清理 ProgramData 目录失败: ' + $_.Exception.Message); $errors++ }

# 6. Leftover Gen2 lock / stale registry values.
Say ''
Say '[6/6] 检查旧 Gen2 残留的 RMPcieLinkSpeed...'
$classRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
Get-ChildItem $classRoot -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.PSChildName -match '^\d{4}$') {
        $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
        if ($p -and (($p.MatchingDeviceId -match '(?i)VEN_10DE&DEV_2189') -or ($p.DriverDesc -match '30HX|2189'))) {
            $val = (Get-ItemProperty -Path $_.PSPath -Name 'RMPcieLinkSpeed' -ErrorAction SilentlyContinue).RMPcieLinkSpeed
            if ($null -ne $val) {
                if (([int64]$val -band 0xFFFFFFFF) -eq 2147483657) {
                    Set-ItemProperty -Path $_.PSPath -Name 'RMPcieLinkSpeed' -Value 5 -Type DWord -ErrorAction SilentlyContinue
                    Say ("[+] {0}: RMPcieLinkSpeed 0x80000009 -> 5（旧 Gen2 锁速）" -f $_.PSChildName)
                    $script:fixedReg++
                } else {
                    Say ("[i] {0}: RMPcieLinkSpeed = {1}（保留）" -f $_.PSChildName, $val)
                }
            } else {
                Say ("[i] {0}: RMPcieLinkSpeed 不存在（正常）" -f $_.PSChildName)
            }
        }
    }
}

Say ''
Say '================================================================'
Say (" 清理完成：任务 {0} 个、固件启动项 {1} 个、ESP 目录 {2} 个、ProgramData 目录 {3} 个、注册表 {4} 处" -f $script:removedTasks, $script:removedBoot, $script:removedEsp, $script:removedDirs, $script:fixedReg)
Say (" 备份: {0}" -f $backup)
Say ' 保留: C:\ProgramData\cmp-display\vbios.rom、自签证书、工具缓存'
if ($errors -eq 0) {
    Say ' 现在可以重新运行 CMP30HX-Setup.exe（30HX 解锁工具）全新安装。'
    exit 0
} else {
    Say (" 有 {0} 项需要人工确认（见上面 [!] 行）。" -f $errors)
    exit 1
}
