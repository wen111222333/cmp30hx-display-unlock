<#
.SYNOPSIS
CMP 30HX 显示解锁：检查与修复（check_and_fix.ps1）

.DESCRIPTION
面向「装好了但重启后 DP 不亮 / PCIe 没到 Gen3 / 卸载提示异常」的一键检查 + 修复。
先检查，再把能在 Windows 内安全修的项目修掉（每项都会写日志）：

  最后生成只读诊断报告（原 Collect-Report 工具已合入本脚本），桌面生成
  CMP30HX-诊断报告-*.txt 与 CMP30HX-检查与修复-*.txt。

  修复类：
  - 释放残留/多余的 ESP 盘符（Q:/R:/S:/T: 等指向 EFI 系统分区的盘符）
  - 补写缺失的 \EFI\40HX\TPC.CFG（默认 =0 原厂 22 SM）
  - 补写/纠正 GPU 注册表 profile（DisplayConfig 键 + vbios 覆盖，并清掉残留旧键/高危键）
  - 重新注册/启用 CMP30HX-DisplayBootNext、CMP30HX-Gen3Speed 计划任务
  - 禁用冲突的第三方任务（Gen2 AIO、rommel、CMP30HXUnlocker、AutoHeal 等）
  - 重新执行 display_bootnext_arm.py，重新布防下一次 BootNext
  - 立刻调用 CMP30HX-Gen3Set.exe --gen 3 尝试把链路拉到 Gen3

  只能人工处理的（会明确列出）：
  - 主板固件不执行 BootNext（需要在启动菜单手动选 CMP30HX NOFLR Display，或在 BIOS 把该启动项置顶）
  - Secure Boot 开启（未签名 EFI 会被拦；需在 BIOS 关闭）
  - Legacy/CSM 启动模式（需改纯 UEFI）
  - EFI 文件/安装文件缺失（需重跑 CMP30HX-Setup.exe）

不会刷写 SPI/熔丝，不会改 BootOrder，不会动驱动文件。
用法：双击仓库根目录 Check-And-Fix.cmd，或管理员 PowerShell：
  powershell -ExecutionPolicy Bypass -File scripts\check_and_fix.ps1
#>
param()
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$InstallDir = 'C:\ProgramData\cmp-display'
$workDir = Join-Path $InstallDir 'work'
try { New-Item -ItemType Directory -Force -Path $workDir | Out-Null } catch { }

