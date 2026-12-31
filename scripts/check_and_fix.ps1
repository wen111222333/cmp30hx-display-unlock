<#
.SYNOPSIS
CMP 30HX 显示解锁：检查与修复（check_and_fix.ps1）

.DESCRIPTION
面向「装好了但重启后 DP 不亮 / PCIe 没到 Gen3 / 卸载提示异常」的一键检查 + 修复。
先检查，再把能在 Windows 内安全修的项目修掉（每项都会写日志）：

  修复类：
  - 释放残留/多余的 ESP 盘符（Q:/R:/S:/T: 等指向 EFI 系统分区的盘符）
  - 补写缺失的 \EFI\40HX\TPC.CFG（默认 =0 原厂 22 SM）
  - 补写/纠正 GPU 注册表 profile（DisplayConfig 键 + vbios 覆盖，并清掉残留旧键/高危键）
  - 重新注册/启用 CMP30HX-DisplayBootNext、CMP30HX-Gen3Speed 计划任务
  - 禁用冲突的第三方任务（Gen2 AIO、rommel、CMP30HXUnlocker、AutoHeal 等）
  - 重新执行 display_bootnext_arm.py，重新布防下一次 BootNext
  - 立刻调用 CMP30HX-Gen3Set.exe --gen 3 尝试把链路拉到 Gen3
  - 最后自动跑一次只读诊断报告（collect_report.ps1），桌面生成 CMP30HX-诊断报告-*.txt

  只能人工处理的（会明确列出）：
  - 主板固件不执行 BootNext（需要在启动菜单手动选 CMP30HX NOFLR Display，或在 BIOS 把该启动项置顶）
  - Secure Boot 开启（未签名 EFI 会被拦；需在 BIOS 关闭）
  - Legacy/CSM 启动模式（需改纯 UEFI）
  - EFI 文件/安装文件缺失（需重跑 CMP30HX-Setup.exe）

不会刷写 SPI/熔丝，不会改 BootOrder，不会动驱动文件。
用法：双击仓库根目录 Check-And-Fix.cmd，或管理员 PowerShell：
  powershell -ExecutionPolicy Bypass -File scripts\check_and_fix.ps1
  -NoReport  不自动生成诊断报告
#>
param(
    [switch]$NoReport
)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$InstallDir = 'C:\ProgramData\cmp-display'

# ---------- self elevation ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
        if ($NoReport) { $argList += '-NoReport' }
        $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -PassThru -Wait
        exit $p.ExitCode
    } catch {
        Write-Host '需要管理员权限：请右键「以管理员身份运行」 Check-And-Fix.cmd（或管理员 PowerShell）。'
        Read-Host '按回车退出'
        exit 1
    }
}

$script:L = New-Object System.Collections.Generic.List[string]
$script:Fixed = New-Object System.Collections.Generic.List[string]
$script:Manual = New-Object System.Collections.Generic.List[string]
$script:Notes = New-Object System.Collections.Generic.List[string]
function Say([string]$s = '', [string]$color = '') {
    $script:L.Add($s)
    if ($color) { Write-Host $s -ForegroundColor $color } else { Write-Host $s }
}
function Fixed([string]$s) { $script:Fixed.Add($s); Say ("  [已修复] " + $s) 'Green' }
function Manual([string]$s) { $script:Manual.Add($s); Say ("  [需人工] " + $s) 'Yellow' }
function Info([string]$s) { Say ("  " + $s) }
function Sec([string]$t) { Say ''; Say ('=' * 64) 'Cyan'; Say ('== ' + $t) 'Cyan'; Say ('=' * 64) 'Cyan' }

$os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
$lastBoot = if ($os) { $os.LastBootUpTime } else { (Get-Date).AddHours(-1) }
$bcd = Join-Path $env:SystemRoot 'System32\bcdedit.exe'
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'

