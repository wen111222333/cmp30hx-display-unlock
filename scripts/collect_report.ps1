<#
.SYNOPSIS
CMP 30HX 显示解锁：只读诊断报告（collect_report.ps1）

.DESCRIPTION
收集排查“安装成功但重启后 DP 不亮 / Gen3 没生效 / 任务异常”所需的全部信息：
系统与启动模式、Secure Boot、显卡与驱动、GPU 注册表 profile、VBIOS 覆盖、
ESP 上的 EFI / TPC.CFG / EFI 日志、bcdedit 启动项、计划任务、gen3-set.log 等日志，
最后自动跑一次 verify_display.ps1。

只读：不修改注册表/任务/启动项/EFI 文件；ESP 只是临时挂载读取，结束后立即卸载。
报告保存在 C:\ProgramData\cmp-display\work\report-*.txt，并复制一份到桌面
（CMP30HX-诊断报告-*.txt）。把报告内容（或文件）贴到 issue 即可。

用法：
  powershell -ExecutionPolicy Bypass -File scripts\collect_report.ps1
  或双击仓库根目录的 Collect-Report.cmd
#>
param(
    [string]$OutFile = ''
)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

# ---------- self elevation ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $env:CMP30HX_REPORT_ELEVATED) {
    try {
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
        if ($OutFile) { $argList += @('-OutFile', ('"' + $OutFile + '"')) }
        $env:CMP30HX_REPORT_ELEVATED = '1'
        $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -PassThru -Wait
        exit $p.ExitCode
    } catch {
        Write-Host '需要管理员权限：请右键“以管理员身份运行” Collect-Report.cmd（或管理员 PowerShell）。'
        Read-Host '按回车退出'
        exit 1
    }
}

$script:L = New-Object System.Collections.Generic.List[string]
function W([string]$s = '') { $script:L.Add($s) }
function Sec([string]$t) { W ''; W ('=' * 64); W ('== ' + $t); W ('=' * 64) }
function Try-W([scriptblock]$sb) { try { & $sb } catch { W ('ERR: ' + $_.Exception.Message) } }
function RunExe([string]$exe, [string[]]$exeArgs, [int]$maxLines = 0) {
    try {
        $o = & $exe @exeArgs 2>&1 | Out-String
        $o = $o.TrimEnd()
        if ($o.Length -eq 0) { return '(no output)' }
        if ($maxLines -gt 0) {
            $ls = $o -split "`r?`n"
            if ($ls.Count -gt $maxLines) { $o = (($ls | Select-Object -Last $maxLines) -join "`r`n") + "`r`n...(only last $maxLines lines shown)" }
        }
        return $o
    } catch { return ('ERR: ' + $_.Exception.Message) }
}
function FileInfoLine([string]$path) {
    if (Test-Path -LiteralPath $path) {
        $f = Get-Item -LiteralPath $path
        $h = ''
        try { $h = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower() } catch { }
        return ("{0}  len={1}  mtime={2}  sha256={3}" -f $path, $f.Length, $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), $h)
    }
    return ("{0}  (missing)" -f $path)
}

$os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
$lastBoot = if ($os) { $os.LastBootUpTime } else { (Get-Date).AddHours(-1) }

