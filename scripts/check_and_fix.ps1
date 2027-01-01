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
  - 补写缺失的 \EFI\40HX\TPC.CFG（默认 =0 原厂 22 SM）、\EFI\40HX\REBAR.CFG（默认 =0 关闭 ReBAR）与 \EFI\40HX\GEN3.CFG（EFI Gen3 阶段，默认 =1；旧版无 DISPLAY.EFI 时写 =0）
  - 补写/纠正 GPU 注册表 profile（DisplayConfig 键 + vbios 覆盖，并清掉残留旧键/高危键）
  - 重新注册/启用 CMP30HX-DisplayBootNext、CMP30HX-Gen3Speed 计划任务
  - 禁用冲突的第三方任务（Gen2 AIO、rommel、CMP30HXUnlocker、AutoHeal 等）
  - 重新执行 display_bootnext_arm.py，重新布防下一次 BootNext
  - 立刻调用 CMP30HX-Gen3Set.exe 尝试把链路拉到 Gen3（或按 set_pcie_gen.ps1 设置的 Gen2 模式）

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
    if ($sb) { Manual 'Secure Boot = 开启：未签名的显示 EFI 会被固件拦截。请在 BIOS 关闭 Secure Boot 后重启；或重跑安装器勾选「Secure Boot 自签 EFI」，再把 C:\ProgramData\cmp-display\CMP30HX-SB.cer 加入 BIOS 的 Authorized Signatures (db) 后再开启 Secure Boot。' }
    else { Info 'Secure Boot = 关闭（正常）' }
} catch { Info 'Secure Boot 状态读取失败（通常表示 Legacy 启动或不支持该命令）' }