Say ("CMP 30HX 检查与修复  " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Info ("上次开机: " + $lastBoot.ToString('yyyy-MM-dd HH:mm:ss'))

# ============================================================
Sec '1. 启动模式 / Secure Boot'
$cur = ''
try { $cur = (& $bcd /enum '{current}' 2>&1 | Out-String) } catch { }
if ($cur -match 'winload\.efi') { Info '启动方式: UEFI（正常）' }
elseif ($cur -match 'winload\.exe') { Manual '当前是 Legacy/BIOS 启动：解锁 EFI 只能在 UEFI 模式下运行，请进 BIOS 关闭 CSM、改纯 UEFI 启动后重装。' }
else { Info '启动方式: 未能判断（请看报告里的 bcdedit 输出）' }
try {
    $sb = Confirm-SecureBootUEFI -ErrorAction Stop
    if ($sb) { Manual 'Secure Boot = 开启：未签名的显示 EFI 会被固件拦截。请进 BIOS 关闭 Secure Boot 后重启（或自行签名 EFI）。' }
    else { Info 'Secure Boot = 关闭（正常）' }
} catch { Info 'Secure Boot 状态读取失败（通常表示 Legacy 启动或不支持该命令）' }

# ============================================================
Sec '2. ESP 盘符 / EFI 文件 / TPC.CFG / EFI 日志'

function Get-EspPartition {
    Get-Partition -ErrorAction SilentlyContinue |
        Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' } | Select-Object -First 1
}

# release leftover drive letters that point at the ESP (Q:/R:/S:/T:/W:/V:/U:)
$esp = Get-EspPartition
if ($esp) {
    foreach ($dl in 'Q', 'R', 'S', 'T', 'W', 'V', 'U') {
        $p = Get-Partition -DriveLetter $dl -ErrorAction SilentlyContinue
        if ($p -and $p.DiskNumber -eq $esp.DiskNumber -and $p.PartitionNumber -eq $esp.PartitionNumber) {
            try {
                Remove-PartitionAccessPath -InputObject $p -AccessPath "${dl}:\" -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 200
                if (-not (Test-Path -LiteralPath "${dl}:\")) { Fixed ("释放残留的 ESP 盘符 " + $dl + ":") }
            } catch { }
        }
    }
}

$espLetter = $null; $mountedByUs = $false
if ($esp) {
    $p = Get-Partition -DriveLetter 'Q' -ErrorAction SilentlyContinue
    foreach ($dl in 'Q', 'R', 'S', 'T', 'W', 'V', 'U') {
        $p = Get-Partition -DriveLetter $dl -ErrorAction SilentlyContinue
        if ($p -and $p.DiskNumber -eq $esp.DiskNumber -and $p.PartitionNumber -eq $esp.PartitionNumber) { $espLetter = $dl; break }
    }
}
if (-not $espLetter) {
    foreach ($dl in 'W', 'V', 'U', 'T', 'S', 'R', 'Q') {
        if (Test-Path -LiteralPath "${dl}:\") { continue }
        & mountvol.exe "${dl}:" /S 2>$null | Out-Null
        Start-Sleep -Milliseconds 500
        if (Test-Path -LiteralPath "${dl}:\EFI") { $espLetter = $dl; $mountedByUs = $true; break }
        if (Test-Path -LiteralPath "${dl}:\") { & mountvol.exe "${dl}:" /D 2>$null | Out-Null }
    }
}

$efiOk = $false
$efiLogRanThisBoot = $false
try {
    if (-not $espLetter) {
        Manual 'ESP（EFI 系统分区）挂载失败：可能被安全软件拦截；请在杀软里放行后重试。'
    } else {
        $e = "${espLetter}:"
        $efi = "$e\EFI\30HX\BOOTX64.EFI"
        if (Test-Path -LiteralPath $efi) {
            $fi = Get-Item -LiteralPath $efi
            Info ("ESP EFI: {0} len={1} mtime={2}" -f $efi, $fi.Length, $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))
            if ($fi.Length -lt 100000) { Manual 'ESP 上的 BOOTX64.EFI 大小异常（可能损坏），请重跑 CMP30HX-Setup.exe 安装。' } else { $efiOk = $true }
        } else {
            Manual 'ESP 上没有 \EFI\30HX\BOOTX64.EFI：显示 EFI 没装好/被删了，请重跑 CMP30HX-Setup.exe 安装。'
        }
        # TPC.CFG
        $tpcDir = "$e\EFI\40HX"
        $tpc = Join-Path $tpcDir 'TPC.CFG'
        $tpcTxt = ''
        if (Test-Path -LiteralPath $tpc) { $tpcTxt = ((Get-Content -LiteralPath $tpc -Raw -ErrorAction SilentlyContinue) + '').Trim() }
        if ($tpcTxt -eq 'CMP30HX_TPC_UNLOCK_V1=1' -or $tpcTxt -eq 'CMP30HX_TPC_UNLOCK_V1=0') {
            Info ("TPC.CFG = " + $tpcTxt)
        } else {
            try {
                New-Item -ItemType Directory -Force -Path $tpcDir | Out-Null
                [IO.File]::WriteAllText($tpc, "CMP30HX_TPC_UNLOCK_V1=0`n", [Text.Encoding]::ASCII)
                Fixed '补写 \EFI\40HX\TPC.CFG = 0（原厂 22 SM；要开核请重跑安装器并勾选开核）'
            } catch { Manual ('TPC.CFG 写入失败: ' + $_.Exception.Message) }
        }
        # EFI logs vs this boot
        $logsDir = "$e\EFI\40HX\LOGS"
        $newest = $null
        if (Test-Path -LiteralPath $logsDir) {
            $logs = @(Get-ChildItem -LiteralPath $logsDir -Filter 'L*.LOG' -Force -ErrorAction SilentlyContinue | Sort-Object Name)
            if ($logs.Count -gt 0) { $newest = $logs[-1] }
        }
        if (-not $newest) {
            Manual 'ESP 上没有 EFI 日志（\EFI\40HX\LOGS 为空）：显示 EFI 从未运行过。多半是主板不执行 BootNext 或 Secure Boot 拦截；请重启按启动菜单键手动选 「CMP30HX NOFLR Display」 验证（见第 6 节重新布防 BootNext）。'
        } else {
            Info ("最新 EFI 日志: {0}  mtime={1}" -f $newest.Name, $newest.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))
            $txt = ''
            try { $txt = Get-Content -LiteralPath $newest.FullName -Raw -ErrorAction SilentlyContinue } catch { }
            if ($newest.LastWriteTime -ge $lastBoot.AddMinutes(-3)) {
                $efiLogRanThisBoot = $true
                Info '本次开机 EFI 有运行。'
                if ($txt -and ($txt -notmatch 'HANDOFF_READY')) { Manual '本次 EFI 日志里没有 HANDOFF_READY：EFI 运行了但交接失败（请看诊断报告第 4 节日志末尾）。' }
            } else {
                Manual ("最新 EFI 日志早于本次开机（{0}）：本次开机显示 EFI 没有运行。最可能是主板固件不执行 BootNext（X99 等老主板常见）或 Secure Boot 拦截。Windows 内能做的只有重新布防 BootNext（见下）；若重启后日志仍不更新，请在启动菜单手动选 「CMP30HX NOFLR Display」 验证。" -f $newest.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))
            }
        }
    }
} finally {
    if ($mountedByUs -and $espLetter) { & mountvol.exe "${espLetter}:" /D 2>$null | Out-Null }
}

# ============================================================
Sec '3. GPU 注册表 profile / vbios 覆盖'
$classBase = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
$expected = [ordered]@{
    AdapterType = 1; EnableMsHybrid = 0; EnableGpuFirmware = 0; RmDisableGspLoad = 1
    RmDpuHdcpOffload = 0; RmDisableHdcp22 = 1; RMHdcpOffload = 0; RMDisableDispNotifyCfgCmd = 1
    RMEnableIMP = 0; RmDisableDisplayMux = 17; RMDisableOptimalPowerForPadlinkPll = 1
    RMDisableDispClkDisablement = 1; RmDispLowPowerFeatures = 0
    RmDispInitLatencyDispclkOptimization = 0; RMI2cValidatedPortMask = 0x3ff
    RMI2cRevalidateDdcPortWAR = 1; RMPcieLinkSpeed = 5
}
$staleKeys = @('DevicesConnected', 'RmDisableGsp', 'RmDisableDisplay', 'EdidLock')
$dangerKeys = @('RmDisableSec2', 'RMDisableAcr', 'RmAllowPrivSecDisabled', 'RmDisableFsp', 'RmDisableGsp')
$romFile = Join-Path $InstallDir '30hx-display-override-final.rom'

$classKey = $null
try {
    $subs = @(Get-ChildItem -Path $classBase -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' })
    foreach ($k in $subs) {
        $p = Get-ItemProperty -Path $k.PSPath -ErrorAction SilentlyContinue
        if ($p -and (($p.MatchingDeviceId -match 'VEN_10DE&DEV_2189') -or ($p.DriverDesc -match '30HX|2189'))) {
            $classKey = 'HKLM:\' + ($k.PSPath -replace '^.*Registry::HKEY_LOCAL_MACHINE\\', '')
            break
        }
    }
} catch { }
if (-not $classKey) {
    Manual '没有找到 CMP 30HX 的显示类注册表键（驱动没装好或设备不在线）：请先装好 NVIDIA 驱动/CMP 驱动再重试。'
} else {
    Info ("GPU 类键: " + $classKey)
    $fixedKeys = 0; $keyFail = 0
    foreach ($kv in $expected.GetEnumerator()) {
        $curVal = (Get-ItemProperty -Path $classKey -Name $kv.Key -ErrorAction SilentlyContinue).$($kv.Key)
        if ($null -eq $curVal -or [int64]$curVal -ne [int64]$kv.Value) {
            try { Set-ItemProperty -Path $classKey -Name $kv.Key -Value ([int]$kv.Value) -Type DWord -ErrorAction Stop; $fixedKeys++ } catch { $keyFail++ }
        }
    }
    if ($fixedKeys -gt 0) { Fixed ("补齐/纠正 GPU 显示 profile 注册表键 " + $fixedKeys + " 项") }
    if ($keyFail -gt 0) { Manual ("有 " + $keyFail + " 个 GPU 注册表键写入失败（可能被杀软/权限拦截）") }
    if ($fixedKeys -eq 0 -and $keyFail -eq 0) { Info 'GPU 显示 profile 注册表键齐全（正常）' }
    foreach ($n in $staleKeys) {
        if ($null -ne (Get-ItemProperty -Path $classKey -Name $n -ErrorAction SilentlyContinue).$n) {
            Remove-ItemProperty -Path $classKey -Name $n -ErrorAction SilentlyContinue
            Fixed ("移除残留旧键 " + $n)
        }
    }
    $dg = @($dangerKeys | Where-Object { $null -ne (Get-ItemProperty -Path $classKey -Name $_ -ErrorAction SilentlyContinue).$_ })
    if ($dg.Count -gt 0) {
        foreach ($n in $dg) { Remove-ItemProperty -Path $classKey -Name $n -ErrorAction SilentlyContinue }
        Fixed ("移除高危注册表键: " + ($dg -join ', '))
    }
    # vbios override
    $vb = (Get-ItemProperty -Path $classKey -Name 'vbios' -ErrorAction SilentlyContinue).vbios
    $vbOk = $false; $vbSha = ''
    if ($vb -is [byte[]]) {
        $vbSha = [BitConverter]::ToString((New-Object Security.Cryptography.SHA256Managed).ComputeHash($vb)).Replace('-', '').ToLower()
        if ($vb.Length -eq 327168) { $vbOk = $true }
        Info ("vbios 覆盖: len={0} sha256={1}" -f $vb.Length, $vbSha)
    } else { Info 'vbios 覆盖: 缺失' }
    if (Test-Path -LiteralPath $romFile) {
        $romSha = (Get-FileHash -LiteralPath $romFile -Algorithm SHA256).Hash.ToLower()
        if (-not $vbOk -or $vbSha -ne $romSha) {
            try {
                Set-ItemProperty -Path $classKey -Name 'vbios' -Value ([IO.File]::ReadAllBytes($romFile)) -Type Binary -ErrorAction Stop
                Fixed ("按 " + $romFile + " 重写注册表 vbios 覆盖（sha256=" + $romSha.Substring(0, 12) + "…）")
            } catch { Manual ('vbios 覆盖写入失败: ' + $_.Exception.Message) }
        } else { Info 'vbios 覆盖与安装文件一致（正常）' }
    } elseif (-not $vbOk) {
        Manual 'vbios 覆盖缺失且找不到 C:\ProgramData\cmp-display\30hx-display-override-final.rom：请重跑 CMP30HX-Setup.exe 安装。'
    }
}

# ============================================================
Sec '4. 计划任务'
$ourTasks = @('CMP30HX-DisplayBootNext', 'CMP30HX-Gen3Speed', 'CMP30HX-MaxPerf', 'CMP30HX-DumpResume')
$autoPs1 = Join-Path $InstallDir 'display_autostart.ps1'
$gen3Exe = Join-Path $InstallDir 'CMP30HX-Gen3Set.exe'
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)

# DisplayBootNext
try {
    $t = Get-ScheduledTask -TaskName 'CMP30HX-DisplayBootNext' -ErrorAction SilentlyContinue
    if (-not $t) {
        if (Test-Path -LiteralPath $autoPs1) {
            $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $autoPs1)
            $tr = New-ScheduledTaskTrigger -AtStartup; $tr.Delay = 'PT8S'
            Register-ScheduledTask -TaskName 'CMP30HX-DisplayBootNext' -Action $a -Trigger $tr -Principal $principal -Settings $settings -Force -Description 'Re-arm one-shot BootNext for CMP 30HX NOFLR display EFI' | Out-Null
            Fixed '重新注册计划任务 CMP30HX-DisplayBootNext'
        } else { Manual '缺少 C:\ProgramData\cmp-display\display_autostart.ps1，无法重建 CMP30HX-DisplayBootNext；请重跑安装器。' }
    } elseif ($t.State -eq 'Disabled') {
        Enable-ScheduledTask -TaskName 'CMP30HX-DisplayBootNext' -ErrorAction SilentlyContinue | Out-Null; Fixed '重新启用计划任务 CMP30HX-DisplayBootNext'
    } else { Info 'CMP30HX-DisplayBootNext: 已注册且启用（正常）' }
} catch { Manual ('CMP30HX-DisplayBootNext 检查/修复失败: ' + $_.Exception.Message) }

# Gen3Speed
try {
    $t = Get-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $gen3Exe)) {
        $src = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools\gen3set\Gen3Set.cs'
        if ((Test-Path -LiteralPath $src) -and (Test-Path -LiteralPath $csc)) {
            & $csc /nologo /optimize+ "/out:$gen3Exe" $src | Out-Null
            if (Test-Path -LiteralPath $gen3Exe) { Fixed '用仓库源码重新编译 CMP30HX-Gen3Set.exe' }
        }
    }
    if (-not (Test-Path -LiteralPath $gen3Exe)) {
        Manual '缺少 C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe，且无法从仓库编译：请重跑安装器。'
    } elseif (-not $t) {
        $a = New-ScheduledTaskAction -Execute $gen3Exe -Argument '--gen 3 --wait 120'
        $t1 = New-ScheduledTaskTrigger -AtStartup
        $t2 = New-ScheduledTaskTrigger -AtLogOn; $t2.Delay = 'PT15S'
        Register-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -Action $a -Trigger @($t1, $t2) -Principal $principal -Settings $settings -Force -Description 'CMP 30HX PCIe Gen3 link setter (RM BUS_SET_PCIE_SPEED 3)' | Out-Null
        Fixed '重新注册计划任务 CMP30HX-Gen3Speed'
    } elseif ($t.State -eq 'Disabled') {
        Enable-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -ErrorAction SilentlyContinue | Out-Null; Fixed '重新启用计划任务 CMP30HX-Gen3Speed'
    } else { Info 'CMP30HX-Gen3Speed: 已注册且启用（正常）' }
} catch { Manual ('CMP30HX-Gen3Speed 检查/修复失败: ' + $_.Exception.Message) }