# ============================================================
Sec '1. 系统 / 启动模式 / Secure Boot'
W ("报告时间: " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
if ($os) {
    W ("OS: {0}  version {1}  build {2}" -f $os.Caption, $os.Version, $os.BuildNumber)
    W ("上次开机时间 (LastBootUpTime): " + $lastBoot.ToString('yyyy-MM-dd HH:mm:ss'))
}
$bcdExe = Join-Path $env:SystemRoot 'System32\bcdedit.exe'
$bcdCur = RunExe $bcdExe @('/enum', '{current}')
if ($bcdCur -match 'winload\.efi') { W '启动方式: UEFI (bcdedit path = \Windows\system32\winload.efi)' }
elseif ($bcdCur -match 'winload\.exe') { W '启动方式: Legacy/BIOS (bcdedit path = \Windows\system32\winload.exe) —— 解锁 EFI 只能在 UEFI 模式下运行！' }
else { W '启动方式: 未知（下面看 SecureBoot / bcdedit 输出）' }
$fwv = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name PEFirmwareType -ErrorAction SilentlyContinue).PEFirmwareType
if ($null -ne $fwv) { W ("PEFirmwareType: $fwv  (2=UEFI, 1=Legacy/BIOS)") }
Try-W { $sb = Confirm-SecureBootUEFI -ErrorAction Stop; W ("SecureBoot: $sb  (True=开启，会拦截未签名 EFI；False=关闭)") }
W "--- powercfg /a"
W (RunExe "$env:SystemRoot\System32\powercfg.exe" @('/a'))

# ============================================================
Sec '2. 显卡与驱动'
Try-W {
    $gpus = @(Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue)
    foreach ($g in $gpus) {
        W ("Display PnP: {0} | {1} | Status={2} Problem={3}" -f $g.FriendlyName, $g.InstanceId, $g.Status, $g.ProblemCode)
    }
    if ($gpus.Count -eq 0) { W 'Display PnP: (none)' }
}
Try-W { Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { W ("VideoController: {0} | driver {1} | status {2}" -f $_.Name, $_.DriverVersion, $_.Status) } }
$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (Test-Path -LiteralPath $smi) {
    W '--- nvidia-smi --query-gpu=name,driver_version,vbios_version,display_attached,display_active,pstate --format=csv'
    W (RunExe $smi @('--query-gpu=name,driver_version,vbios_version,display_attached,display_active,pstate', '--format=csv,noheader'))
    W '--- nvidia-smi (full; 注意 PCIe Generation Current 在这张卡上是误导显示)'
    $script:SmiText = RunExe $smi @()
    W $script:SmiText
    W '--- nvidia-smi -q 关键字段（GSP Firmware Version 应为 N/A，Display Active 应为 Enabled）'
    $q = RunExe $smi @('-q')
    $script:SmiText = $script:SmiText + "`r`n" + $q
    $sel = @($q -split "`r?`n" | Where-Object { $_ -match 'GSP Firmware Version|Display Active|Display Attached|Product Name|Driver Version|VBIOS Version|CUDA Version|Link Width|Link Gen|PCIe Generation' } | Select-Object -First 24)
    W (($sel -join "`r`n"))
} else { W 'nvidia-smi.exe not found' }

# ============================================================
Sec '3. 注册表 profile（GPU 显示类键）'
$classBase = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
$profileNames = @('AdapterType','EnableMsHybrid','EnableGpuFirmware','RmDisableGspLoad','RMDisableDispNotifyCfgCmd','RMEnableIMP','RmDisableDisplayMux','RMPcieLinkSpeed',
    'RMDisableOptimalPowerForPadlinkPll','RMDisableDispClkDisablement','RmDispLowPowerFeatures','RmDispInitLatencyDispclkOptimization','RmDisableHdcp22','RmDpuHdcpOffload','RMHdcpOffload',
    'RMI2cValidatedPortMask','RMI2cRevalidateDdcPortWAR')