# ============================================================
Sec '2. ESP 盘符 / EFI 文件 / TPC.CFG / REBAR.CFG / GEN3.CFG / EFI 日志'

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
            try {
                $esig = Get-AuthenticodeSignature -FilePath $efi -ErrorAction Stop
                if ($esig -and $esig.SignerCertificate) {
                    Info ("ESP EFI 签名: 有签名（" + $esig.SignerCertificate.Subject + "，Windows 信任状态=" + $esig.Status + "）")
                    if ($esig.SignerCertificate.Subject -eq 'CN=CMP30HX-EFI-SelfSign') { Info '  Secure Boot 自签证书: C:\ProgramData\cmp-display\CMP30HX-SB.cer（需已在 BIOS Authorized Signatures (db) 中追加）' }
                } else {
                    Info 'ESP EFI 签名: 未签名（Secure Boot 开启时会被固件拦截；需关闭 Secure Boot，或安装器勾选自签 + BIOS db 追加 CMP30HX-SB.cer）'
                }
            } catch { }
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
        # REBAR.CFG (8 GiB BAR1 opt-in; missing = off; keep an explicit =1)
        $rebarTxt = ''
        $rebarCfg = Join-Path $tpcDir 'REBAR.CFG'
        if (Test-Path -LiteralPath $rebarCfg) { $rebarTxt = ((Get-Content -LiteralPath $rebarCfg -Raw -ErrorAction SilentlyContinue) + '').Trim() }
        if ($rebarTxt -eq 'CMP40HX_REBAR_V1=1' -or $rebarTxt -eq 'CMP40HX_REBAR_V1=0') {
            Info ("REBAR.CFG = " + $rebarTxt)
        } else {
            try {
                New-Item -ItemType Directory -Force -Path $tpcDir | Out-Null
                [IO.File]::WriteAllText($rebarCfg, "CMP40HX_REBAR_V1=0`n", [Text.Encoding]::ASCII)
                $rebarTxt = 'CMP40HX_REBAR_V1=0'
                Fixed '补写 \EFI\40HX\REBAR.CFG = 0（默认关 ReBAR；要启用 8 GiB ReBAR 请重跑安装器并勾选）'
            } catch { Manual ('REBAR.CFG 写入失败: ' + $_.Exception.Message) }
        }
        # AUDIO.CFG (HDA audio opt-in; missing = off; keep an explicit =1)
        $audioTxt = ''
        $audioCfg = Join-Path $tpcDir 'AUDIO.CFG'
        if (Test-Path -LiteralPath $audioCfg) { $audioTxt = ((Get-Content -LiteralPath $audioCfg -Raw -ErrorAction SilentlyContinue) + '').Trim() }
        if ($audioTxt -eq 'CMP40HX_AUDIO_V1=1' -or $audioTxt -eq 'CMP40HX_AUDIO_V1=0') {
            Info ("AUDIO.CFG = " + $audioTxt)
        } else {
            try {
                New-Item -ItemType Directory -Force -Path $tpcDir | Out-Null
                [IO.File]::WriteAllText($audioCfg, "CMP40HX_AUDIO_V1=0`n", [Text.Encoding]::ASCII)
                $audioTxt = 'CMP40HX_AUDIO_V1=0'
                Fixed '补写 \EFI\40HX\AUDIO.CFG = 0（默认关 HDA 音频；要启用请重跑安装器并勾选音频或加 -Audio）'
            } catch { Manual ('AUDIO.CFG 写入失败: ' + $_.Exception.Message) }
        }
        # GEN3.CFG (EFI Gen3 stage: stage 1 BOOTX64.EFI -> DISPLAY.EFI -> Windows)
        $gen3Txt = ''
        $gen3Cfg = Join-Path $tpcDir 'GEN3.CFG'
        $displayEfi = "$e\EFI\30HX\DISPLAY.EFI"
        $hasDisplayEfi = Test-Path -LiteralPath $displayEfi
        if (Test-Path -LiteralPath $gen3Cfg) { $gen3Txt = ((Get-Content -LiteralPath $gen3Cfg -Raw -ErrorAction SilentlyContinue) + '').Trim() }
        if ($gen3Txt -eq 'CMP40HX_EFI_GEN3_V1=1' -or $gen3Txt -eq 'CMP40HX_EFI_GEN3_V1=0') {
            Info ("GEN3.CFG = " + $gen3Txt)
        } else {
            try {
                New-Item -ItemType Directory -Force -Path $tpcDir | Out-Null
                if ($hasDisplayEfi) {
                    [IO.File]::WriteAllText($gen3Cfg, "CMP40HX_EFI_GEN3_V1=1`n", [Text.Encoding]::ASCII)
                    $gen3Txt = 'CMP40HX_EFI_GEN3_V1=1'
                    Fixed '补写 \EFI\40HX\GEN3.CFG = 1（EFI Gen3 阶段：BOOTX64.EFI -> DISPLAY.EFI；重启后生效）'
                } else {
                    [IO.File]::WriteAllText($gen3Cfg, "CMP40HX_EFI_GEN3_V1=0`n", [Text.Encoding]::ASCII)
                    $gen3Txt = 'CMP40HX_EFI_GEN3_V1=0'
                    Fixed '补写 \EFI\40HX\GEN3.CFG = 0（未发现 DISPLAY.EFI，先不启用 EFI Gen3 阶段；重跑安装器可启用）'
                }
            } catch { Manual ('GEN3.CFG 写入失败: ' + $_.Exception.Message) }
        }
        if ($gen3Txt -eq 'CMP40HX_EFI_GEN3_V1=1' -and -not $hasDisplayEfi) {
            try {
                Copy-Item -LiteralPath "$e\EFI\30HX\BOOTX64.EFI" -Destination $displayEfi -Force
                $hasDisplayEfi = $true
                Fixed '补齐 \EFI\30HX\DISPLAY.EFI（EFI Gen3 阶段的第二级显示 EFI；与 BOOTX64.EFI 同一文件）'
            } catch { Manual ('DISPLAY.EFI 补齐失败: ' + $_.Exception.Message + '；请重跑安装器，否则 Gen3 阶段找不到第二级 EFI，会退回固件直接启动 Windows（没有显示解锁）。') }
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
            $script:PrevLogText = ''
            $script:PrevLogName = ''
            try {
                $allLogs = @(Get-ChildItem -LiteralPath $logsDir -Filter 'L*.LOG' -Force -ErrorAction SilentlyContinue | Sort-Object Name)
                if ($allLogs.Count -ge 2) {
                    $script:PrevLogName = $allLogs[-2].Name
                    $script:PrevLogText = [string](Get-Content -LiteralPath $allLogs[-2].FullName -Raw -ErrorAction SilentlyContinue)
                }
            } catch { }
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
            try { Set-ItemProperty -Path $classKey -Name $kv.Key -Value ([int]$kv.Value) -Type DWord -ErrorAction Stop; $fixedKeys++
                if ($kv.Key -eq 'RMPcieLinkSpeed' -and $null -ne $curVal -and (([int64]$curVal -band 0xFFFFFFFF) -eq 2147483657)) {
                    Fixed '纠正 RMPcieLinkSpeed：0x80000009（常见于旧 Gen2 方案/越南 Gen2 锁速，会限制链路）→ 5'
                }
            } catch { $keyFail++ }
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
    Manual ("30HX 驱动未正常加载（设备状态=" + $gpuStatus + "，ProblemCode=" + $gpuProblem + "，可能为 Code 43 / Code 10）：nvidia-smi 无法通信、Gen3Set 的 NvAdminDevice 不可用，所以 PCIe 也设不了。EFI 解锁本身仍可能已成功（看上面的 EFI 日志 HANDOFF_READY）；请先在设备管理器查看 30HX 的错误代码，换回之前能用的修改版（魔改）驱动，或重装实测同款 RainCandy 621.72 修改版（显示名 NVIDIA CMP 30HX (RainCandy Technology)）；本解锁要求修改版驱动，RainCandy 621.72 只是建议（完整实测通过）、不是必须，其它修改版也可以；官方原签驱动在解锁状态下可能 Code 43（设备 Error）。重启后重跑本工具。")
} elseif (-not $drv) {
    Manual "nvidia-smi 读不到 30HX 状态（驱动未就绪 / 设备异常）：Gen3Set 需要驱动正常加载；请检查设备管理器里 30HX 是否有感叹号。"
}
if ($gpuName -and ($gpuName -notmatch 'CMP\s*30HX')) {
    Manual ("检测到与实测环境不同的驱动：30HX 在系统里显示为「" + $gpuName + "」(驱动 " + $drv + ")。本解锁需要修改版（魔改）驱动（RainCandy 621.72 只是建议、不是必须，其它可用的修改版也可以）；建议优先用完整实测通过的 621.72 修改版（RainCandy，CPU-RM、显示为 CMP 30HX (RainCandy Technology)）；官方原签驱动未跑通（可能 Code 43 / 设备 Error），不要在解锁状态下换官方驱动。不同修改版驱动行为可能不同，如果 DP 不亮或 PCIe 只有 Gen1，建议先用与实测同款 RainCandy 621.72 对照。")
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
        $rbl = @($lt -split "`r?`n" | Where-Object { $_ -match 'CMPUNLOCKER-REBAR:' } | ForEach-Object { $_.Trim() })
        if ($rbl.Count -gt 0) {
            Info ("EFI 日志 ReBAR: " + (($rbl | Select-Object -Last 3) -join '  ||  '))
            $rbAll = ($rbl -join ' ')
            if (($rbAll -match 'requested=true') -and ($rbAll -match 'SKIPPED|FAILED')) {
                Manual 'REBAR.CFG=1，但 EFI 日志里 ReBAR 被跳过/失败（SKIPPED/FAILED）：可能需要 BIOS 打开 Above 4G Decoding 并留出 8 GiB 对齐的空闲 64 位 MMIO 空间；原 BAR 保持不变，不影响使用；不需要 ReBAR 可重跑安装器取消勾选。'
            } elseif ($rbAll -match 'requested=true') {
                Info 'ReBAR 已请求（REBAR.CFG=1），看下面 BAR1 是否变成 8 GiB。'
            }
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

# ReBAR / BAR1 / media readout (independent of the EFI log time)
$bar1MiB = -1
try {
    if (Test-Path -LiteralPath $smiExe) {
        $mem = (& $smiExe -q -d MEMORY 2>$null | Out-String)
        $mm = [regex]::Match($mem, 'BAR1 Memory Usage\s*\r?\n\s*Total\s*:\s*(\d+)\s*MiB')
        if ($mm.Success) { $bar1MiB = [int]$mm.Groups[1].Value }
    }
} catch { }
if ($bar1MiB -ge 0) {
    if ($bar1MiB -ge 1024) { Info ("BAR1 = {0} MiB（8 GiB ReBAR 已生效）" -f $bar1MiB) }
    else {
        Info ("BAR1 = {0} MiB（ReBAR 未生效 / 未启用）" -f $bar1MiB)
        if ($rebarTxt -eq 'CMP40HX_REBAR_V1=1') {
            Manual ("REBAR.CFG=1，但 BAR1 仍只有 {0} MiB：ReBAR 没有生效（可能 BIOS 未开 Above 4G Decoding、没有 8 GiB 对齐的空闲 MMIO 空间，或本次开机 EFI 没跑）。原 BAR 不受影响；不需要 ReBAR 可重跑安装器取消勾选。" -f $bar1MiB)
        }
    }
}
$mediaList = @()
foreach ($d in 'nvcuvid.dll', 'nvEncodeAPI64.dll') {
    if (Test-Path -LiteralPath (Join-Path $env:SystemRoot ("System32\" + $d))) { $mediaList += ($d + '=有') } else { $mediaList += ($d + '=缺失') }
}
Info ("媒体引擎用户态: " + ($mediaList -join ' ') + "（EFI 已清 NVDEC/NVENC/VIDEO 禁用熔丝影子）")
if ($script:PrevLogText -and ([string]$script:PrevLogText -match 'FLR=gen3-stage')) {
    $p3 = @([string]$script:PrevLogText -split "`r?`n" | Where-Object { $_ -match 'FLR=gen3-stage|CMPUNLOCKER-GEN3STAGE|CMPUNLOCKER-FUSE: RESULT|FUSE_GATE XVE_B|FUSE_GATE XP3G' } | ForEach-Object { $_.Trim() })
    Info ("EFI Gen3 阶段日志 (" + $script:PrevLogName + "): " + (($p3 | Select-Object -Last 3) -join '  ||  '))
    if ([string]$script:PrevLogText -match 'CMPUNLOCKER-FLR: POST_GEN3 FAILED') {
        Manual 'EFI Gen3 阶段的 post-Gen3 FLR 失败（日志 POST_GEN3 FAILED）：EFI 会退回固件直接启动 Windows（本次没有显示解锁）；请把诊断报告发给作者，或用安装器取消 EFI Gen3 阶段后重装（-NoEfiGen3）。'
    }
} elseif ($gen3Txt -eq 'CMP40HX_EFI_GEN3_V1=1') {
    Info 'GEN3.CFG=1，但最近两份 EFI 日志里没看到 Gen3 阶段标记（可能还没重启，或 ESP 上的 EFI 仍是旧版；重装并重启后再看）。'
}
if ($script:NewestLogText -and ($gen3Txt -eq 'CMP40HX_EFI_GEN3_V1=1')) {
    $nlt = [string]$script:NewestLogText
    if ($nlt -match 'CMPUNLOCKER-FUSE: RESULT[^\r\n]*LCAP=00453d0[3-9a-fA-F][^\r\n]*gpu_tls=true[^\r\n]*port_tls=true') {
        Info '本次开机显示阶段日志: Gen3 策略/TLS 已生效（LCAP 已是 Gen3 能力，gpu_tls=true port_tls=true）——EFI 阶段已把 GPU/根端口链路公告为 Gen3 能力；实际链路速度由 Windows 任务/驱动训练（见 gen3-set.log）。'
    } elseif ($nlt -match 'CMPUNLOCKER-FUSE: RESULT[^\r\n]*gpu_tls=true') {
        Info '本次开机显示阶段日志: gpu_tls=true 但 LCAP 还不是 Gen3 能力（XVE 策略可能没写进去）；Gen3 由 Windows 任务兜底。'
    } else {
        Info '本次开机显示阶段日志: Gen3 策略未在显示阶段生效（gpu_tls=false）；Gen3 由 Windows 任务兜底（若 RM 也只给 Gen1/Gen2，请把报告发给作者）。'
    }
}

# ============================================================
Sec '4. 计划任务'
$ourTasks = @('CMP30HX-DisplayBootNext', 'CMP30HX-Gen3Speed', 'CMP30HX-BootHealth', 'CMP30HX-MaxPerf', 'CMP30HX-DumpResume')
$autoPs1 = Join-Path $InstallDir 'display_autostart.ps1'
$gen3Exe = Join-Path $InstallDir 'CMP30HX-Gen3Set.exe'
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
$gen3WakeSub = '<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name="Microsoft-Windows-Power-Troubleshooter"] and EventID=1]]</Select></Query></QueryList>'
$gen3Wake = $null
try {
    $gen3Wake = New-CimInstance -ClassName MSFT_TaskEventTrigger -Namespace root/Microsoft/Windows/TaskScheduler -Property @{ Enabled = $true; Subscription = $gen3WakeSub } -ClientOnly
    if ($gen3Wake) { $gen3Wake.PSObject.TypeNames.Insert(0, 'Microsoft.Management.Infrastructure.CimInstance#MSFT_TaskTrigger') }
} catch { $gen3Wake = $null }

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
        $t2 = New-ScheduledTaskTrigger -AtStartup; $t2.Delay = 'PT10S'
        $t3 = New-ScheduledTaskTrigger -AtStartup; $t3.Delay = 'PT45S'
        $t4 = New-ScheduledTaskTrigger -AtLogOn; $t4.Delay = 'PT5S'
        $t5 = New-ScheduledTaskTrigger -AtLogOn; $t5.Delay = 'PT60S'
        $trg5 = @($t1, $t2, $t3, $t4, $t5); if ($gen3Wake) { $trg5 += $gen3Wake }
        Register-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -Action $a -Trigger $trg5 -Principal $principal -Settings $settings -Force -Description 'CMP 30HX PCIe Gen3 link setter (RM BUS_SET_PCIE_SPEED 3; falls back to Gen2)' | Out-Null
        Fixed '重新注册计划任务 CMP30HX-Gen3Speed（含 --fallback-gen2 + 6 个触发器：开机 0/10/45s、登录 5/60s、唤醒重训）'
    } elseif ($t.State -eq 'Disabled') {
        Enable-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -ErrorAction SilentlyContinue | Out-Null; Fixed '重新启用计划任务 CMP30HX-Gen3Speed'
    } else {
        $acts = @($t.Actions | ForEach-Object { ($_.Execute + ' ' + $_.Arguments) }) -join ' '
        if ($acts -match '--gen\s+2\b') {
            Info 'CMP30HX-Gen3Speed: 已注册且启用（Gen2 模式，保留 set_pcie_gen.ps1 的设置）'
        } elseif ($acts -notmatch 'fallback-gen2') {
            $a = New-ScheduledTaskAction -Execute $gen3Exe -Argument '--gen 3 --wait 120 --fallback-gen2'
            try { Set-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -Action $a -ErrorAction Stop | Out-Null; Fixed '更新 CMP30HX-Gen3Speed 任务参数：Gen3 不行时自动回退 Gen2（--fallback-gen2）' } catch { Manual ('更新 CMP30HX-Gen3Speed 任务参数失败: ' + $_.Exception.Message) }
        } else { Info 'CMP30HX-Gen3Speed: 已注册且启用（正常）' }
        # Ensure the fast/slow retry triggers exist (boot 0/10/45s, logon 5/60s, wake).
        # Older installs had boot+45s and logon+15s/60s only.
        try {
            $delays = @($t.Triggers | ForEach-Object { try { [string]$_.Delay } catch { '' } })
            $has10 = ($delays -contains 'PT10S')
            $has45 = ($delays -contains 'PT45S')
            $has5 = ($delays -contains 'PT5S')
            $has60 = ($delays -contains 'PT60S') -or ($delays -contains 'PT1M')
            $hasWake = (@($t.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskEventTrigger' }).Count -gt 0)
            if ((-not $has10) -or (-not $has45) -or (-not $has5) -or (-not $has60) -or (-not $hasWake)) {
                $t1 = New-ScheduledTaskTrigger -AtStartup
                $t2 = New-ScheduledTaskTrigger -AtStartup; $t2.Delay = 'PT10S'
                $t3 = New-ScheduledTaskTrigger -AtStartup; $t3.Delay = 'PT45S'
                $t4 = New-ScheduledTaskTrigger -AtLogOn; $t4.Delay = 'PT5S'
                $t5 = New-ScheduledTaskTrigger -AtLogOn; $t5.Delay = 'PT60S'
                $trg6 = @($t1, $t2, $t3, $t4, $t5); if ($gen3Wake) { $trg6 += $gen3Wake }
                Set-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -Trigger $trg6 -ErrorAction Stop | Out-Null
                Fixed '更新 CMP30HX-Gen3Speed 触发器：开机 0/10/45s + 登录 5/60s + 睡眠唤醒后重训（6 个）'
            }
        } catch { }
    }
} catch { Manual ('CMP30HX-Gen3Speed 检查/修复失败: ' + $_.Exception.Message) }

# BootHealth task
try {
    $bht = Get-ScheduledTask -TaskName 'CMP30HX-BootHealth' -ErrorAction SilentlyContinue
    $bhScript = Join-Path $InstallDir 'boot_health.ps1'
    if (-not (Test-Path -LiteralPath $bhScript)) { Info '没有 boot_health.ps1，跳过 CMP30HX-BootHealth（重跑安装器可补齐）' }
    elseif (-not $bht) {
        $bha = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $bhScript)
        $bhtr = New-ScheduledTaskTrigger -AtStartup; $bhtr.Delay = 'PT70S'
        $bhs = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
        Register-ScheduledTask -TaskName 'CMP30HX-BootHealth' -Action $bha -Trigger $bhtr -Principal $principal -Settings $bhs -Force -Description 'CMP 30HX boot health log (work\boot-health.log)' | Out-Null
        Fixed '重新注册计划任务 CMP30HX-BootHealth（开机健康记录）'
    } elseif ($bht.State -eq 'Disabled') {
        Enable-ScheduledTask -TaskName 'CMP30HX-BootHealth' -ErrorAction SilentlyContinue | Out-Null; Fixed '重新启用计划任务 CMP30HX-BootHealth'
    } else { Info 'CMP30HX-BootHealth: 已注册且启用（正常）' }
} catch { Manual ('CMP30HX-BootHealth 检查/修复失败: ' + $_.Exception.Message) }

# CMP30HX-PowerLimit (if power_mode.ps1 saved a TargetLimitW, keep the boot+45s task)
try {
    $plbFile = Join-Path $InstallDir 'power-limit-before.json'
    $plScript = Join-Path $InstallDir 'power_mode.ps1'
    if ((Test-Path -LiteralPath $plbFile) -and (Test-Path -LiteralPath $plScript)) {
        $plb = $null
        try { $plb = Get-Content -LiteralPath $plbFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        if ($plb -and $null -ne $plb.TargetLimitW) {
            $plt = Get-ScheduledTask -TaskName 'CMP30HX-PowerLimit' -ErrorAction SilentlyContinue
            if (-not $plt) {
                $pla = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Apply' -f $plScript)
                $pltr = New-ScheduledTaskTrigger -AtStartup; $pltr.Delay = 'PT45S'
                $pls = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
                Register-ScheduledTask -TaskName 'CMP30HX-PowerLimit' -Action $pla -Trigger $pltr -Principal $principal -Settings $pls -Force -Description 'Apply CMP 30HX power limit saved in power-limit-before.json (boot +45s)' | Out-Null
                Fixed ("重新注册计划任务 CMP30HX-PowerLimit（开机自动保持功率墙 {0} W）" -f $plb.TargetLimitW)
            } elseif ($plt.State -eq 'Disabled') {
                Enable-ScheduledTask -TaskName 'CMP30HX-PowerLimit' -ErrorAction SilentlyContinue | Out-Null; Fixed '重新启用计划任务 CMP30HX-PowerLimit'
            } else { Info ("CMP30HX-PowerLimit: 已注册且启用（开机自动保持 {0} W）" -f $plb.TargetLimitW) }
        }
    }
} catch { }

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
Sec '5. 立刻尝试调整 PCIe 链路（默认 Gen3，失败回退 Gen2；Gen2 模式由 set_pcie_gen.ps1 设置）'
if (Test-Path -LiteralPath $gen3Exe) {
    try {
        $genMode = '3'
        $genNowArgs = @('--gen', '3', '--wait', '20', '--fallback-gen2')
        try {
            $gt = Get-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -ErrorAction SilentlyContinue
            if ($gt) {
                $ga = @($gt.Actions | ForEach-Object { $_.Arguments }) -join ' '
                if ($ga -match '--gen\s+2\b') { $genMode = '2'; $genNowArgs = @('--gen', '2', '--wait', '20') }
            }
        } catch { }
        $alreadyGen3 = $false
        if ($genMode -eq '2') {
            $st = & $gen3Exe --status 2>&1 | Out-String
            if ($st -match 'cur=Gen3') { $alreadyGen3 = $true }
        }
        if ($alreadyGen3) {
            Info '链路当前已是 Gen3；set_pcie_gen.ps1 的 Gen2 模式会在下次重启后生效（RM 不支持在线降级 Gen3→Gen2）。'
        } else {
        $o = & $gen3Exe @genNowArgs 2>&1 | Out-String
        $code = $LASTEXITCODE
        foreach ($ln in (($o -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 5)) { Info ("  " + $ln.Trim()) }
        if ($code -eq 0 -and ($o -match 'falling back to Gen2|OK Gen2 active')) { Fixed 'Gen3 不可用，已回退把 PCIe 设为 Gen2 x16（约 6 GB/s）' }
        elseif ($code -eq 0 -and $genMode -eq '2') { Fixed '已把 PCIe 链路设为 Gen2 x16（约 6 GB/s；set_pcie_gen.ps1 的 Gen2 模式）' }
        elseif ($code -eq 0) { Fixed '已通过 CMP30HX-Gen3Set.exe 把 PCIe 链路设到 Gen3 x16' }
        elseif (($o -match 'cur=Gen1[^\r\n]*max=Gen3') -or ($o -match 'max=Gen3[^\r\n]*cur=Gen1')) {
            Manual ("RM 显示链路能力为 Gen3（max=Gen3/cap=Gen3）但当前仍是 Gen1（Gen3Set exit=$code）：能力没问题，是 Windows 训练/请求没成功（SET_PCIE_SPEED 被拒绝 0x56/0x40、驱动未就绪或被安全软件拦截，或刚休眠恢复/省电掉速）。请重跑本工具或重启后再试，并查看 gen3-set.log 的 SET_PCIE_SPEED 返回码；若刚改过 BIOS/插槽，先彻底断电再开机。")
        }
        elseif ($o -match 'max=Gen1|limited to PCIe Gen1') {
            $bothLogs = ([string]$script:NewestLogText + "`n" + [string]$script:PrevLogText)
            $gen3Ran = ($bothLogs -match 'FLR=gen3-stage|CMPUNLOCKER-GEN3STAGE')
            if (-not $gen3Ran) {
                $lcapNote = '；注意：本次开机的 EFI 日志里没有 Gen3 阶段（日志里无 FLR=gen3-stage / GEN3STAGE；常见于旧版单阶段 EFI、GEN3.CFG=0、缺 DISPLAY.EFI 或还没重启）。先重装最新版或让 Check-And-Fix 补齐并重启，确认 EFI 日志出现 POST_GEN3 与 gpu_tls=true 后再判断插槽/BIOS——Firefly-hello 的报告就是旧单阶段 EFI 导致 RM 报 max=Gen1'
            } elseif ($bothLogs -match 'POST_GEN3 Ok') {
                $lcapNote = '；本次 EFI 日志含 Gen3 阶段且 POST_GEN3 Ok，若仍 max=Gen1/cap=Gen1，再查插槽/转接卡/BIOS（Auto/Gen3）与驱动，或旧 Gen2 方案残留（RMPcieLinkSpeed 已被本工具纠正）'
            } else {
                $lcapNote = '；本次 EFI 日志含 Gen3 阶段但未见 POST_GEN3 Ok（见报告第 4 节阶段 1 日志），先看 Gen3 阶段是否失败/被跳过，再查插槽/BIOS'
            }
            Manual ("Gen3Set exit=$code，RM 报告 max=Gen1 / cap=Gen1（先不要直接断定是硬件限制$lcapNote）。")
        }
        elseif ($o -match 'max=Gen2|limited to PCIe Gen2') {
            $bothLogs2 = ([string]$script:NewestLogText + "`n" + [string]$script:PrevLogText)
            $gen3Note2 = if ($bothLogs2 -match 'FLR=gen3-stage|CMPUNLOCKER-GEN3STAGE') { '' } else { '；注意本次开机的 EFI 日志里没有 Gen3 阶段（旧单阶段 EFI / GEN3.CFG=0 / 缺 DISPLAY.EFI / 未重启），先重装最新版并重启确认日志有 POST_GEN3 与 gpu_tls=true 再判断' }
            Manual ("Gen3Set exit=$code，RM 报告 max=Gen2 / cap=Gen2：Gen3 需要主板/插槽/延长线支持 8.0 GT/s${gen3Note2}。")
        }
        else {
            $tail = (($o -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1)
            Manual ("本次未能把 PCIe 调整到目标（Gen$genMode，Gen3Set exit=$code）：" + ([string]$tail -replace '\s+', ' ') + "（重启后开机任务会再试）")
        }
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
W '--- 省电 / 快速启动相关（Gen3 稳定性：安装器会关闭快速启动与 PCIe ASPM，卸载时恢复）'
Try-W {
    $hb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
    W ("HiberbootEnabled = " + $(if ($null -eq $hb) { '(none)' } else { $hb }) + "  (0=快速启动关闭，1=开启)")
    $pbk = 'C:\ProgramData\cmp-display\power-before-unlock.json'
    if (Test-Path -LiteralPath $pbk) { W ('power-before-unlock.json: ' + ((Get-Content -LiteralPath $pbk -Raw -ErrorAction SilentlyContinue) -replace '\s+', ' ').Trim()) } else { W 'power-before-unlock.json: (missing)' }
    $pq = RunExe "$env:SystemRoot\System32\powercfg.exe" @('/query', 'SCHEME_CURRENT', 'SUB_PCIEXPRESS', 'ASPM')
    W ((($pq -split "`r?`n") | Where-Object { $_ -match '0x[0-9a-fA-F]+|ASPM|Power Setting|电源设置' } | ForEach-Object { $_.Trim() }) -join "`r`n")
}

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
    W '--- nvidia-smi -q -d MEMORY（BAR1：启用 8 GiB ReBAR 后 Total 会明显变大）'
    W (RunExe $smi @('-q', '-d', 'MEMORY'))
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
        } else { W ("  vbios (REG_BINARY): (none)  [期望 len=327168 sha256=585ecb87...（完整 TU116 默认）或 8e958d28...（--display-only）当 VBIOS 为 90.16.58.00.21 时]") }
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
               'C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe', 'C:\ProgramData\cmp-display\display_autostart.ps1', 'C:\ProgramData\cmp-display\verify_display.ps1', 'C:\ProgramData\cmp-display\python-path.txt',
               'C:\ProgramData\cmp-display\bench_gpu.py', 'C:\ProgramData\cmp-display\set_pcie_gen.ps1', 'C:\ProgramData\cmp-display\CMP30HX-SB.cer') {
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
    W (FileInfoLine "$e\EFI\30HX\DISPLAY.EFI")
    try {
        if (Test-Path -LiteralPath "$e\EFI\30HX\BOOTX64.EFI") {
            $es = Get-AuthenticodeSignature -FilePath "$e\EFI\30HX\BOOTX64.EFI" -ErrorAction Stop
            if ($es -and $es.SignerCertificate) { W ("  BOOTX64.EFI signature: Signed  subject=" + $es.SignerCertificate.Subject + "  thumbprint=" + $es.SignerCertificate.Thumbprint + "  windowsTrust=" + $es.Status) }
            else { W '  BOOTX64.EFI signature: NotSigned' }
        }
    } catch { }
    W (FileInfoLine "$e\EFI\30HX\VBIOSDUMP.EFI")
    W (FileInfoLine "$e\EFI\40HX\TPC.CFG")
    if (Test-Path -LiteralPath "$e\EFI\40HX\TPC.CFG") { W ("  TPC.CFG content: " + ((Get-Content -LiteralPath "$e\EFI\40HX\TPC.CFG" -Raw -ErrorAction SilentlyContinue) + '').Trim()) }
    W (FileInfoLine "$e\EFI\40HX\REBAR.CFG")
    if (Test-Path -LiteralPath "$e\EFI\40HX\REBAR.CFG") { W ("  REBAR.CFG content: " + ((Get-Content -LiteralPath "$e\EFI\40HX\REBAR.CFG" -Raw -ErrorAction SilentlyContinue) + '').Trim()) }
    W (FileInfoLine "$e\EFI\40HX\GEN3.CFG")
    if (Test-Path -LiteralPath "$e\EFI\40HX\GEN3.CFG") { W ("  GEN3.CFG content: " + ((Get-Content -LiteralPath "$e\EFI\40HX\GEN3.CFG" -Raw -ErrorAction SilentlyContinue) + '').Trim()) }
    W (FileInfoLine "$e\EFI\40HX\AUDIO.CFG")
    if (Test-Path -LiteralPath "$e\EFI\40HX\AUDIO.CFG") { W ("  AUDIO.CFG content: " + ((Get-Content -LiteralPath "$e\EFI\40HX\AUDIO.CFG" -Raw -ErrorAction SilentlyContinue) + '').Trim()) }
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
            if ($logs.Count -ge 2) { $script:PrevLogFile = $logs[-2].FullName }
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
        W ("  [检查] 含 HANDOFF_READY=" + [bool]($txt -match 'HANDOFF_READY') + "  HANDOFF_OUT=" + [bool]($txt -match 'HANDOFF_OUT') + "  FLR=off=" + [bool]($txt -match 'FLR=off') + "  TPC=" + [bool]($txt -match 'CMPUNLOCKER-TPC') + "  REBAR=" + [bool]($txt -match 'CMPUNLOCKER-REBAR') + "  REBAR_ON=[" + [bool]($txt -match 'CMPUNLOCKER-REBAR: POLICY[^\r\n]*requested=true') + "]  CMPUNLOCKER-DISPLAY=" + [bool]($txt -match 'CMPUNLOCKER-DISPLAY') + "  CMP30HX-GEN3=" + [bool]($txt -match 'CMP30HX-GEN3'))
        if ($script:PrevLogFile) {
            $ptxt = ''
            try { $ptxt = Get-Content -LiteralPath $script:PrevLogFile -Raw -ErrorAction SilentlyContinue } catch { }
            if ($ptxt -match 'FLR=gen3-stage|CMPUNLOCKER-GEN3STAGE') {
                W ("  [检查] 上一份日志 " + [System.IO.Path]::GetFileName($script:PrevLogFile) + " 含 Gen3 阶段: GEN3STAGE=True  gpu_tls=" + [bool]($ptxt -match 'gpu_tls=true') + "  port_tls=" + [bool]($ptxt -match 'port_tls=true') + "  READY=" + [bool]($ptxt -match 'CMPUNLOCKER-GEN3STAGE: READY'))
            }
        }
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
$ourTasks = @('CMP30HX-DisplayBootNext', 'CMP30HX-Gen3Speed', 'CMP30HX-BootHealth', 'CMP30HX-MaxPerf', 'CMP30HX-DumpResume')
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
W '--- Windows 事件日志（最近 48 小时 WHEA / PCIe 相关警告与错误，最多 10 条；Kernel-PnP 仅保留 10DE/PCI 设备）'
Try-W {
    $evs = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddHours(-48); Level = 1,2,3 } -ErrorAction SilentlyContinue | Where-Object { ($_.ProviderName -match 'WHEA-Logger|^pci$|Microsoft-Windows-PCI') -or (($_.ProviderName -match 'Kernel-PnP') -and ([string]$_.Message -match '10DE|2189|PCI\\VEN')) } | Select-Object -First 10)
    $script:PcieEvents = $evs.Count
    if ($evs.Count -eq 0) { W '(none)' }
    else {
        foreach ($e in $evs) {
            $msg = ([string]$e.Message) -replace '\s+', ' '
            if ($msg.Length -gt 320) { $msg = $msg.Substring(0, 320) + '...' }
            W ("{0} [{1}] {2} (ID {3}, Level {4}): {5}" -f $e.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'), $e.ProviderName, $e.LevelDisplayName, $e.Id, $e.Level, $msg)
        }
    }
}
W '--- C:\ProgramData\cmp-display\work\boot-health.log (最近 10 行)'
Try-W {
    if (Test-Path -LiteralPath 'C:\ProgramData\cmp-display\work\boot-health.log') { W (Get-Content -LiteralPath 'C:\ProgramData\cmp-display\work\boot-health.log' -Tail 10 -ErrorAction SilentlyContinue | Out-String) } else { W '(missing; 下次开机后由 CMP30HX-BootHealth 生成)' }
}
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
W ''
W '--- bench_gpu.py（FP32 跑分 + 媒体 DLL / BAR1 自检，约 2 秒）'
Try-W {
    $bench = Join-Path $InstallDir 'bench_gpu.py'
    if (-not (Test-Path -LiteralPath $bench)) { $bench = Join-Path $PSScriptRoot 'bench_gpu.py' }
    $py2 = $null
    foreach ($c in @((Join-Path $InstallDir 'python\python.exe'))) { if (Test-Path -LiteralPath $c) { $py2 = $c; break } }
    if (-not $py2) {
        $pf = Join-Path $InstallDir 'python-path.txt'
        if (Test-Path -LiteralPath $pf) { $s = ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim(); if ($s -and (Test-Path -LiteralPath $s)) { $py2 = $s } }
    }
    if (-not $py2) { $cmd = Get-Command python.exe -ErrorAction SilentlyContinue; if ($cmd) { $py2 = $cmd.Source } }
    if ($py2 -and (Test-Path -LiteralPath $bench)) {
        $bo = & $py2 $bench 2 2>&1 | Out-String
        W $bo.TrimEnd()
        W ("bench exit=" + $LASTEXITCODE)
    } else { W '未找到 python 或 bench_gpu.py，跳过' }
}

# ============================================================
RSec '9. 自动判读（仅供参考，最终以日志为准）'
Try-W {
    # Secure Boot
    try { $sb2 = Confirm-SecureBootUEFI -ErrorAction Stop; if ($sb2) { W '· Secure Boot = 开启：EFI 必须已用证书签名且该证书已在 BIOS db 中，否则会被固件拦截；未自签请关闭 Secure Boot，或重跑安装器勾选自签并把 C:\ProgramData\cmp-display\CMP30HX-SB.cer 加入 BIOS Authorized Signatures (db)。' } else { W '· Secure Boot = 关闭（正常）。' } } catch { W '· Secure Boot 状态读取失败（可能是 Legacy 启动）。' }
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
        $ck3 = $null
        Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.PSChildName -match '^\d{4}$') {
                $pp3 = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
                if ($pp3 -and (($pp3.MatchingDeviceId -match 'VEN_10DE&DEV_2189') -or ($pp3.DriverDesc -match '30HX|2189'))) { $ck3 = $pp3 }
            }
        }
        if ($ck3) {
            $pls = $ck3.RMPcieLinkSpeed
            if ($null -eq $pls) { W '· RMPcieLinkSpeed = (none)（期望 5；缺失时 RM 可能不启用 Gen3 策略，Check-And-Fix 会自动补齐）。' }
            elseif (([int64]$pls -band 0xFFFFFFFF) -eq 2147483657) { W ('· RMPcieLinkSpeed = 0x{0:x8}（旧 Gen2 方案/越南 Gen2 的锁速值；期望 5，Check-And-Fix 会自动纠正）。' -f ([int64]$pls -band 0xFFFFFFFF)) }
            elseif ([int64]$pls -ne 5) { W ('· RMPcieLinkSpeed = ' + $pls + '（期望 5）。') }
        }
    } catch { }
    try {
        if ($null -ne $script:PcieEvents) {
            if ($script:PcieEvents -gt 0) { W ('· 最近 48 小时系统日志有 ' + $script:PcieEvents + ' 条 WHEA / PCIe 相关警告或错误（见第 7 节）：若伴随闪屏/黑屏/掉卡，可能 Gen3 链路信号不稳（可检查插槽/延长线，或用 set_pcie_gen.ps1 -Gen 2 切 Gen2 对照）。') }
            else { W '· 最近 48 小时没有 WHEA / PCIe 相关警告或错误。' }
        }
    } catch { }
    try {
        $gg = Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_2189' } | Select-Object -First 1
        if ($gg) {
            if ($gg.Status -ne 'OK') { W ("· 30HX 设备状态 = " + $gg.Status + "（驱动未正常加载，可能为 Code 43；EFI 解锁仍可能已成功，先修驱动）。") }
            else { W '· 30HX 设备状态 = OK。' }
        } else { W '· 未找到在线的 30HX（10de:2189）显示设备。' }
    } catch { }
    try {
        $rbCfgTxt = if ($rebarTxt) { $rebarTxt } else { '(missing=off)' }
        $rbLog = ''
        if ($script:NewestLogText) {
            $rm = [regex]::Matches([string]$script:NewestLogText, 'CMPUNLOCKER-REBAR: ([^\r\n]+)')
            if ($rm.Count -gt 0) { $rbLog = (($rm | ForEach-Object { $_.Groups[1].Value.Trim() } | Select-Object -Last 2) -join ' || ') }
        }
        $bar1Txt = ''
        if ($script:SmiText) {
            $mm = [regex]::Match($script:SmiText, 'BAR1 Memory Usage\s*\r?\n\s*Total\s*:\s*(\d+)\s*MiB')
            if ($mm.Success) {
                $b1 = [int]$mm.Groups[1].Value
                $bar1Txt = "；BAR1=" + $b1 + " MiB" + $(if ($b1 -ge 1024) { '（8 GiB ReBAR 已生效）' } else { '（未生效/未启用）' })
            }
        }
        W ("· ReBAR: REBAR.CFG=" + $rbCfgTxt + $bar1Txt + $(if ($rbLog) { "；EFI 日志: " + $rbLog } else { "" }))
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