# conflicting third-party tasks
try {
    $pat = '(?i)PCIe[-_ ]?Speed|SetGen|Gen2Speed|Gen2_Unlock|Batch_Gen2|CMP40HX|CMP30HXUnlocker|CMP40HXUnlocker|Code43_AutoHeal|GuardConfirm|UnlockTool|CMP30HXmodtoGEN2|P104'
    $others = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
            $ourTasks -notcontains $_.TaskName -and ($_.TaskName -match $pat) -and ($_.State -ne 'Disabled')
        })
    if ($others.Count -eq 0) { Info '没有发现启用中的冲突第三方任务（正常）' }
    foreach ($t in $others) {
        try {
            Disable-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction Stop | Out-Null
            Fixed ("禁用冲突任务 " + $t.TaskName + "（可能是 Gen2 AIO / rommel / 其它解锁工具，可能把链路锁回 Gen2 或抢 BootNext）")
        } catch { Manual ("冲突任务 " + $t.TaskName + " 禁用失败: " + $_.Exception.Message) }
    }
} catch { }

# ============================================================
Sec '5. 立刻尝试把 PCIe 拉到 Gen3'
if (Test-Path -LiteralPath $gen3Exe) {
    try {
        $o = & $gen3Exe --gen 3 --wait 20 2>&1 | Out-String
        $code = $LASTEXITCODE
        foreach ($ln in (($o -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 4)) { Info ("  " + $ln.Trim()) }
        if ($code -eq 0) { Fixed '已通过 CMP30HX-Gen3Set.exe 把 PCIe 链路设到 Gen3 x16' }
        else { Manual ("本次未能把 PCIe 拉到 Gen3（Gen3Set exit=$code，看上几行/诊断报告里的 gen3-set.log；重启后开机任务会再试）。") }
    } catch { Manual ('运行 CMP30HX-Gen3Set.exe 失败: ' + $_.Exception.Message) }
} else { Info '没有 CMP30HX-Gen3Set.exe，跳过' }

# ============================================================
Sec '6. 重新布防下一次 BootNext'
$py = $null
foreach ($c in @((Join-Path $InstallDir 'python\python.exe'))) { if (Test-Path -LiteralPath $c) { $py = $c; break } }
if (-not $py) {
    $pf = Join-Path $InstallDir 'python-path.txt'
    if (Test-Path -LiteralPath $pf) { $s = ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim(); if ($s -and (Test-Path -LiteralPath $s)) { $py = $s } }
}
if (-not $py) { $cmd = Get-Command python.exe -ErrorAction SilentlyContinue; if ($cmd) { $py = $cmd.Source } }
$arm = Join-Path $InstallDir 'display_bootnext_arm.py'
if ($py -and (Test-Path -LiteralPath $arm)) {
    try {
        $o = & $py $arm 2>&1 | Out-String
        $code = $LASTEXITCODE
        Info (($o -replace '\s+', ' ').Trim())
        if ($code -eq 0 -and $o -match 'ARMED') { Fixed '已重新布防下一次 BootNext（CMP30HX NOFLR Display）' }
        else { Manual '重新布防 BootNext 失败（看上面输出）；可重启后再运行本工具或重跑安装器。' }
    } catch { Manual ('运行 display_bootnext_arm.py 失败: ' + $_.Exception.Message) }
} else { Info '找不到 python 或 display_bootnext_arm.py，跳过重新布防（开机任务 CMP30HX-DisplayBootNext 仍会自己布防）' }

# ============================================================
Sec '7. 结果汇总'
Say ''
Say ("已自动修复: " + $script:Fixed.Count + " 项") 'Green'
foreach ($s in $script:Fixed) { Say ("  + " + $s) 'Green' }
Say ''
Say ("需要人工处理: " + $script:Manual.Count + " 项") 'Yellow'
foreach ($s in $script:Manual) { Say ("  ! " + $s) 'Yellow' }
if ($script:Manual.Count -eq 0) { Say '  （无）' }
Say ''
Say '建议：现在重启电脑。重启后如果 DP 还是不亮，请看桌面上的诊断报告（或手动启动菜单选 CMP30HX NOFLR Display 测试）。'

# write log
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$workDir = Join-Path $InstallDir 'work'
try { New-Item -ItemType Directory -Force -Path $workDir | Out-Null } catch { }
$logPath = Join-Path $workDir ("checkfix-$stamp.txt")
$text = ($script:L -join "`r`n")
$user = $env:USERNAME
if ($user -and $user.Length -ge 3) { $text = $text -replace [regex]::Escape($user), '%USER%' }
try { [IO.File]::WriteAllText($logPath, $text, (New-Object System.Text.UTF8Encoding($true))) } catch { }
$desktop = [Environment]::GetFolderPath('Desktop')
$deskPath = Join-Path $desktop ("CMP30HX-检查与修复-$stamp.txt")
try { Copy-Item -LiteralPath $logPath -Destination $deskPath -Force } catch { }

Say ''
Say ("检查与修复日志: " + $deskPath) 'Cyan'

# optional: fresh diagnostic report
if (-not $NoReport) {
    $collect = Join-Path $PSScriptRoot 'collect_report.ps1'
    if (Test-Path -LiteralPath $collect) {
        Say ''
        Say '正在生成只读诊断报告（约 10~20 秒）...' 'Cyan'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $collect | Out-Host
    }
}
exit 0
