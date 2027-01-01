<#
.SYNOPSIS
Set the CMP 30HX power limit (125 W default / 145 W max), keep it across reboots, or restore the original.

.DESCRIPTION
Uses nvidia-smi -pl. The first change stores the pre-change limit in
C:\ProgramData\cmp-display\power-limit-before.json together with the desired
TargetLimitW; a SYSTEM scheduled task CMP30HX-PowerLimit (AtStartup +45 s)
then runs this script with -Apply on every boot to re-apply that limit.
-Restore removes the task and puts the original limit back
(uninstall_display.ps1 and emergency_restore.ps1 also do this).

  -Status            print current / default / min / max power limits, saved target and task state
  -Limit 125 | 145   apply a power limit now and keep it across reboots (registers the task)
  -Restore           remove the task, restore the saved original limit and delete the saved file
  -Apply             internal: used by CMP30HX-PowerLimit at boot (retries until the driver is ready)

.EXAMPLE
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Status
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Limit 145
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Restore
#>
param(
    [ValidateSet(125, 145)][int]$Limit = 0,
    [switch]$Status,
    [switch]$Restore,
    [switch]$Apply,
    [string]$InstallDir = 'C:\ProgramData\cmp-display'
)
$ErrorActionPreference = 'Stop'
$TaskName = 'CMP30HX-PowerLimit'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $q = { param($s) '"' + ($s -replace '"', '\"') + '"' }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (& $q $PSCommandPath))
    if ($Status) { $argList += '-Status' }
    if ($Restore) { $argList += '-Restore' }
    if ($Apply) { $argList += '-Apply' }
    if ($Limit -gt 0) { $argList += @('-Limit', [string]$Limit) }
    if ($InstallDir -ne 'C:\ProgramData\cmp-display') { $argList += @('-InstallDir', (& $q $InstallDir)) }
    $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -PassThru -Wait
    exit $p.ExitCode
}

$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (-not (Test-Path -LiteralPath $smi)) { Write-Host '[!] 找不到 nvidia-smi.exe'; exit 1 }
$backup = Join-Path $InstallDir 'power-limit-before.json'

