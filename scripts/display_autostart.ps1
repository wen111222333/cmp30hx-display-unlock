# CMP 30HX display unlock: SYSTEM AtStartup task (CMP30HX-DisplayBootNext).
# Re-arms one-shot BootNext so the next boot runs the NOFLR display EFI
# (\EFI\30HX\BOOTX64.EFI), which unlocks the GPU state and chainloads Windows.
# This script does NO GPU writes; it only reads the ESP EFI logs and sets UEFI
# NVRAM variables.
#
# Safety guard: if the newest EFI log on the ESP does not contain
# "HANDOFF_READY" (failed/aborted EFI run), BootNext is NOT armed so a broken
# EFI cannot loop on every boot.  After fixing the EFI, run
#   python display_bootnext_arm.py
# manually or rerun install_display.ps1 to re-arm.
#
# Log pruning: keeps the newest 20 EFI logs under \EFI\40HX\LOGS.
param(
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
$log = Join-Path $here 'display-autostart.log'
function Log($m) { try { Add-Content -LiteralPath $log -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) -Encoding UTF8 } catch {} }

$script:EspMountedLetters = @()
function Release-EspLetters {
    # Release every drive letter this run added to the ESP (including letters
    # probed while looking for the LOGS dir when it does not exist yet).
    foreach ($ml in @($script:EspMountedLetters)) {
        try {
            $p = Get-Partition -DriveLetter $ml -ErrorAction SilentlyContinue
            if ($p) { Remove-PartitionAccessPath -InputObject $p -AccessPath "${ml}:\" -ErrorAction SilentlyContinue }
        } catch {}
    }
    $script:EspMountedLetters = @()
}
function Find-EspLogDir {
    foreach ($d in @('Q:', 'R:', 'S:', 'T:')) {
        if (Test-Path -LiteralPath "$d\EFI\40HX\LOGS") { return "$d\EFI\40HX\LOGS" }
    }
    $esp = Get-Partition -ErrorAction SilentlyContinue |
        Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' } |
        Select-Object -First 1
    if (-not $esp) { return $null }
    foreach ($letter in @('Q', 'R', 'S', 'T')) {
        $existing = Get-Partition -DriveLetter $letter -ErrorAction SilentlyContinue
        if ($existing -and ($existing.DiskNumber -ne $esp.DiskNumber -or $existing.PartitionNumber -ne $esp.PartitionNumber)) { continue }
        $had = [bool](Test-Path -LiteralPath "${letter}:\")
        if (-not $had) {
            try { $esp | Add-PartitionAccessPath -AccessPath "${letter}:\" -ErrorAction SilentlyContinue | Out-Null } catch {}
            Start-Sleep -Milliseconds 300
            if (Test-Path -LiteralPath "${letter}:\") { $script:EspMountedLetters += $letter }
        }
        if (Test-Path -LiteralPath "${letter}:\EFI\40HX\LOGS") { return "${letter}:\EFI\40HX\LOGS" }
        if (-not $had) { Release-EspLetters; break }
    }
    return $null
}

$guardOk = $true
try {
    $dir = $LogDir
    if (-not $dir) { $dir = Find-EspLogDir }
    if ($dir -and (Test-Path -LiteralPath $dir)) {
        $logs = @(Get-ChildItem -LiteralPath $dir -Filter 'L*.LOG' -ErrorAction SilentlyContinue | Sort-Object Name)
        if ($logs.Count -gt 0) {
            # Prune old EFI logs, keep the newest 20.
            if ($logs.Count -gt 20) {
                $logs[0..($logs.Count - 21)] | ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } catch {} }
            }
            $latest = $logs[-1]
            $text = ''
            try { $text = Get-Content -LiteralPath $latest.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue } catch {}
            if (-not $text) { try { $text = Get-Content -LiteralPath $latest.FullName -Raw -ErrorAction SilentlyContinue } catch {} }
            if ($text -and ($text -notmatch 'HANDOFF_READY')) {
                $guardOk = $false
                Log ("SKIP arm: latest EFI log {0} has no HANDOFF_READY (failed/aborted run); BootNext left unchanged. Fix the EFI, then run display_bootnext_arm.py manually or rerun install_display.ps1." -f $latest.Name)
            }
        }
    } else {
        Log 'WARN: ESP EFI log dir not found; skipping EFI-log guard'
    }
} catch {
    Log ("WARN: EFI-log guard error: {0}" -f $_.Exception.Message)
}
# Release any drive letter this run mounted on the ESP (logs found or not).
Release-EspLetters
if (-not $guardOk) { exit 0 }

$py = $null
$pf = Join-Path $here 'python-path.txt'
if (Test-Path -LiteralPath $pf) {
    $saved = ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim()
    if ($saved -and (Test-Path -LiteralPath $saved)) { $py = $saved }
}
if (-not $py) {
    foreach ($c in @((Join-Path $here 'python\python.exe'), 'C:\ProgramData\cmp-display\python\python.exe')) {
        if (Test-Path -LiteralPath $c) { $py = $c; break }
    }
}
$cands = @(Get-ChildItem 'C:\Users\*\AppData\Local\Python\pythoncore-*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) +
         @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
         @(Get-ChildItem 'C:\Program Files\Python*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { $py = $c; break } }
if (-not $py) {
    Log 'ERROR: python.exe not found'
    exit 1
}
$out = & $py (Join-Path $here 'display_bootnext_arm.py') 2>&1
$code = $LASTEXITCODE
Log ("exit={0} :: {1}" -f $code, (($out | Out-String).Trim() -replace '\s+', ' '))
exit $code
