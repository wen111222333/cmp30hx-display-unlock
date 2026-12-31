<#
.SYNOPSIS
Set the CMP 30HX power limit (125 W default / 145 W max) or restore the original.
.DESCRIPTION
Uses nvidia-smi -pl. The first change stores the pre-change limit in
C:\ProgramData\cmp-display\power-limit-before.json. -Restore puts the original
limit back (uninstall_display.ps1 and emergency_restore.ps1 also do this).
  -Status            only print current / default / min / max power limits
  -Limit 125 | 145   apply a power limit
  -Restore           restore the saved original limit (removes the saved file)
.EXAMPLE
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Status
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Limit 145
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Restore
#>
param(
    [ValidateSet(125, 145)][int]$Limit = 0,
    [switch]$Status,
    [switch]$Restore,
    [string]$InstallDir = 'C:\ProgramData\cmp-display'
)
$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $q = { param($s) '"' + ($s -replace '"', '\"') + '"' }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (& $q $PSCommandPath))
    if ($Status) { $argList += '-Status' }
    if ($Restore) { $argList += '-Restore' }
    if ($Limit -gt 0) { $argList += @('-Limit', [string]$Limit) }
    if ($InstallDir -ne 'C:\ProgramData\cmp-display') { $argList += @('-InstallDir', (& $q $InstallDir)) }
    $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -PassThru -Wait
    exit $p.ExitCode
}

$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (-not (Test-Path -LiteralPath $smi)) { Write-Host '[!] 找不到 nvidia-smi.exe'; exit 1 }
$backup = Join-Path $InstallDir 'power-limit-before.json'

if ($Status -or ($Limit -eq 0 -and -not $Restore)) {
    Write-Host '[+] 当前功率设置:'
    $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $smi --query-gpu=name,power.draw,power.limit,power.default_limit,power.min_limit,power.max_limit --format=csv 2>&1 |
        ForEach-Object { Write-Host ('    ' + ([string]$_)) }
    $ErrorActionPreference = $prevEap
    if (Test-Path -LiteralPath $backup) {
        Write-Host ('[i] 已保存的原值记录: ' + ((Get-Content -LiteralPath $backup -Raw -Encoding UTF8) -replace '\s+', ' '))
    }
    exit 0
}

if ($Restore) {
    $target = $null
    if (Test-Path -LiteralPath $backup) {
        try {
            $b = Get-Content -LiteralPath $backup -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $b.OriginalLimitW) { $target = [int]$b.OriginalLimitW }
        } catch { }
    }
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
    Write-Host ("[+] 已恢复功率墙: $target W（清除原值记录）")
    exit 0
}

# -Limit 125|145
if (-not (Test-Path -LiteralPath $InstallDir)) { New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null }
$prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$curTxt = (& $smi --query-gpu=power.limit --format=csv,noheader,nounits 2>$null | Select-Object -First 1 | Out-String).Trim()
$ErrorActionPreference = $prevEap
$curW = 0.0
if ($curTxt -match '([\d.]+)') { $curW = [double]$Matches[1] }

if (-not (Test-Path -LiteralPath $backup)) {
    $orig = if ($curW -gt 0) { [int][Math]::Round($curW) } else { 125 }
    $pb = [ordered]@{ OriginalLimitW = $orig; CapturedAt = (Get-Date).ToString('o') }
    ($pb | ConvertTo-Json) | Set-Content -LiteralPath $backup -Encoding UTF8
    Write-Host ("[+] 已保存原功率墙: $orig W -> $backup")
} else {
    Write-Host ("[i] 原值记录已存在（保留首次）: $backup")
}
if ([Math]::Abs($curW - $Limit) -lt 0.5) {
    Write-Host ("[i] 当前功率墙已是 $Limit W（无需修改）")
    exit 0
}
$prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& $smi -pl $Limit 2>&1 | ForEach-Object { Write-Host ('    ' + ([string]$_)) }
$code = $LASTEXITCODE
$after = (& $smi --query-gpu=power.limit --format=csv,noheader 2>$null | Select-Object -First 1 | Out-String).Trim()
$ErrorActionPreference = $prevEap
if ($code -ne 0) { Write-Host ("[!] 设置功率墙失败（nvidia-smi -pl $Limit exit=$code）"); exit $code }
Write-Host ("[+] 功率墙已设为 $Limit W（当前: $after）；-Restore 可恢复原值")
exit 0
