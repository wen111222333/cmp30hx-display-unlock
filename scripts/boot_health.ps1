# CMP 30HX boot health log: appends one line per boot to work\boot-health.log
# (EFI log status, HANDOFF_READY, Display Attached/Active, PCIe link, SM count).
# Run at startup by the SYSTEM task CMP30HX-BootHealth (delay ~70 s) or manually:
#   powershell -ExecutionPolicy Bypass -File scripts\boot_health.ps1
# Read-only for the GPU; temporarily mounts the ESP only to read the newest EFI log.
$ErrorActionPreference = 'SilentlyContinue'
$InstallDir = 'C:\ProgramData\cmp-display'
$logFile = Join-Path $InstallDir 'work\boot-health.log'

$boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
if (-not $boot) { $boot = Get-Date }

# --- newest EFI log (mount ESP temporarily if needed) ---
$espLetter = $null; $mountedByUs = $false
foreach ($d in 'Q','R','S','T','W','V','U') { if (Test-Path -LiteralPath "${d}:\EFI\40HX\LOGS") { $espLetter = $d; break } }
if (-not $espLetter) {
    foreach ($d in 'W','V','U','T','S','R','Q') {
        if (Test-Path -LiteralPath "${d}:\") { continue }
        & mountvol.exe "${d}:" /S 2>$null | Out-Null
        Start-Sleep -Milliseconds 500
        if (Test-Path -LiteralPath "${d}:\EFI") { $espLetter = $d; $mountedByUs = $true; break }
        if (Test-Path -LiteralPath "${d}:\") { & mountvol.exe "${d}:" /D 2>$null | Out-Null }
    }
}
$efiName = '(none)'; $efiRan = 'no'; $handoff = 'no'; $gen3Stage = 'no'; $dispRan = 'no'; $sms = ''
if ($espLetter) {
    try {
        $logsDir = "${espLetter}:\EFI\40HX\LOGS"
        if (Test-Path -LiteralPath $logsDir) {
            $newest = Get-ChildItem -LiteralPath $logsDir -Filter 'L*.LOG' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($newest) {
                $efiName = $newest.Name
                if ($newest.LastWriteTime -ge $boot.AddMinutes(-3)) { $efiRan = 'yes' }
                $txt = [string](Get-Content -LiteralPath $newest.FullName -Raw)
                if ($txt -match 'HANDOFF_READY') { $handoff = 'yes' }
                if ($txt -match 'CMPUNLOCKER-GEN3STAGE: READY') { $gen3Stage = 'yes' }
                if ($txt -match 'FUSE_DISPLAY ran=true') { $dispRan = 'yes' }
                $m = [regex]::Match($txt, 'FUSE_SHADOWS[^\r\n]*?\bsms=(\d+)')
                if ($m.Success) { $sms = $m.Groups[1].Value }
            }
        }
    } finally {
        if ($mountedByUs) { & mountvol.exe "${espLetter}:" /D 2>$null | Out-Null }
    }
}

# --- GPU state ---
$disp = ''; $drv = ''
$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (Test-Path -LiteralPath $smi) {
    $q = (& $smi --query-gpu=driver_version,display_attached,display_active --format=csv,noheader 2>$null | Select-Object -First 1 | Out-String).Trim()
    if ($q) {
        $p = @($q -split '\s*,\s*')
        if ($p.Count -ge 3) { $drv = $p[0]; $disp = ('{0}/{1}' -f $p[1], $p[2]) }
    }
}

# --- PCIe link ---
$link = 'unknown'
$gx = Join-Path $InstallDir 'CMP30HX-Gen3Set.exe'
if (Test-Path -LiteralPath $gx) {
    $st = & $gx --status 2>&1 | Out-String
    $ln = @(($st -split "`r?`n") | Where-Object { $_ -match 'cur=Gen' } | Select-Object -Last 1)
    if ($ln.Count -gt 0) {
        $m = [regex]::Match($ln[0], 'cur=Gen(\d+)\s*x(\d+)[^\]]*max=Gen(\d+)\s*x(\d+)[^\]]*cap=Gen(\d+)')
        if ($m.Success) { $link = ('Gen{0} x{1} (max Gen{2} x{3}, cap Gen{4})' -f $m.Groups[1].Value, $m.Groups[2].Value, $m.Groups[3].Value, $m.Groups[4].Value, $m.Groups[5].Value) }
        else { $link = ($ln[0] -replace '^\[[^\]]+\]\s*STATUS:\s*', '').Trim() }
    }
}

$ok = ($efiRan -eq 'yes' -and $handoff -eq 'yes' -and $disp -eq 'Yes/Enabled')
$verdict = if ($ok) { 'OK' } else { 'CHECK' }
$line = ("{0} | boot={1} | EFI={2} ran={3} HANDOFF_READY={4} Gen3Stage={5} DISPLAY={6} sms={7} | driver={8} Display={9} | Link={10} | {11}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $boot.ToString('yyyy-MM-dd HH:mm:ss'), $efiName, $efiRan, $handoff, $gen3Stage, $dispRan, $(if ($sms) { $sms } else { '?' }), $drv, $disp, $link, $verdict)
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $logFile) | Out-Null
Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
try {
    $all = @(Get-Content -LiteralPath $logFile -Encoding UTF8)
    if ($all.Count -gt 200) { $all[-200..-1] | Set-Content -LiteralPath $logFile -Encoding UTF8 }
} catch { }
Write-Output $line
