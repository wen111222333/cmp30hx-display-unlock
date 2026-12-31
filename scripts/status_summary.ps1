# CMP 30HX quick status summary (full by default; -Compact for the GUI status card).
#   powershell -ExecutionPolicy Bypass -File scripts\status_summary.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\status_summary.ps1 -Compact
# Read-only: does not change any setting.
param([switch]$Compact)
$ErrorActionPreference = 'SilentlyContinue'

# 1. PnP device
$devName = ''; $devStatus = ''; $devProb = ''
$g = Get-PnpDevice -Class Display -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_2189' } | Select-Object -First 1
if ($g) { $devName = [string]$g.FriendlyName; $devStatus = [string]$g.Status; $devProb = [string]$g.ProblemCode }

# 2. nvidia-smi (driver / display / clocks / power)
$smiLine = ''; $drv = ''; $att = ''; $act = ''; $clk = ''
$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (Test-Path -LiteralPath $smi) {
    $q = (& $smi --query-gpu=driver_version,display_attached,display_active,pstate,clocks.current.graphics,power.draw,power.limit --format=csv,noheader 2>$null | Select-Object -First 1 | Out-String).Trim()
    if ($q) {
        $smiLine = '驱动/显示: ' + ($q -replace '\s*,\s*', ' | ')
        $parts = @($q -split '\s*,\s*')
        if ($parts.Count -ge 5) { $drv = $parts[0]; $att = $parts[1]; $act = $parts[2]; $clk = $parts[4] }
    }
}

# 3. Driver file signature (modified vs NVIDIA-signed)
$signerFull = ''; $signerShort = ''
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
            $signerFull = [string]$sig.SignerCertificate.Subject
            if ($signerFull -match 'O=NVIDIA|CN=NVIDIA') { $signerShort = 'NVIDIA 原签（本显示解锁未在原签驱动上跑通，可能 Code 43）' }
            elseif ($signerFull -match 'Atheros') { $signerShort = '修改版（Atheros 改签）' }
            else { $signerShort = '修改版（非 NVIDIA 原签）' }
        } else { $signerFull = '(unsigned)'; $signerShort = '无签名' }
    }
} catch { }

# 4. PCIe link via CMP30HX-Gen3Set.exe --status
$linkLine = ''; $linkShort = ''
$gx = Join-Path $PSScriptRoot 'CMP30HX-Gen3Set.exe'
if (-not (Test-Path -LiteralPath $gx)) { $gx = 'C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe' }
if (Test-Path -LiteralPath $gx) {
    $st = & $gx --status 2>&1 | Out-String
    $ln = @(($st -split "`r?`n") | Where-Object { $_ -match 'cur=Gen' } | Select-Object -Last 1)
    if ($ln.Count -gt 0) {
        $linkLine = 'PCIe 链路: ' + $ln[0].Trim()
        $mCur = [regex]::Match($ln[0], 'cur=Gen(\d+)\s*x(\d+)')
        $mMax = [regex]::Match($ln[0], 'max=Gen(\d+)\s*x(\d+)')
        $mCap = [regex]::Match($ln[0], 'cap=Gen(\d+)')
        if ($mCur.Success) {
            $linkShort = ('Gen{0} x{1}' -f $mCur.Groups[1].Value, $mCur.Groups[2].Value)
            if ($mMax.Success -and $mCap.Success) { $linkShort += ('（max Gen{0} / cap Gen{1}）' -f $mMax.Groups[1].Value, $mCap.Groups[1].Value) }
            elseif ($mMax.Success) { $linkShort += ('（max Gen{0}）' -f $mMax.Groups[1].Value) }
        } else { $linkShort = $ln[0].Trim() }
    } else {
        $lastLine = (($st -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 1)
        $linkLine = 'PCIe 链路: ' + $(if ($lastLine) { $lastLine.Trim() } else { '读取失败' })
        $linkShort = '读取失败'
    }
} else {
    $linkLine = 'PCIe 链路: 未找到 CMP30HX-Gen3Set.exe'
}

# 5. Power settings (Fast Startup / PCIe ASPM)
$hb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled).HiberbootEnabled
$pq = (& (Join-Path $env:SystemRoot 'System32\powercfg.exe') /query SCHEME_CURRENT SUB_PCIEXPRESS ASPM 2>$null | Out-String)
$ac = if ($pq -match '(?:当前交流电源设置索引|Current AC Power Setting Index)[^\r\n]*0x([0-9a-fA-F]+)') { $Matches[1] } else { '?' }
$dc = if ($pq -match '(?:当前直流电源设置索引|Current DC Power Setting Index)[^\r\n]*0x([0-9a-fA-F]+)') { $Matches[1] } else { '?' }
$hbTxt = if ($null -eq $hb) { '(none)' } else { [string]$hb }
$pbk = 'C:\ProgramData\cmp-display\power-before-unlock.json'
$pbExists = Test-Path -LiteralPath $pbk