$staleNames = @('DevicesConnected','RmDisableGsp','RmDisableDisplay','EdidLock')
$dangerNames = @('RmDisableSec2','RMDisableAcr','RmAllowPrivSecDisabled','RmDisableFsp','RmDisableGsp')
Try-W {
    $subs = @(Get-ChildItem -Path $classBase -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' })
    $found = $false
    foreach ($k in $subs) {
        $p = Get-ItemProperty -Path $k.PSPath -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        $match = ($p.MatchingDeviceId -match 'VEN_10DE&DEV_2189') -or ($p.DriverDesc -match 'CMP.*30HX|30HX|2189')
        if (-not $match) { continue }
        $found = $true
        W ("Key: " + $k.PSChildName + "  DriverDesc=" + $p.DriverDesc + "  MatchingDeviceId=" + $p.MatchingDeviceId)
        $vb = $p.vbios
        if ($vb -is [byte[]]) {
            $sha = [BitConverter]::ToString((New-Object Security.Cryptography.SHA256Managed).ComputeHash($vb)).Replace('-', '').ToLower()
            W ("  vbios (REG_BINARY): len={0}  sha256={1}" -f $vb.Length, $sha)
        } else { W ("  vbios (REG_BINARY): (none)  [期望 len=327168 sha256=8e958d28... 当 VBIOS 为 90.16.58.00.21 时]") }
        foreach ($n in $profileNames) {
            $v = $p.$n
            if ($null -eq $v) { W ("  {0,-44} = (none)" -f $n) } else { W ("  {0,-44} = {1}" -f $n, $v) }
        }
        W ("  stale keys still present: " + (@($staleNames | Where-Object { $null -ne $p.$_ }) -join ', '))
        $danger = @($dangerNames | Where-Object { $null -ne $p.$_ })
        if ($danger.Count -gt 0) { $script:DangerFound = $true; W ("  [高危键存在!] " + ($danger -join ', ')) } else { W '  dangerous keys (RmDisableSec2/RMDisableAcr/RmAllowPrivSecDisabled/RmDisableFsp/RmDisableGsp): (none)' }
    }
    if (-not $found) { W '没有找到 VEN_10DE&DEV_2189 的显示类键（驱动没装好，或设备不在线）' }
}

# ============================================================
Sec '4. 已安装文件 / EFI 分区内容'
W '--- 本机 ProgramData 文件'
foreach ($f in 'C:\ProgramData\cmp-display\30hx-display-override-final.rom', 'C:\ProgramData\cmp-display\30hx-display-override-build.rom', 'C:\ProgramData\cmp-display\vbios.rom',
               'C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe', 'C:\ProgramData\cmp-display\display_autostart.ps1', 'C:\ProgramData\cmp-display\verify_display.ps1', 'C:\ProgramData\cmp-display\python-path.txt') {
    W (FileInfoLine $f)
}

# ESP: reuse an existing ESP mount if visible, otherwise mount temporarily with mountvol and release it afterwards.
$espLetter = $null; $mountedByUs = $false
foreach ($d in 'Q','R','S','T','W','V','U') {
    if ((Test-Path -LiteralPath "${d}:\EFI\30HX") -or (Test-Path -LiteralPath "${d}:\EFI\40HX") -or (Test-Path -LiteralPath "${d}:\EFI\Microsoft\Boot\bootmgfw.efi")) { $espLetter = $d; break }
}
if (-not $espLetter) {
    foreach ($d in 'W','V','U','T','S','R','Q') {
        if (Test-Path -LiteralPath "${d}:\") { continue }
        & mountvol.exe "${d}:" /S 2>$null | Out-Null
        Start-Sleep -Milliseconds 500
        if (Test-Path -LiteralPath "${d}:\EFI") { $espLetter = $d; $mountedByUs = $true; break }
        if (Test-Path -LiteralPath "${d}:\") { & mountvol.exe "${d}:" /D 2>$null | Out-Null }
    }
}
W ''
if ($espLetter) {
    $e = "${espLetter}:"
    W ("--- ESP 内容 (盘符 {0}{1})" -f $e, $(if ($mountedByUs) { '，本次临时挂载' } else { '' }))
    W (FileInfoLine "$e\EFI\30HX\BOOTX64.EFI")
    W (FileInfoLine "$e\EFI\30HX\VBIOSDUMP.EFI")
    W (FileInfoLine "$e\EFI\40HX\TPC.CFG")
    if (Test-Path -LiteralPath "$e\EFI\40HX\TPC.CFG") { W ("  TPC.CFG content: " + ((Get-Content -LiteralPath "$e\EFI\40HX\TPC.CFG" -Raw -ErrorAction SilentlyContinue) + '').Trim()) }
    W '--- \EFI\30HX 文件列表'
    Try-W { if (Test-Path -LiteralPath "$e\EFI\30HX") { Get-ChildItem -LiteralPath "$e\EFI\30HX" -Force | ForEach-Object { W ("  {0}  {1}  {2}" -f $_.Length, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), $_.Name) } } else { W '  (missing)' } }
    W '--- \EFI\40HX\LOGS 文件列表（L*.LOG；最后一行日志的时间应 >= 本次开机时间）'
    $newest = $null
    Try-W {
        if (Test-Path -LiteralPath "$e\EFI\40HX\LOGS") {
            $logs = @(Get-ChildItem -LiteralPath "$e\EFI\40HX\LOGS" -Filter 'L*.LOG' -Force -ErrorAction SilentlyContinue | Sort-Object Name)
            W ("  count=" + $logs.Count)
            $logs | Select-Object -Last 12 | ForEach-Object { W ("  {0}  len={1}  mtime={2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) }
            if ($logs.Count -gt 0) { $newest = $logs[-1]; $script:NewestEspLogTime = $newest.LastWriteTime }
        } else { W '  (目录不存在：EFI 从未在本机运行过，或 ESP 不对)' }
    }
    W ''
    if ($newest) {
        W ("--- 最新 EFI 日志 " + $newest.Name + " 的前 30 行")
        Try-W { Get-Content -LiteralPath $newest.FullName -TotalCount 30 -ErrorAction SilentlyContinue | ForEach-Object { W ("  " + $_) } }
        $txt = ''
        Try-W { $txt = Get-Content -LiteralPath $newest.FullName -Raw -ErrorAction SilentlyContinue }
        W ("  [检查] 含 HANDOFF_READY=" + [bool]($txt -match 'HANDOFF_READY') + "  HANDOFF_OUT=" + [bool]($txt -match 'HANDOFF_OUT') + "  FLR=off=" + [bool]($txt -match 'FLR=off') + "  TPC=" + [bool]($txt -match 'CMPUNLOCKER-TPC'))
    }
    if ($mountedByUs) {
        & mountvol.exe "$e" /D 2>$null | Out-Null
        W ("(已卸载临时挂载的 {0})" -f $e)
    }
} else { W 'ESP 挂载失败（mountvol /S 不可用，或安全软件拦截）' }

# ============================================================
Sec '5. 启动项（bcdedit）'
$bcd = Join-Path $env:SystemRoot 'System32\bcdedit.exe'
W '--- bcdedit /enum {fwbootmgr}'
W (RunExe $bcd @('/enum', '{fwbootmgr}'))
W '--- bcdedit /enum firmware （找 description 为 CMP30HX NOFLR Display / CMP30HX ... 的项）'
W (RunExe $bcd @('/enum', 'firmware'))
W '--- bcdedit /enum {bootmgr}'
W (RunExe $bcd @('/enum', '{bootmgr}'))

# ============================================================
Sec '6. 计划任务'
$ourTasks = @('CMP30HX-DisplayBootNext', 'CMP30HX-Gen3Speed', 'CMP30HX-MaxPerf', 'CMP30HX-DumpResume')
foreach ($tn in $ourTasks) {
    Try-W {
        $t = Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue
        if ($t) {
            $i = Get-ScheduledTaskInfo -TaskName $tn -ErrorAction SilentlyContinue
            $acts = @($t.Actions | ForEach-Object { ($_.Execute + ' ' + $_.Arguments).Trim() }) -join ' ; '
            W ("{0}: State={1} LastRun={2} LastResult=0x{3:X} NextRun={4}" -f $tn, $t.State, $i.LastRunTime, [int64]$i.LastTaskResult, $i.NextRunTime)
            W ("   actions: " + $acts.Substring(0, [Math]::Min(240, $acts.Length)))
            W ("   triggers: " + (@($t.Triggers | ForEach-Object { $_.CimClass.CimClassName }) -join ', '))
        } else { W ("{0}: (not registered)" -f $tn) }
    }
}
W '--- 其它可能冲突的解锁/链路/显示相关任务（非本仓库的，如 Gen2、rommel、CMP30HXUnlocker 等）'
Try-W {
    $pat = 'PCIe|Gen2|Gen3|Unlock|40HX|30HX|CMP|MaxPerf|AutoHeal|Guard|rommel'
    $others = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -match $pat -and $ourTasks -notcontains $_.TaskName })
    if ($others.Count -eq 0) { W '  (none)' }
    foreach ($t in ($others | Select-Object -First 25)) {
        $acts = @($t.Actions | ForEach-Object { ($_.Execute + ' ' + $_.Arguments).Trim() }) -join ' ; '
        W ("  {0} [{1}] {2}" -f $t.TaskName, $t.State, $acts.Substring(0, [Math]::Min(160, $acts.Length)))
    }
}

# ============================================================
Sec '7. 日志'
W '--- C:\ProgramData\cmp-display\gen3-set.log (最后 30 行)'
if (Test-Path -LiteralPath 'C:\ProgramData\cmp-display\gen3-set.log') { W (Get-Content -LiteralPath 'C:\ProgramData\cmp-display\gen3-set.log' -Tail 30 -ErrorAction SilentlyContinue | Out-String) } else { W '(missing)' }
W '--- C:\ProgramData\cmp-display\display-autostart.log (最后 15 行)'
if (Test-Path -LiteralPath 'C:\ProgramData\cmp-display\display-autostart.log') { W (Get-Content -LiteralPath 'C:\ProgramData\cmp-display\display-autostart.log' -Tail 15 -ErrorAction SilentlyContinue | Out-String) } else { W '(missing)' }
W '--- C:\ProgramData\cmp-display\verify-last.txt'
if (Test-Path -LiteralPath 'C:\ProgramData\cmp-display\verify-last.txt') { W (Get-Content -LiteralPath 'C:\ProgramData\cmp-display\verify-last.txt' -ErrorAction SilentlyContinue | Out-String) } else { W '(missing)' }
W '--- 最新安装日志 setup-gui-*.log (最后 25 行)'
Try-W {
    $g = @(Get-ChildItem -LiteralPath 'C:\ProgramData\cmp-display\work' -Filter 'setup-gui-*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime)
    if ($g.Count -gt 0) { W ("file: " + $g[-1].Name + "  mtime=" + $g[-1].LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')); W (Get-Content -LiteralPath $g[-1].FullName -Tail 25 -ErrorAction SilentlyContinue | Out-String) } else { W '(none)' }
}

# ============================================================
Sec '8. 自检 verify_display.ps1（会跑一次 CUDA 带宽测试，约几秒）'
$verify = 'C:\ProgramData\cmp-display\verify_display.ps1'
if (-not (Test-Path -LiteralPath $verify)) { $verify = Join-Path $PSScriptRoot 'verify_display.ps1' }
if (Test-Path -LiteralPath $verify) {
    Try-W {
        $vo = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $verify 2>&1 | Out-String
        W $vo.TrimEnd()
        W ("verify exit=" + $LASTEXITCODE + "  (0=PASS, 2=FAIL)")
    }
} else { W '未找到 verify_display.ps1' }

# ============================================================
Sec '9. 自动判读（仅供参考，最终以日志为准）'
Try-W {
    # Secure Boot
    try { $sb2 = Confirm-SecureBootUEFI -ErrorAction Stop; if ($sb2) { W '· Secure Boot = 开启：未签名的 BOOTX64.EFI 会被固件拦截，请先在 BIOS 关闭 Secure Boot 或自签 EFI。' } else { W '· Secure Boot = 关闭（正常）。' } } catch { W '· Secure Boot 状态读取失败（可能是 Legacy 启动）。' }
    # EFI log vs boot time
    $lastLogTime = $null
    if ($script:NewestEspLogTime) { $lastLogTime = $script:NewestEspLogTime }
    if (-not $lastLogTime) { W '· 没有读到 EFI 日志时间：见第 4 节（如果 ESP 日志目录不存在，说明显示 EFI 从未运行，或 ESP 挂载的不是系统 ESP）。' }
    else {
        W ("· 最新 EFI 日志时间 = " + $lastLogTime.ToString('yyyy-MM-dd HH:mm:ss') + "；本次开机时间 = " + $lastBoot.ToString('yyyy-MM-dd HH:mm:ss'))
        if ($lastLogTime -lt $lastBoot.AddMinutes(-3)) { W '  => 最新 EFI 日志早于本次开机：本次开机显示 EFI 没有运行（BootNext 没被执行 / Secure Boot 拦截 / 启动项被改）。' }
        else { W '  => 本次开机有 EFI 日志：EFI 运行过，请看第 4 节日志末尾是否有 HANDOFF_READY / HANDOFF_OUT 以及是否报错。' }
    }
    # GSP
    if ($script:SmiText) {
        $m = [regex]::Match($script:SmiText, 'GSP Firmware Version\s*:\s*(\S+)')
        if ($m.Success) { if ($m.Groups[1].Value -match 'N/A') { W '· GSP Firmware Version = N/A（CPU-RM legacy 模式，符合解锁要求）。' } else { W ("· GSP Firmware Version = " + $m.Groups[1].Value + "：驱动启用了 GSP，显示解锁需要 CPU-RM legacy（EnableGpuFirmware=0 + RmDisableGspLoad=1）。") } }
        $m2 = [regex]::Match($script:SmiText, 'Display Active\s*:\s*(\S+)')
        if ($m2.Success) { W ("· nvidia-smi Display Active = " + $m2.Groups[1].Value) }
    }
    if ($script:DangerFound) { W '· 检测到高危注册表键（见第 3 节）：请立即移除，否则可能蓝屏循环。' } else { W '· 未发现 RmDisableSec2/RMDisableAcr/RmAllowPrivSecDisabled/RmDisableFsp/RmDisableGsp 等高风险键。' }
} catch { W ('自动判读异常: ' + $_.Exception.Message) }
W ''
W '（报告结束）'

# ============================================================
# write report (redact current user name)
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$workDir = 'C:\ProgramData\cmp-display\work'
try { New-Item -ItemType Directory -Force -Path $workDir | Out-Null } catch { }
$outPath = if ($OutFile) { $OutFile } else { Join-Path $workDir ("report-$stamp.txt") }
$text = ($script:L -join "`r`n")
$user = $env:USERNAME
if ($user -and $user.Length -ge 3) { $text = $text -replace [regex]::Escape($user), '%USER%' }
try { [IO.File]::WriteAllText($outPath, $text, (New-Object System.Text.UTF8Encoding($true))) } catch { Write-Host ("写报告失败: " + $_.Exception.Message) }

$desktop = [Environment]::GetFolderPath('Desktop')
$deskPath = Join-Path $desktop ("CMP30HX-诊断报告-$stamp.txt")
try { Copy-Item -LiteralPath $outPath -Destination $deskPath -Force } catch { $deskPath = '(复制到桌面失败)' }

Write-Host ''
Write-Host '==============================================================' -ForegroundColor Green
Write-Host '  诊断报告已生成（只读采集，没有修改任何设置）'
Write-Host ("  桌面: " + $deskPath)
Write-Host ("  备份: " + $outPath)
Write-Host '  请把桌面上的 CMP30HX-诊断报告-*.txt 发出来（或贴内容）。'
Write-Host '==============================================================' -ForegroundColor Green
exit 0