# ---------- self elevation ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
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
            $script:NewestLogText = [string]$txt
            $script:NewestLogName = $newest.Name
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
Sec '3b. 驱动 / 显示状态 / EFI 日志判读'
$gpuName = ''; $gpuStatus = ''; $gpuProblem = ''
try {
    $g = Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_2189' } | Select-Object -First 1
    if ($g) { $gpuName = [string]$g.FriendlyName; $gpuStatus = [string]$g.Status; $gpuProblem = [string]$g.ProblemCode }
} catch { }
$smiExe = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
$drv = ''; $att = ''; $act = ''
if (Test-Path -LiteralPath $smiExe) {
    try {
        $q = (& $smiExe --query-gpu=name,driver_version,display_attached,display_active --format=csv,noheader 2>$null | Select-Object -First 1 | Out-String).Trim()
        if ($q) {
            $parts = @($q -split ',' | ForEach-Object { $_.Trim() })
            if ($parts.Count -ge 4) { $drv = $parts[1]; $att = $parts[2]; $act = $parts[3] }
        }
    } catch { }
}
Info ("30HX: 名称={0} 设备状态={1} 驱动={2} Display Attached={3} Display Active={4}" -f $gpuName, $gpuStatus, $drv, $att, $act)
if ($gpuStatus -and ($gpuStatus -ne 'OK')) {
    Manual ("30HX 驱动未正常加载（设备状态=" + $gpuStatus + "，ProblemCode=" + $gpuProblem + "，可能为 Code 43 / Code 10）：nvidia-smi 无法通信、Gen3Set 的 NvAdminDevice 不可用，所以 PCIe 也设不了。EFI 解锁本身仍可能已成功（看上面的 EFI 日志 HANDOFF_READY）；请先在设备管理器查看 30HX 的错误代码，换回之前能用的驱动，或重装与实测相同的 621.72 修改版（魔改）驱动（显示名 NVIDIA CMP 30HX (RainCandy Technology)）；官方原签驱动在解锁状态下可能 Code 43（设备 Error）。重启后重跑本工具。")
} elseif (-not $drv) {
    Manual "nvidia-smi 读不到 30HX 状态（驱动未就绪 / 设备异常）：Gen3Set 需要驱动正常加载；请检查设备管理器里 30HX 是否有感叹号。"
}
if ($gpuName -and ($gpuName -notmatch 'CMP\s*30HX')) {
    Manual ("检测到与实测环境不同的驱动：30HX 在系统里显示为「" + $gpuName + "」(驱动 " + $drv + ")。本解锁需要修改版（魔改）驱动，实测用的是 621.72 修改版（RainCandy，CPU-RM、显示为 CMP 30HX (RainCandy Technology)）；官方原签驱动未跑通（可能 Code 43 / 设备 Error），不要在解锁状态下换官方驱动。不同修改版驱动行为可能不同，如果 DP 不亮或 PCIe 只有 Gen1，建议先用与实测相同的驱动版本对照。")
}
if ($efiLogRanThisBoot) {
    if ($script:NewestLogText) {
        $lt = [string]$script:NewestLogText
        $prof = ''
        $m = [regex]::Match($lt, 'CMPUNLOCKER-DISPLAY: profile=([^\r\n]+)')
        if ($m.Success) { $prof = $m.Groups[1].Value.Trim() }
        Info ("本次开机 EFI 日志: {0}  profile={1}  HANDOFF_READY={2}  FLR=off={3}  TPC={4}" -f $script:NewestLogName, $prof, [bool]($lt -match 'HANDOFF_READY'), [bool]($lt -match 'FLR=off'), [bool]($lt -match 'CMPUNLOCKER-TPC'))
        if ($lt -notmatch 'HANDOFF_READY') {
            Manual '本次开机 EFI 运行了，但日志里没有 HANDOFF_READY：EFI 交接失败（把桌面诊断报告发给作者，或发最新 L*.LOG）。'
        }
    }
    if ($act -and ($act -ne 'Enabled')) {
        if ($att -eq 'No') {
            Manual '本次开机显示 EFI 已运行，但 nvidia-smi 显示 Display Attached=No / Display Active=Disabled：请确认显示器线插在 30HX 的 DP 口上（机器上还有别的显卡时容易插错，如主板/AMD 卡），然后重启再看。'
        } else {
            Manual ("本次开机显示 EFI 已运行，但 Display Active=" + $act + "：把桌面上的诊断报告发给作者定位。")
        }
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
    $needBuild = -not (Test-Path -LiteralPath $gen3Exe)
    if (-not $needBuild) {
        # Older Gen3Set.exe does not know --fallback-gen2 (unknown args are ignored).
        try {
            $eb = [IO.File]::ReadAllBytes($gen3Exe)
            $s1 = [Text.Encoding]::Unicode.GetString($eb)
            $s2 = [Text.Encoding]::Unicode.GetString($eb, 1, $eb.Length - 1)
            if (($s1 -notmatch 'fallback-gen2') -and ($s2 -notmatch 'fallback-gen2')) { $needBuild = $true }
        } catch { }
    }
    if ($needBuild) {
        $src = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools\gen3set\Gen3Set.cs'
        if ((Test-Path -LiteralPath $src) -and (Test-Path -LiteralPath $csc)) {
            & $csc /nologo /optimize+ "/out:$gen3Exe" $src | Out-Null
            if (Test-Path -LiteralPath $gen3Exe) { Fixed '重新编译 CMP30HX-Gen3Set.exe（支持 Gen3 不行自动回退 Gen2）' }
        }
    }
    if (-not (Test-Path -LiteralPath $gen3Exe)) {
        Manual '缺少 C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe，且无法从仓库编译：请重跑安装器。'
    } elseif (-not $t) {
        $a = New-ScheduledTaskAction -Execute $gen3Exe -Argument '--gen 3 --wait 120 --fallback-gen2'
        $t1 = New-ScheduledTaskTrigger -AtStartup
        $t2 = New-ScheduledTaskTrigger -AtLogOn; $t2.Delay = 'PT15S'
        Register-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -Action $a -Trigger @($t1, $t2) -Principal $principal -Settings $settings -Force -Description 'CMP 30HX PCIe Gen3 link setter (RM BUS_SET_PCIE_SPEED 3; falls back to Gen2)' | Out-Null
        Fixed '重新注册计划任务 CMP30HX-Gen3Speed（含 --fallback-gen2）'
    } elseif ($t.State -eq 'Disabled') {
        Enable-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -ErrorAction SilentlyContinue | Out-Null; Fixed '重新启用计划任务 CMP30HX-Gen3Speed'
    } else {
        $acts = @($t.Actions | ForEach-Object { ($_.Execute + ' ' + $_.Arguments) }) -join ' '
        if ($acts -notmatch 'fallback-gen2') {
            $a = New-ScheduledTaskAction -Execute $gen3Exe -Argument '--gen 3 --wait 120 --fallback-gen2'
            try { Set-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -Action $a -ErrorAction Stop | Out-Null; Fixed '更新 CMP30HX-Gen3Speed 任务参数：Gen3 不行时自动回退 Gen2（--fallback-gen2）' } catch { Manual ('更新 CMP30HX-Gen3Speed 任务参数失败: ' + $_.Exception.Message) }
        } else { Info 'CMP30HX-Gen3Speed: 已注册且启用（正常）' }
    }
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
Sec '4b. 清理其它解锁工具残留（固件启动项 / ESP 目录）'
try {
    $fwText = (& $bcd /enum firmware 2>&1 | Out-String)
    $entries = New-Object System.Collections.Generic.List[object]
    $curId = $null; $curDesc = ''; $curPath = ''
    foreach ($ln in ($fwText -split "`r?`n")) {
        if ($ln -match '^\s*identifier\s+(\{[^}]+\})\s*$') {
            if ($curId) { $entries.Add([pscustomobject]@{ Id = $curId; Desc = $curDesc; Path = $curPath }) }
            $curId = $Matches[1]; $curDesc = ''; $curPath = ''
        } elseif ($ln -match '^\s*description\s+(.+?)\s*$') { $curDesc = $Matches[1] }
        elseif ($ln -match '^\s*path\s+(\\EFI\\.+?)\s*$') { $curPath = $Matches[1] }
    }
    if ($curId) { $entries.Add([pscustomobject]@{ Id = $curId; Desc = $curDesc; Path = $curPath }) }
    $ownPath = '\EFI\30HX\BOOTX64.EFI'
    $left = @($entries | Where-Object { $_.Path -and ($_.Path -ne $ownPath) -and ($_.Path -match '(?i)^\\EFI\\(CMP30HX|CMP40HX|30HXG3TEST|CMPUNLOCKER|40HXUNLOCK|40HX-DIAG|30HXG3)') })
    if ($left.Count -eq 0) { Info '没有发现其它解锁工具留下的固件启动项（正常）' }
    try { [IO.File]::WriteAllText((Join-Path $workDir ("bcd-firmware-before-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + ".txt")), $fwText, (New-Object System.Text.UTF8Encoding($true))) } catch { }
    foreach ($en in $left) {
        $o = (& $bcd /delete $en.Id /f 2>&1 | Out-String).Trim()
        $chk = (& $bcd /enum firmware 2>&1 | Out-String)
        if ($chk -notmatch [regex]::Escape($en.Id)) {
            Fixed ("删除其它解锁工具残留的固件启动项「" + $en.Desc + "」 " + $en.Path + " (" + $en.Id + ")")
        } else {
            Manual ("无法删除残留固件启动项「" + $en.Desc + "」 " + $en.Id + "：" + ($o -replace '\s+', ' '))
        }
    }
} catch { Manual ('清理残留固件启动项失败: ' + $_.Exception.Message) }

try {
    $esp2 = $null; $mnt2 = $false
    foreach ($dl in 'Q','R','S','T','W','V','U') {
        if ((Test-Path -LiteralPath "${dl}:\EFI\30HX") -or (Test-Path -LiteralPath "${dl}:\EFI\40HX")) { $esp2 = $dl; break }
    }
    if (-not $esp2) {
        foreach ($dl in 'W','V','U','T','S','R','Q') {
            if (Test-Path -LiteralPath "${dl}:\") { continue }
            & mountvol.exe "${dl}:" /S 2>$null | Out-Null
            Start-Sleep -Milliseconds 500
            if (Test-Path -LiteralPath "${dl}:\EFI") { $esp2 = $dl; $mnt2 = $true; break }
            if (Test-Path -LiteralPath "${dl}:\") { & mountvol.exe "${dl}:" /D 2>$null | Out-Null }
        }
    }
    if ($esp2) {
        $e2 = "${esp2}:"
        $leftDirs = @('EFI\CMP30HX','EFI\CMP30HX-DP','EFI\CMP30HX-FLR','EFI\CMP30HX-Guard','EFI\CMP30HX-USB','EFI\30HXG3TEST','EFI\CMPUNLOCKER','EFI\40HXUNLOCK','EFI\40HXUNLOCKER','EFI\40HX-DIAG')
        $bkRoot = Join-Path $workDir ("backup\esp-leftover-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        $any = $false
        foreach ($rel in $leftDirs) {
            $src = Join-Path $e2 $rel
            if (Test-Path -LiteralPath $src) {
                try {
                    $dst = Join-Path $bkRoot $rel
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
                    Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
                    Remove-Item -LiteralPath $src -Recurse -Force
                    Fixed ("备份并移除其它解锁工具残留的 ESP 目录 " + $rel)
                    $any = $true
                } catch { Manual ("移除残留 ESP 目录 " + $rel + " 失败: " + $_.Exception.Message) }
            }
        }
        if (-not $any) { Info 'ESP 上没有其它解锁工具残留目录（正常）' }
    }
    if ($mnt2 -and $esp2) { & mountvol.exe "${esp2}:" /D 2>$null | Out-Null }
} catch { Manual ('清理残留 ESP 目录失败: ' + $_.Exception.Message) }

# ============================================================
Sec '5. 立刻尝试把 PCIe 拉到 Gen3'
if (Test-Path -LiteralPath $gen3Exe) {
    try {
        $o = & $gen3Exe --gen 3 --wait 20 --fallback-gen2 2>&1 | Out-String
        $code = $LASTEXITCODE
        foreach ($ln in (($o -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 5)) { Info ("  " + $ln.Trim()) }
        if ($code -eq 0 -and ($o -match 'falling back to Gen2|OK Gen2 active')) { Fixed 'Gen3 不可用，已回退把 PCIe 设为 Gen2 x16（约 6 GB/s）' }
        elseif ($code -eq 0) { Fixed '已通过 CMP30HX-Gen3Set.exe 把 PCIe 链路设到 Gen3 x16' }
        elseif ($o -match 'max=Gen1|limited to PCIe Gen1') {
            Manual ("RM 报告该插槽/芯片组/延长线只支持 PCIe Gen1（Gen3Set exit=$code）：请把 30HX 插到主板直连的 PCIe x16 主插槽（不要用延长线/转接卡），BIOS 里 PCIe 速率设为 Auto/Gen3 后重启；若仍为 Gen1，请看上面的驱动警告。")
        }
        elseif ($o -match 'max=Gen2|limited to PCIe Gen2') {
            Manual ("RM 报告该插槽/芯片组/延长线只支持 PCIe Gen2（Gen3Set exit=$code）：Gen3 需要主板/插槽/延长线支持 8.0 GT/s。")
        }
        else {
            $tail = (($o -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1)
            Manual ("本次未能把 PCIe 拉到 Gen3（Gen3Set exit=$code）：" + ([string]$tail -replace '\s+', ' ') + "（重启后开机任务会再试）")
        }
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

# ============================================================
# 以下为只读诊断报告采集（原 collect_report.ps1 合并进来）
# ============================================================
Say ''
Say '正在生成只读诊断报告（约 10~20 秒）...' 'Cyan'
$script:RL = New-Object System.Collections.Generic.List[string]
$script:RL = New-Object System.Collections.Generic.List[string]
function W([string]$s = '') { $script:RL.Add($s) }
function RSec([string]$t) { W ''; W ('=' * 64); W ('== ' + $t); W ('=' * 64) }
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
RSec '1. 系统 / 启动模式 / Secure Boot'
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
RSec '2. 显卡与驱动'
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
RSec '3. 注册表 profile（GPU 显示类键）'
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
RSec '4. 已安装文件 / EFI 分区内容'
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
    $script:NewestLogFile = $null
    Try-W {
        if (Test-Path -LiteralPath "$e\EFI\40HX\LOGS") {
            $logs = @(Get-ChildItem -LiteralPath "$e\EFI\40HX\LOGS" -Filter 'L*.LOG' -Force -ErrorAction SilentlyContinue | Sort-Object Name)
            W ("  count=" + $logs.Count)
            $logs | Select-Object -Last 12 | ForEach-Object { W ("  {0}  len={1}  mtime={2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) }
            if ($logs.Count -gt 0) { $script:NewestLogFile = $logs[-1].FullName; $script:NewestEspLogTime = $logs[-1].LastWriteTime }
        } else { W '  (目录不存在：EFI 从未在本机运行过，或 ESP 不对)' }
    }
    W ''
    if ($script:NewestLogFile) {
        $nl = Get-Item -LiteralPath $script:NewestLogFile -ErrorAction SilentlyContinue
        W ("--- 最新 EFI 日志 " + $nl.Name + " 的前 30 行与末尾 30 行")
        Try-W { Get-Content -LiteralPath $script:NewestLogFile -TotalCount 30 -ErrorAction SilentlyContinue | ForEach-Object { W ("  " + $_) } }
        W ("  ...（末尾 30 行）...")
        Try-W { Get-Content -LiteralPath $script:NewestLogFile -Tail 30 -ErrorAction SilentlyContinue | ForEach-Object { W ("  " + $_) } }
        $txt = ''
        try { $txt = Get-Content -LiteralPath $script:NewestLogFile -Raw -ErrorAction SilentlyContinue } catch { }
        W ("  [检查] 含 HANDOFF_READY=" + [bool]($txt -match 'HANDOFF_READY') + "  HANDOFF_OUT=" + [bool]($txt -match 'HANDOFF_OUT') + "  FLR=off=" + [bool]($txt -match 'FLR=off') + "  TPC=" + [bool]($txt -match 'CMPUNLOCKER-TPC') + "  CMPUNLOCKER-DISPLAY=" + [bool]($txt -match 'CMPUNLOCKER-DISPLAY') + "  CMP30HX-GEN3=" + [bool]($txt -match 'CMP30HX-GEN3'))
    }
    if ($mountedByUs) {
        & mountvol.exe "$e" /D 2>$null | Out-Null
        W ("(已卸载临时挂载的 {0})" -f $e)
    }
} else { W 'ESP 挂载失败（mountvol /S 不可用，或安全软件拦截）' }

# ============================================================
RSec '5. 启动项（bcdedit）'
$bcd = Join-Path $env:SystemRoot 'System32\bcdedit.exe'
W '--- bcdedit /enum {fwbootmgr}'
W (RunExe $bcd @('/enum', '{fwbootmgr}'))
W '--- bcdedit /enum firmware （找 description 为 CMP30HX NOFLR Display / CMP30HX ... 的项）'
W (RunExe $bcd @('/enum', 'firmware'))
W '--- bcdedit /enum {bootmgr}'
W (RunExe $bcd @('/enum', '{bootmgr}'))

# ============================================================
RSec '6. 计划任务'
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
RSec '7. 日志'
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
RSec '8. 自检 verify_display.ps1（会跑一次 CUDA 带宽测试，约几秒）'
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
RSec '9. 自动判读（仅供参考，最终以日志为准）'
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
    try {
        $gg = Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_2189' } | Select-Object -First 1
        if ($gg) {
            if ($gg.Status -ne 'OK') { W ("· 30HX 设备状态 = " + $gg.Status + "（驱动未正常加载，可能为 Code 43；EFI 解锁仍可能已成功，先修驱动）。") }
            else { W '· 30HX 设备状态 = OK。' }
        } else { W '· 未找到在线的 30HX（10de:2189）显示设备。' }
    } catch { }
    if ($script:SmiText -and ($script:SmiText -match 'NVIDIA-SMI has failed')) { W '· nvidia-smi 无法与 NVIDIA 驱动通信（驱动未运行/设备异常）。' }
} catch { W ('自动判读异常: ' + $_.Exception.Message) }
W ''
W '（报告结束）'

# ============================================================

# ---- write diagnostic report ----
$stamp2 = Get-Date -Format 'yyyyMMdd-HHmmss'
$repPath = Join-Path $workDir ("report-$stamp2.txt")
$rtext = ($script:RL -join "`r`n")
if ($user -and $user.Length -ge 3) { $rtext = $rtext -replace [regex]::Escape($user), '%USER%' }
try { [IO.File]::WriteAllText($repPath, $rtext, (New-Object System.Text.UTF8Encoding($true))) } catch { }
$deskRep = Join-Path $desktop ("CMP30HX-诊断报告-$stamp2.txt")
try { Copy-Item -LiteralPath $repPath -Destination $deskRep -Force } catch { $deskRep = '(复制到桌面失败)' }
Say ''
Say '==============================================================' 'Green'
Say '  检查与修复完成（诊断报告已生成，只读采集）' 'Green'
Say ("  桌面对报告: " + $deskRep)
Say ("  桌面修复日志: " + $deskPath)
Say ("  备份目录: " + $workDir)
Say '  请把桌面的 CMP30HX-诊断报告-*.txt 和 CMP30HX-检查与修复-*.txt 发出来。'
Say '==============================================================' 'Green'
exit 0