function Read-Backup {
    if (-not (Test-Path -LiteralPath $backup)) { return $null }
    try { return (Get-Content -LiteralPath $backup -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Get-CurrentLimit {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $txt = (& $smi --query-gpu=power.limit --format=csv,noheader,nounits 2>$null | Select-Object -First 1 | Out-String).Trim()
    $ErrorActionPreference = $prev
    if ($txt -match '([\d.]+)') { return [double]$Matches[1] }
    return 0.0
}
function Register-PowerTask {
    $script = Join-Path $InstallDir 'power_mode.ps1'
    if (-not (Test-Path -LiteralPath $script) -or ((Get-Content -LiteralPath $script -Raw -ErrorAction SilentlyContinue) -notmatch '\[switch\]\$Apply')) { $script = $PSCommandPath }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Apply' -f $script)
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $trigger.Delay = 'PT45S'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force `
        -Description 'Apply CMP 30HX power limit saved in power-limit-before.json (boot +45s)' | Out-Null
}

# -Apply: called by the SYSTEM task at boot; wait for the driver then apply TargetLimitW.
if ($Apply) {
    $b = Read-Backup
    if ($null -eq $b -or $null -eq $b.TargetLimitW) { Write-Host '[i] power-limit-before.json 没有 TargetLimitW，跳过'; exit 0 }
    $target = [int]$b.TargetLimitW
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    for ($i = 1; $i -le 24; $i++) {
        $cur = Get-CurrentLimit
        if ($cur -gt 0) {
            if ([Math]::Abs($cur - $target) -lt 0.5) {
                $ErrorActionPreference = $prev
                Write-Host ("[+] 功率墙已是 {0} W（尝试 {1}）" -f $target, $i)
                exit 0
            }
            & $smi -pl $target *> $null
            Start-Sleep -Milliseconds 500
            $now = Get-CurrentLimit
            if ([Math]::Abs($now - $target) -lt 0.5) {
                $ErrorActionPreference = $prev
                Write-Host ("[+] 开机自动应用功率墙: {0} W（尝试 {1}）" -f $target, $i)
                exit 0
            }
        }
        Start-Sleep -Seconds 5
    }
    $ErrorActionPreference = $prev
    Write-Host ("[!] 开机自动应用功率墙 {0} W 失败（驱动未就绪或 nvidia-smi -pl 被拒绝）" -f $target)
    exit 1
}

if ($Status -or ($Limit -eq 0 -and -not $Restore)) {
    Write-Host '[+] 当前功率设置:'
    $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $smi --query-gpu=name,power.draw,power.limit,power.default_limit,power.min_limit,power.max_limit --format=csv 2>&1 |
        ForEach-Object { Write-Host ('    ' + ([string]$_)) }
    $ErrorActionPreference = $prevEap
    $b = Read-Backup
    if ($b) {
        Write-Host ('[i] 原值/目标记录: OriginalLimitW={0} TargetLimitW={1} CapturedAt={2}' -f $b.OriginalLimitW, $b.TargetLimitW, $b.CapturedAt)
    } else {
        Write-Host '[i] 没有 power-limit-before.json（未改过功率墙）'
    }
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($t) { Write-Host ('[i] 开机自动保持任务 {0}: State={1}  动作={2}' -f $TaskName, $t.State, (@($t.Actions | ForEach-Object { $_.Arguments }) -join ' ')) }
    else { Write-Host ('[i] 开机自动保持任务 {0}: 未注册' -f $TaskName) }
    exit 0
}

if ($Restore) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    $target = $null
    $b = Read-Backup
    if ($b -and $null -ne $b.OriginalLimitW) { $target = [int]$b.OriginalLimitW }
    if ($null -eq $target) {
        $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        $q = (& $smi --query-gpu=power.default_limit --format=csv,noheader,nounits 2>$null | Select-Object -First 1 | Out-String).Trim()
        $ErrorActionPreference = $prevEap
        if ($q -match '^\d+') { $target = [int]$q } else { $target = 125 }
    }
    $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $smi -pl $target 2>&1 | ForEach-Object { Write-Host ('    ' + ([string]$_)) }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($code -ne 0) { Write-Host ("[!] 恢复功率墙失败（nvidia-smi -pl $target exit=$code）"); exit $code }
    Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
    Write-Host ("[+] 已恢复功率墙: $target W，并移除开机自动保持任务 {0}（清除原值记录）" -f $TaskName)
    exit 0
}

# -Limit 125|145: apply now, save target and register the boot task.
if (-not (Test-Path -LiteralPath $InstallDir)) { New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null }
$curW = Get-CurrentLimit
$b = Read-Backup
if (-not $b) {
    $orig = if ($curW -gt 0) { [int][Math]::Round($curW) } else { 125 }
    $pb = [ordered]@{ OriginalLimitW = $orig; TargetLimitW = $Limit; CapturedAt = (Get-Date).ToString('o') }
    ($pb | ConvertTo-Json) | Set-Content -LiteralPath $backup -Encoding UTF8
    Write-Host ("[+] 已保存原功率墙: {0} W -> {1}" -f $orig, $backup)
} else {
    if ($null -eq $b.OriginalLimitW) { $b | Add-Member -NotePropertyName OriginalLimitW -NotePropertyValue $(if ($curW -gt 0) { [int][Math]::Round($curW) } else { 125 }) -Force }
    $b | Add-Member -NotePropertyName TargetLimitW -NotePropertyValue $Limit -Force
    $b | ConvertTo-Json | Set-Content -LiteralPath $backup -Encoding UTF8
    Write-Host ("[i] 原值记录已存在（保留首次 OriginalLimitW={0}），目标更新为 {1} W" -f $b.OriginalLimitW, $Limit)
}
if ([Math]::Abs($curW - $Limit) -lt 0.5) {
    Write-Host ("[i] 当前功率墙已是 {0} W（无需修改）" -f $Limit)
} else {
    $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $smi -pl $Limit 2>&1 | ForEach-Object { Write-Host ('    ' + ([string]$_)) }
    $code = $LASTEXITCODE
    $after = (& $smi --query-gpu=power.limit --format=csv,noheader 2>$null | Select-Object -First 1 | Out-String).Trim()
    $ErrorActionPreference = $prevEap
    if ($code -ne 0) {
        # Driver may not be ready before the first unlock reboot; the SYSTEM boot
        # task (CMP30HX-PowerLimit, boot +45s, retry) will still apply it later.
        Write-Host ("[!] 立即设置功率墙失败（nvidia-smi -pl $Limit exit=$code）；仍注册开机自动保持任务，重启后由任务重试")
    } else {
        Write-Host ("[+] 功率墙已设为 {0} W（当前: {1}）" -f $Limit, $after)
    }
}
try {
    Register-PowerTask
    Write-Host ("[+] 开机自动保持: 已注册 SYSTEM 任务 {0}（开机+45s 运行 power_mode.ps1 -Apply）" -f $TaskName)
} catch { Write-Host ('[!] 注册开机自动保持任务失败: ' + $_.Exception.Message) }
Write-Host '[i] 恢复默认 / 卸载：power_mode.ps1 -Restore（卸载与救急恢复也会移除任务并还原功率墙）'
exit 0
