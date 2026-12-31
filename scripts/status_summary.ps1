# CMP 30HX quick status summary.
# Used by CMP30HX-Setup.exe (status panel) and can be run manually:
#   powershell -ExecutionPolicy Bypass -File scripts\status_summary.ps1
# Read-only: does not change any setting.
$ErrorActionPreference = 'SilentlyContinue'
$lines = New-Object System.Collections.Generic.List[string]

# 1. PnP device
$g = Get-PnpDevice -Class Display -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_2189' } | Select-Object -First 1
if ($g) {
    $prob = [string]$g.ProblemCode
    $st = [string]$g.Status
    $extra = if ($prob) { ', ProblemCode=' + $prob } else { '' }
    $lines.Add(("设备    : {0}  [{1}{2}]" -f $g.FriendlyName, $st, $extra))
} else {
    $lines.Add('设备    : 未找到在线 30HX (10de:2189)')
}

# 2. nvidia-smi (driver / display / clocks / power)
$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (Test-Path -LiteralPath $smi) {
    $q = (& $smi --query-gpu=driver_version,display_attached,display_active,pstate,clocks.current.graphics,power.draw,power.limit --format=csv,noheader 2>$null | Select-Object -First 1 | Out-String).Trim()
    if ($q) { $lines.Add('驱动/显示: ' + ($q -replace '\s*,\s*', ' | ')) }
    else { $lines.Add('驱动/显示: nvidia-smi 无法通信（驱动未加载 / 设备异常；EFI 解锁可能仍已成功）') }
} else { $lines.Add('驱动/显示: nvidia-smi 不存在') }

# 3. Driver file signature (modified vs NVIDIA-signed)
try {
    $img = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\nvlddmkm' -Name ImagePath).ImagePath
    if ($img) {
        if ($img -notmatch '^[A-Za-z]:') {
            $rel = $img -replace '^\\\\\?\\', ''
            $rel = $rel -replace '^\\SystemRoot\\', ''
            $img = Join-Path $env:SystemRoot $rel
        }
        $sig = Get-AuthenticodeSignature -LiteralPath $img
        if ($sig.SignerCertificate) {
            $subj = $sig.SignerCertificate.Subject
            $note = ''
            if ($subj -match 'O=NVIDIA|CN=NVIDIA') { $note = '（NVIDIA 原签；本显示解锁未在原签驱动上跑通，可能 Code 43）' }
            elseif ($subj -notmatch 'NVIDIA') { $note = '（非 NVIDIA 原签 = 修改版驱动；建议 RainCandy 621.72，其它修改版也可以）' }
            $lines.Add('驱动签名: ' + $subj + $note)
        } else {
            $lines.Add('驱动签名: (无签名)')
        }
    }
} catch { }

# 4. PCIe link via CMP30HX-Gen3Set.exe --status
$gx = Join-Path $PSScriptRoot 'CMP30HX-Gen3Set.exe'
if (-not (Test-Path -LiteralPath $gx)) { $gx = 'C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe' }
if (Test-Path -LiteralPath $gx) {
    $st = & $gx --status 2>&1 | Out-String
    $ln = @(($st -split "`r?`n") | Where-Object { $_ -match 'cur=Gen' } | Select-Object -Last 1)
    if ($ln.Count -gt 0) { $lines.Add('PCIe 链路: ' + $ln[0].Trim()) }
    else {
        $lastLine = (($st -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1)
        $lines.Add('PCIe 链路: ' + $(if ($lastLine) { $lastLine.Trim() } else { '读取失败' }))
    }
} else {
    $lines.Add('PCIe 链路: 未找到 CMP30HX-Gen3Set.exe')
}

# 5. Power settings (Fast Startup / PCIe ASPM) and saved original
$hb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled).HiberbootEnabled
$pq = (& (Join-Path $env:SystemRoot 'System32\powercfg.exe') /query SCHEME_CURRENT SUB_PCIEXPRESS ASPM 2>$null | Out-String)
$ac = if ($pq -match '(?:当前交流电源设置索引|Current AC Power Setting Index)[^\r\n]*0x([0-9a-fA-F]+)') { $Matches[1] } else { '?' }
$dc = if ($pq -match '(?:当前直流电源设置索引|Current DC Power Setting Index)[^\r\n]*0x([0-9a-fA-F]+)') { $Matches[1] } else { '?' }
$hbTxt = if ($null -eq $hb) { '(none)' } else { [string]$hb }
$pbk = 'C:\ProgramData\cmp-display\power-before-unlock.json'
$pbTxt = if (Test-Path -LiteralPath $pbk) { '；已保存原值 power-before-unlock.json' } else { '' }
$lines.Add(("省电设置: 快速启动 HiberbootEnabled={0}（0=关）；PCIe ASPM AC=0x{1} / DC=0x{2}（0=关闭）{3}" -f $hbTxt, $ac, $dc, $pbTxt))

# 6. Last verify_display.ps1 result
$vf = 'C:\ProgramData\cmp-display\verify-last.txt'
if (Test-Path -LiteralPath $vf) {
    $v = @(Get-Content -LiteralPath $vf -ErrorAction SilentlyContinue | Where-Object { $_ -match 'VERIFICATION|Display Active|PCIe bandwidth|GPU device' } | Select-Object -Last 4)
    if ($v.Count -gt 0) { $lines.Add('最近自检: ' + (($v | ForEach-Object { $_.Trim() }) -join ' | ')) }
} else {
    $lines.Add('最近自检: (没有 verify-last.txt；安装并重启后可运行 verify_display.ps1 / bench_gpu.py)')
}

# 7. Scheduled tasks (SYSTEM tasks need admin to read)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) {
    try {
        $t1 = Get-ScheduledTask -TaskName 'CMP30HX-DisplayBootNext' -ErrorAction SilentlyContinue
        $t2 = Get-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -ErrorAction SilentlyContinue
        $trg = if ($t2) { @($t2.Triggers).Count } else { 0 }
        $s1 = if ($t1) { [string]$t1.State } else { '未注册' }
        $s2 = if ($t2) { [string]$t2.State } else { '未注册' }
        $lines.Add(("计划任务: DisplayBootNext={0}；Gen3Speed={1}（触发器 {2} 个）" -f $s1, $s2, $trg))
    } catch { }
} else {
    $lines.Add('计划任务: (非管理员运行，无法读取 SYSTEM 任务；请用管理员 PowerShell / GUI 查看)')
}

$lines -join "`r`n"
