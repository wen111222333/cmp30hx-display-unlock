# CMP 30HX display unlock: SYSTEM AtStartup task (CMP30HX-DisplayBootNext).
# Re-arms one-shot BootNext so the next boot runs the NOFLR display EFI
# (\EFI\30HX\BOOTX64.EFI), which unlocks the GPU state and chainloads Windows.
# This script does NO GPU writes; it only sets UEFI NVRAM variables.
$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
$log = Join-Path $here 'display-autostart.log'
function Log($m) { try { Add-Content -LiteralPath $log -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) -Encoding UTF8 } catch {} }

$py = $null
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