# 6. Last verify_display.ps1 result
$verifyVals = @(); $verifyShort = ''
$vf = 'C:\ProgramData\cmp-display\verify-last.txt'
if (Test-Path -LiteralPath $vf) {
    $verifyVals = @(Get-Content -LiteralPath $vf -ErrorAction SilentlyContinue | Where-Object { $_ -match 'VERIFICATION|Display Active|PCIe bandwidth|GPU device' } | Select-Object -Last 4)
    $vv = [string]($verifyVals -join ' ')
    if ($vv -match 'VERIFICATION:\s*(\w+)') { $verifyShort = $Matches[1] }
    elseif ($vv) { $verifyShort = '有记录' }
}

# 7. Scheduled tasks (SYSTEM tasks need admin)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$tasksLine = $null
if ($isAdmin) {
    try {
        $t1 = Get-ScheduledTask -TaskName 'CMP30HX-DisplayBootNext' -ErrorAction SilentlyContinue
        $t2 = Get-ScheduledTask -TaskName 'CMP30HX-Gen3Speed' -ErrorAction SilentlyContinue
        $trg = if ($t2) { @($t2.Triggers).Count } else { 0 }
        $s1 = if ($t1) { [string]$t1.State } else { '未注册' }
        $s2 = if ($t2) { [string]$t2.State } else { '未注册' }
        $tasksLine = ("DisplayBootNext={0}；Gen3Speed={1}（触发器 {2} 个）" -f $s1, $s2, $trg)
    } catch { }
}

if ($Compact) {
    $out = New-Object System.Collections.Generic.List[string]
    if ($devName) {
        $extra = if ($devProb) { ', ProblemCode=' + $devProb } else { '' }
        $out.Add(("设备   {0}  [{1}{2}]" -f $devName, $devStatus, $extra))
    } else { $out.Add('设备   未找到在线 30HX (10de:2189)') }
    if ($smiLine) { $out.Add(("驱动   {0} · {1} · 显示 {2}/{3}{4}" -f $drv, $signerShort, $att, $act, $(if ($clk) { ' · ' + $clk } else { '' }))) }
    else { $out.Add('驱动   nvidia-smi 无法通信（驱动未加载 / 设备异常；EFI 解锁可能仍已成功）') }
    $out.Add('链路   ' + $(if ($linkShort) { $linkShort } else { '未知' }))
    $hbShort = if ($null -eq $hb) { '(none)' } elseif ([string]$hb -eq '0') { '关' } else { '开' }
    $aspShort = if (($ac -match '^(?:0+)?$') -and ($dc -match '^(?:0+)?$')) { '关' } else { "AC=0x$ac / DC=0x$dc" }
    $out.Add(("省电   快速启动 {0} · PCIe ASPM {1} · 最近自检 {2}" -f $hbShort, $aspShort, $(if ($verifyShort) { $verifyShort } else { '无记录' })))
    if ($tasksLine) { $out.Add('任务   ' + $tasksLine) }
    Write-Output ($out -join "`r`n")
    exit 0
}

# ---------- full output ----------
$lines = New-Object System.Collections.Generic.List[string]
if ($devName) {
    $extra = if ($devProb) { ', ProblemCode=' + $devProb } else { '' }
    $lines.Add(("设备    : {0}  [{1}{2}]" -f $devName, $devStatus, $extra))
} else { $lines.Add('设备    : 未找到在线 30HX (10de:2189)') }
if ($smiLine) { $lines.Add($smiLine) } else { $lines.Add('驱动/显示: nvidia-smi 无法通信（驱动未加载 / 设备异常；EFI 解锁可能仍已成功）') }
if ($signerFull -and $signerFull -ne '(unsigned)') { $lines.Add('驱动签名: ' + $signerFull + '（' + $signerShort + '）') }
elseif ($signerFull -eq '(unsigned)') { $lines.Add('驱动签名: (无签名)') }
if ($linkLine) { $lines.Add($linkLine) }
$pbTxt = if ($pbExists) { '；已保存原值 power-before-unlock.json' } else { '' }
$lines.Add(("省电设置: 快速启动 HiberbootEnabled={0}（0=关）；PCIe ASPM AC=0x{1} / DC=0x{2}（0=关闭）{3}" -f $hbTxt, $ac, $dc, $pbTxt))
if ($verifyVals.Count -gt 0) { $lines.Add('最近自检: ' + (($verifyVals | ForEach-Object { $_.Trim() }) -join ' | ')) }
else { $lines.Add('最近自检: (没有 verify-last.txt；安装并重启后可运行 verify_display.ps1 / bench_gpu.py)') }
if ($isAdmin) { $lines.Add('计划任务: ' + $(if ($tasksLine) { $tasksLine } else { '(读取失败)' })) }
else { $lines.Add('计划任务: (非管理员运行，无法读取 SYSTEM 任务；请用管理员 PowerShell / GUI 查看)') }
Write-Output ($lines -join "`r`n")
