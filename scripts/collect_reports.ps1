<#
.SYNOPSIS
Collect CMP 30HX reports, logs and live status into one zip on the Desktop.
.DESCRIPTION
Used by the "收集报告" button in CMP30HX-Setup.exe; can also be run manually:
  powershell -ExecutionPolicy Bypass -File scripts\collect_reports.ps1
Output: Desktop\CMP30HX-报告包-yyyyMMdd-HHmmss.zip (or -OutDir).
Includes: newest desktop reports (检查与修复 / 诊断报告), newest work reports and
setup-gui logs, gen3-set.log, display-autostart.log, verify-last.txt,
power-before-unlock.json, live status-summary.txt and nvidia-smi.csv.
#>
param(
    [string]$OutDir = '',
    [string]$InstallDir = 'C:\ProgramData\cmp-display'
)
$ErrorActionPreference = 'Continue'
if (-not $OutDir) { $OutDir = [Environment]::GetFolderPath('Desktop') }
if (-not (Test-Path -LiteralPath $OutDir)) { $OutDir = $InstallDir }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$stage = Join-Path $env:TEMP ("CMP30HX-report-" + $stamp)
New-Item -ItemType Directory -Force -Path $stage | Out-Null
$script:count = 0
function Add-File([string]$src, [string]$name) {
    if ($src -and (Test-Path -LiteralPath $src)) {
        try { Copy-Item -LiteralPath $src -Destination (Join-Path $stage $name) -Force; $script:count++; return $true } catch { return $false }
    }
    return $false
}
function Add-Latest([string]$dir, [string]$pattern, [string]$prefix, [int]$take = 2) {
    if (-not (Test-Path -LiteralPath $dir)) { return }
    $i = 1
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter $pattern -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First $take)) {
        Add-File $f.FullName ("{0}-{1}-{2}" -f $prefix, $i, $f.Name) | Out-Null
        $i++
    }
}
# Desktop reports (newest 2 each)
Add-Latest $OutDir 'CMP30HX-检查与修复-*.txt' 'desktop-checkfix' 2
Add-Latest $OutDir 'CMP30HX-诊断报告-*.txt' 'desktop-report' 2
# Work dir reports / logs
$work = Join-Path $InstallDir 'work'
Add-Latest $work 'report-*.txt' 'work-report' 2
Add-Latest $work 'checkfix-*.txt' 'work-checkfix' 2
Add-Latest $work 'setup-gui-*.log' 'work-setup-gui' 3
Add-Latest $work 'bcd-firmware-before-*.txt' 'work-bcd' 1
# Top-level logs / files
Add-File (Join-Path $InstallDir 'gen3-set.log') 'gen3-set.log' | Out-Null
Add-File (Join-Path $InstallDir 'display-autostart.log') 'display-autostart.log' | Out-Null
Add-File (Join-Path $InstallDir 'verify-last.txt') 'verify-last.txt' | Out-Null
Add-File (Join-Path $InstallDir 'power-before-unlock.json') 'power-before-unlock.json' | Out-Null
# Live status summary
try {
    $ss = Join-Path $PSScriptRoot 'status_summary.ps1'
    if (-not (Test-Path -LiteralPath $ss)) { $ss = Join-Path $InstallDir 'status_summary.ps1' }
    if (Test-Path -LiteralPath $ss) {
        $so = & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "[Console]::OutputEncoding=[Text.Encoding]::UTF8; & '$($ss.Replace("'", "''"))'" 2>&1 | Out-String
        Set-Content -LiteralPath (Join-Path $stage 'status-summary.txt') -Value $so -Encoding UTF8
        $script:count++
    }
} catch { }
# nvidia-smi excerpt
try {
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (Test-Path -LiteralPath $smi) {
        $q = & $smi --query-gpu=name,driver_version,vbios_version,display_attached,display_active,pstate,clocks.current.graphics,clocks.max.graphics,power.draw,power.limit,temperature.gpu,utilization.gpu,memory.used,memory.total --format=csv 2>&1 | Out-String
        Set-Content -LiteralPath (Join-Path $stage 'nvidia-smi.csv') -Value $q -Encoding UTF8
        $script:count++
    }
} catch { }
$zip = Join-Path $OutDir ("CMP30HX-报告包-" + $stamp + ".zip")
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue }
try {
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force -ErrorAction Stop
} catch {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip)
}
Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
if (Test-Path -LiteralPath $zip) {
    Write-Host ("[+] 已生成报告包（{0} 个文件）: {1}  ({2} 字节)" -f $script:count, $zip, (Get-Item -LiteralPath $zip).Length)
    Write-Host '    把这个 zip 发给作者即可（包含桌面报告、work 日志、gen3-set.log、verify-last.txt、状态一览等）。'
    exit 0
} else {
    Write-Host '[!] 生成报告包失败'
    exit 1
}
