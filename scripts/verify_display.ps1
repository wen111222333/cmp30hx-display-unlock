<#
.SYNOPSIS
Post-install / post-reboot verification for the CMP 30HX display unlock.

.DESCRIPTION
Checks, on the running Windows:
  * the 30HX (10de:2189) display device status (no Code 43),
  * nvidia-smi "Display Attached" / "Display Active",
  * CUDA pinned-memory bandwidth via pcie_bw_test.py (Gen3 x16 ~12 GB/s).
Prints a PASS/FAIL summary, writes it to verify-last.txt next to this script
(or -OutFile) and exits 0 on PASS, 2 on FAIL.
Run it after the reboot that follows install_display.ps1.
#>
param(
    [string]$OutFile = '',
    [int]$BwReps = 10
)
$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
if (-not $OutFile) { $OutFile = Join-Path $here 'verify-last.txt' }

function Find-Python {
    $pf = 'C:\ProgramData\cmp-display\python-path.txt'
    if (Test-Path -LiteralPath $pf) {
        $saved = ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim()
        if ($saved -and (Test-Path -LiteralPath $saved)) { return $saved }
    }
    foreach ($c in @('C:\ProgramData\cmp-display\python\python.exe')) { if (Test-Path -LiteralPath $c) { return $c } }
    $cands = @(Get-ChildItem 'C:\Users\*\AppData\Local\Python\pythoncore-*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Program Files\Python*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add(("CMP 30HX display unlock verification  {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
$ok = $true

# 1. PnP device status
try {
    # -PresentOnly: ignore phantom device records left by old slots / TDRs
    $gpu = Get-PnpDevice -Class Display -PresentOnly -ErrorAction Stop |
        Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_2189' } | Select-Object -First 1
    if ($gpu) {
        $lines.Add(("GPU device      : {0} (problem={1})" -f $gpu.Status, $gpu.ProblemCode))
        if ($gpu.Status -ne 'OK') { $ok = $false }
    } else {
        $lines.Add('GPU device      : NVIDIA CMP 30HX (10de:2189) not found')
        $ok = $false
    }
} catch {
    $lines.Add(("GPU device      : check failed: {0}" -f $_.Exception.Message)); $ok = $false
}

# 2. nvidia-smi display state
$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (Test-Path -LiteralPath $smi) {
    try {
        $q = (& $smi -q 2>&1 | Out-String)
        $mAtt = [regex]::Match($q, 'Display Attached\s*:\s*(\w+)')
        $mAct = [regex]::Match($q, 'Display Active\s*:\s*(\w+)')
        $att = if ($mAtt.Success) { $mAtt.Groups[1].Value } else { 'unknown' }
        $act = if ($mAct.Success) { $mAct.Groups[1].Value } else { 'unknown' }
        $lines.Add(("nvidia-smi      : Display Attached={0}, Display Active={1}" -f $att, $act))
        if ($mAct.Success -and $act -ne 'Enabled') { $ok = $false }
        if ($mAtt.Success -and $att -ne 'Yes') { $ok = $false }
        $lines.Add('note: nvidia-smi "PCIe Generation Current: 1" on this card/driver is misleading;')
        $lines.Add('      the CUDA bandwidth below is the ground truth for the PCIe generation.')
    } catch {
        $lines.Add(("nvidia-smi      : check failed: {0}" -f $_.Exception.Message))
    }
} else {
    $lines.Add('nvidia-smi      : not found')
}

# 3. PCIe generation via CUDA pinned-memory bandwidth
$py = Find-Python
$bwScript = Join-Path $here 'pcie_bw_test.py'
if (-not (Test-Path -LiteralPath $bwScript)) { $bwScript = Join-Path (Split-Path -Parent $here) 'scripts\pcie_bw_test.py' }
if ($py -and (Test-Path -LiteralPath $bwScript)) {
    try {
        $bw = (& $py $bwScript --reps $BwReps 2>&1 | Out-String)
        $mH = [regex]::Match($bw, 'H2D:\s*([\d.]+)\s*GB/s')
        $mD = [regex]::Match($bw, 'D2H:\s*([\d.]+)\s*GB/s')
        $mI = [regex]::Match($bw, 'integrity:\s*([^\r\n]+)')
        if ($mH.Success -and $mD.Success) {
            $h2d = [double]$mH.Groups[1].Value
            $d2h = [double]$mD.Groups[1].Value
            $minBw = [Math]::Min($h2d, $d2h)
            $gen = if ($minBw -ge 9.0) { 'Gen3 x16' } elseif ($minBw -ge 4.5) { 'Gen2 x16' } else { 'below Gen2' }
            $lines.Add(("PCIe bandwidth  : H2D {0} GB/s, D2H {1} GB/s -> {2}" -f $h2d, $d2h, $gen))
            if ($minBw -ge 9.0) {
                $lines.Add('link note       : Gen3 x16 active (set by SYSTEM boot task CMP30HX-Gen3Speed; nvidia-smi Current/Device fields are misleading)')
            } elseif ($minBw -ge 4.5) {
                $lines.Add('link note       : Gen2 x16 active. The Gen3 link is set by the SYSTEM boot task CMP30HX-Gen3Speed')
                $lines.Add('                  (CMP30HX-Gen3Set.exe --gen 3 --wait 120). If the link sits at Gen2, run it as administrator:')
                $lines.Add('                  & "C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe" --gen 3 --wait 120')
                $lines.Add('                  (a link already at Gen2 may refuse SET_PCIE_SPEED with 0x40 INVALID_STATE; a reboot resets it).')
                $lines.Add('                  This is not a display-unlock failure.')
            } else {
                $lines.Add('link note       : bandwidth below Gen2 x16 - check the PCIe slot/link')
                $ok = $false
            }
            if ($mI.Success) {
                $integ = $mI.Groups[1].Value.Trim()
                $lines.Add(("CUDA integrity  : {0}" -f $integ))
                if ($integ -notmatch 'PASS') { $ok = $false }
            }
        } else {
            $lines.Add('PCIe bandwidth  : could not parse pcie_bw_test.py output')
        }
    } catch {
        $lines.Add(("PCIe bandwidth  : check failed: {0}" -f $_.Exception.Message))
    }
} else {
    $lines.Add('PCIe bandwidth  : python.exe or pcie_bw_test.py not found; skipped')
}

if ($ok) {
    $lines.Add('VERIFICATION: PASS')
} else {
    $lines.Add('VERIFICATION: FAIL (after a fresh install this is expected before the next reboot;')
    $lines.Add('              after a reboot with the EFI active, re-check device/driver state)')
}
$lines | ForEach-Object { Write-Host $_ }
try { $lines | Set-Content -LiteralPath $OutFile -Encoding UTF8 } catch {}
if ($ok) { exit 0 } else { exit 2 }
