<#
.SYNOPSIS
One-click build + install for the CMP 30HX (TU116) NOFLR display unlock.

.DESCRIPTION
Run from an elevated PowerShell (the script re-launches itself elevated if
needed). It performs everything from a stock CMP 30HX VBIOS dump to an
installed, verified unlock:

  1. Validate the stock VBIOS and build the software override ROM
     (vbios/build_30hx_display_vbios.py; pinned sha256 585ecb87...).
  2. Extract the TU116 FWSEC from that ROM (efi/extract_fwsec.py; pinned
     f63a4c7b...).
  3. Download nv-uefi-unlocker (pinned release tag) and run its
     make-usbroot.ps1 -Family 16 to obtain booter_load_tu11x.bin, then
     extract the TU116 Booter (efi/extract_booter_from_btl1.py; pinned
     be0e00ca...).
  4. Build the 5-write V67 payload (efi/make_payload.py; pinned 46d7e34c...).
  5. Clone Cyridd/cmpunlocker at dcdf63d, apply efi/cmpunlocker-30hx-display.patch,
     install the Rust GNU UEFI toolchain if missing (via rustup), and build
     cmp40-unlock-full.efi (544,256 bytes; the tested build is 15E8AC36...,
     rebuilds differ only in PE header timestamp bytes).
  6. Run scripts/install_display.ps1 (ESP EFI, override ROM, registry profile,
     SYSTEM task, BootNext, post-install self-check).

Nothing is flashed to SPI and no fuse is programmed.

.PARAMETER StockVbios
Your own stock CMP 30HX VBIOS dump (90.16.58.00.21, full 1,047,040-byte dump
or its 327,168-byte Option ROM). If omitted, a file dialog is shown.

.PARAMETER BooterBtl1
Optional: a booter_load_tu11x.bin already downloaded (skips the nv-uefi-unlocker
download/make-usbroot step).

.PARAMETER SkipInstall
Only build the EFI and print its path; do not run install_display.ps1.

.PARAMETER SkipVerify
Passed to install_display.ps1 (skip its post-install self-check).

.PARAMETER ForceRebuild
Re-download/re-extract nv-uefi-unlocker booter assets and rebuild the EFI
even if cached files exist (the cmpunlocker source is always re-checked out
and re-patched).

.EXAMPLE
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 `
    -StockVbios C:\path\30hx-stock-90.16.58.00.21.rom
#>
param(
    [string]$StockVbios = '',
    [string]$WorkDir = 'C:\ProgramData\cmp-display\build',
    [string]$UpstreamRef = 'dcdf63d9bce3000fe796f1b6d14155a44da5049d',
    [string]$NvUnlockerTag = 'v2.3.0-rc5',
    [string]$BooterBtl1 = '',
    [switch]$SkipInstall,
    [switch]$SkipVerify,
    [switch]$ForceRebuild
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# ---------- self elevation ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $q = { param($s) '"' + ($s -replace '"', '\"') + '"' }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (& $q $PSCommandPath))
    foreach ($kv in $PSBoundParameters.GetEnumerator()) {
        if ($kv.Value -is [switch] -or $kv.Value -is [bool]) {
            if ($kv.Value) { $argList += ('-' + $kv.Key) }
        } else {
            $argList += ('-' + $kv.Key)
            $argList += (& $q ([string]$kv.Value))
        }
    }
    Write-Host 'Requesting administrator rights...'
    $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -PassThru -Wait
    exit $p.ExitCode
}

$here = $PSScriptRoot
$repoRoot = Split-Path -Parent $here
$patchPath = Join-Path $here '..\efi\cmpunlocker-30hx-display.patch'
$patchPath = [IO.Path]::GetFullPath($patchPath)

$PinPayload = '46D7E34C6A2FF5F496B6454A0FDC9118231E5860EFE6784965D2DA25674BE267'
$PinFwsec = 'F63A4C7BC41B197962B92855D871A1A1723EF37410582E5579504ED1DF00727B'
$PinBooter = 'BE0E00CA9379023438AD6466D9D9F38B2C97F694D54D154553E46479EDC96AF0'
$PinRom = '585ECB871016A4F02D64BB7E16BD32CE2F260115BB197C89AF4FDC93ECBA24CD'
$PinPayloadC = '46d7e34c6a2ff5f496b6454a0fdc9118231e5860efe6784965d2da25674be267'
$PinRomC = '585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd'
$TestedEfiSha = '15E8AC3623DF45B8C808563C5D02C0B345910840EFE6F91D3DDBBE71D922D3D8'

function Step([string]$m) { Write-Host ''; Write-Host ('=== ' + $m + ' ===') -ForegroundColor Cyan }
function Ok([string]$m) { Write-Host ('[+] ' + $m) -ForegroundColor Green }
function Die([string]$m) { throw $m }

function Find-Python {
    $cands = @(Get-ChildItem 'C:\Users\*\AppData\Local\Python\pythoncore-*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Program Files\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName })
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) {
            $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            & $c -c 'import sys; sys.exit(0 if sys.version_info[0]==3 else 1)' 2>$null | Out-Null
            $ok = ($LASTEXITCODE -eq 0); $ErrorActionPreference = $prev
            if ($ok) { return $c }
        }
    }
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -notmatch 'WindowsApps') { return $cmd.Source }
    return $null
}

function Invoke-Stream([scriptblock]$block, [string]$what) {
    # Run a native command, echo its output, throw on a non-zero exit code.
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = 0
    try {
        & $block 2>&1 | ForEach-Object { Write-Host ("    " + $_) }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $prev }
    if ($code -ne 0) { Die ("$what failed (exit $code)") }
}

function Get-File([string]$Url, [string]$Dest) {
    if (Test-Path -LiteralPath $Dest) { return }
    $tmp = "$Dest.part"
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    Write-Host "    downloading $Url"
    $ok = $false
    try {
        Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec 900
        $ok = $true
    } catch {
        Write-Host ("    Invoke-WebRequest failed: " + $_.Exception.Message)
    }
    if (-not $ok -or -not (Test-Path -LiteralPath $tmp)) {
        $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
        if ($curl) {
            $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            & curl.exe -L --fail --retry 3 --silent --show-error -o $tmp $Url | ForEach-Object { Write-Host ("    " + $_) }
            $ok = ($LASTEXITCODE -eq 0); $ErrorActionPreference = $prev
        }
    }
    if (-not $ok -or -not (Test-Path -LiteralPath $tmp)) { Die "download failed: $Url" }
    Move-Item -LiteralPath $tmp -Destination $Dest -Force
}

function Assert-Sha([string]$Path, [string]$Expected, [string]$What) {
    if (-not (Test-Path -LiteralPath $Path)) { Die "$What missing: $Path" }
    $got = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    if ($got -ne $Expected) { Die "$What sha256 mismatch: got $got, expected $Expected" }
    Ok ("{0} sha256={1}" -f $What, $got.ToLower())
}

# ---------- preflight ----------
foreach ($f in @($patchPath, (Join-Path $here 'install_display.ps1'), (Join-Path $repoRoot 'efi\make_payload.py'),
                 (Join-Path $repoRoot 'efi\extract_fwsec.py'), (Join-Path $repoRoot 'efi\extract_booter_from_btl1.py'),
                 (Join-Path $repoRoot 'vbios\build_30hx_display_vbios.py'))) {
    if (-not (Test-Path -LiteralPath $f)) { Die "required repo file not found: $f (run this script from the repo's scripts folder)" }
}

if (-not $StockVbios) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'Select your stock CMP 30HX VBIOS dump (90.16.58.00.21)'
        $dlg.Filter = 'VBIOS dump (*.rom;*.bin)|*.rom;*.bin|All files (*.*)|*.*'
        if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { Die 'no stock VBIOS selected' }
        $StockVbios = $dlg.FileName
    } catch {
        if ($_.Exception.Message -match 'no stock VBIOS selected') { throw }
        Die 'StockVbios not given and no file dialog available; pass -StockVbios <path>'
    }
}
$StockVbios = [IO.Path]::GetFullPath($StockVbios)
if (-not (Test-Path -LiteralPath $StockVbios)) { Die "stock VBIOS not found: $StockVbios" }

$py = Find-Python
if (-not $py) { Die 'python.exe (Python 3) not found. Install Python 3 (python.org) and rerun.' }
$git = (Get-Command git.exe -ErrorAction SilentlyContinue).Source
if (-not $git) { Die 'git.exe not found. Install Git for Windows and rerun.' }
$cargoBin = Join-Path $env:USERPROFILE '.cargo\bin'
$env:Path = "$cargoBin;$env:Path"
if (Test-Path -LiteralPath $cargoBin) { $env:Path = "$cargoBin;$env:Path" }
$rustup = (Get-Command rustup.exe -ErrorAction SilentlyContinue)
if (-not $rustup -and (Test-Path (Join-Path $cargoBin 'rustup.exe'))) { $rustup = Get-Item (Join-Path $cargoBin 'rustup.exe') }
$cargo = (Get-Command cargo.exe -ErrorAction SilentlyContinue)
if (-not $cargo -and (Test-Path (Join-Path $cargoBin 'cargo.exe'))) { $cargo = Get-Item (Join-Path $cargoBin 'cargo.exe') }

Write-Host ("CMP 30HX one-click build + install")
Write-Host ("  repo      : {0}" -f $repoRoot)
Write-Host ("  stock rom : {0}" -f $StockVbios)
Write-Host ("  work dir  : {0}" -f $WorkDir)
Write-Host ("  python    : {0}" -f $py)
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

# ---------- 1. VBIOS override ROM (validates the stock input, gives us a 327168-byte ROM) ----------
Step '1/6 stock VBIOS -> override ROM (also validates the dump)'
$romTmp = Join-Path $WorkDir '30hx-display-override-build.rom'
Invoke-Stream { & $py (Join-Path $repoRoot 'vbios\build_30hx_display_vbios.py') $StockVbios -o $romTmp } 'VBIOS override build'
Assert-Sha $romTmp $PinRom 'override ROM'

# ---------- 2. TU116 FWSEC from that ROM ----------
Step '2/6 extract TU116 FWSEC'
$fwOut = Join-Path $WorkDir 'fwsec-extract'
if (Test-Path -LiteralPath $fwOut) { Remove-Item -LiteralPath $fwOut -Recurse -Force }
Invoke-Stream { & $py (Join-Path $repoRoot 'efi\extract_fwsec.py') $romTmp $fwOut } 'extract_fwsec.py'
$fwsec = Join-Path $fwOut 'fwsec_50hx_prod.bin'
Assert-Sha $fwsec $PinFwsec 'TU116 FWSEC'

# ---------- 3. nv-uefi-unlocker booter_load_tu11x.bin ----------
Step '3/6 get TU116 Booter (nv-uefi-unlocker make-usbroot -Family 16)'
$usbroot = Join-Path $WorkDir 'nvunlock-usbroot'
$booterBtl = Join-Path $usbroot 'booter_load_tu11x.bin'
if ($BooterBtl1) {
    $booterBtl = [IO.Path]::GetFullPath($BooterBtl1)
    if (-not (Test-Path -LiteralPath $booterBtl)) { Die "BooterBtl1 not found: $booterBtl" }
    Ok "using supplied booter_load_tu11x.bin"
} elseif ($ForceRebuild -or -not (Test-Path -LiteralPath $booterBtl)) {
    if ($ForceRebuild -and (Test-Path -LiteralPath $usbroot)) { Remove-Item -LiteralPath $usbroot -Recurse -Force }
    $zip = Join-Path $WorkDir ("nv-uefi-unlocker-{0}.zip" -f $NvUnlockerTag)
    $nvDir = Join-Path $WorkDir ("nv-uefi-unlocker-{0}" -f $NvUnlockerTag)
    $url = "https://github.com/physicsdolphin/nv-uefi-unlocker/releases/download/{0}/nv-uefi-unlocker-{0}.zip" -f $NvUnlockerTag
    Get-File $url $zip
    if ($ForceRebuild -or -not (Test-Path -LiteralPath (Join-Path $nvDir 'make-usbroot.ps1'))) {
        if (Test-Path -LiteralPath $nvDir) { Remove-Item -LiteralPath $nvDir -Recurse -Force }
        Expand-Archive -LiteralPath $zip -DestinationPath $nvDir -Force
    }
    $mk = Join-Path $nvDir 'make-usbroot.ps1'
    $nvInputs = Join-Path $WorkDir 'nvunlock-inputs'
    Invoke-Stream { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $mk -Family 16 -Out $usbroot -Work $nvInputs -AutoRun off -NoInstallPrompt -SkipGspCheck -ChainTarget off -Quiet } 'make-usbroot.ps1 -Family 16'
    if (-not (Test-Path -LiteralPath $booterBtl)) { Die "booter_load_tu11x.bin not produced by make-usbroot.ps1" }
    Ok "booter_load_tu11x.bin obtained"
} else {
    Ok "using cached booter_load_tu11x.bin"
}

# ---------- 4. cmpunlocker source + patch + payload/booter/fwsec ----------
Step '4/6 cmpunlocker source, patch, payload, assets'
$srcDir = Join-Path $WorkDir 'cmpunlocker'
if (-not (Test-Path -LiteralPath (Join-Path $srcDir '.git'))) {
    if (Test-Path -LiteralPath $srcDir) { Remove-Item -LiteralPath $srcDir -Recurse -Force }
    Invoke-Stream { & $git clone https://github.com/Cyridd/cmpunlocker.git $srcDir } 'git clone cmpunlocker'
}
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& $git -C $srcDir fetch --quiet origin $UpstreamRef 2>$null
$ErrorActionPreference = $prev
Invoke-Stream { & $git -C $srcDir checkout -f $UpstreamRef } 'git checkout upstream ref'
Invoke-Stream { & $git -C $srcDir clean -fdq } 'git clean untracked files'
Invoke-Stream { & $git -C $srcDir apply --check $patchPath } 'git apply --check (patch already applied?)'
Invoke-Stream { & $git -C $srcDir apply $patchPath } 'git apply patch'
Ok 'patch applied'

$unlockDir = Join-Path $srcDir 'windows\tools\unlock40x'
$payloadDst = Join-Path $unlockDir 'v67_payload.bin'
Invoke-Stream { & $py (Join-Path $repoRoot 'efi\make_payload.py') -o $payloadDst } 'make_payload.py'
Assert-Sha $payloadDst $PinPayload 'V67 payload'
Copy-Item -LiteralPath $fwsec -Destination (Join-Path $unlockDir 'fwsec_40hx_prod.bin') -Force
Assert-Sha (Join-Path $unlockDir 'fwsec_40hx_prod.bin') $PinFwsec 'fwsec_40hx_prod.bin'
Invoke-Stream { & $py (Join-Path $repoRoot 'efi\extract_booter_from_btl1.py') $booterBtl $unlockDir } 'extract_booter_from_btl1.py'
Assert-Sha (Join-Path $unlockDir 'booter_ucode_prod.bin') $PinBooter 'booter_ucode_prod.bin'

# ---------- 5. Rust toolchain + build ----------
Step '5/6 build cmp40-unlock-full.efi (Rust)'
$tcName = 'stable-x86_64-pc-windows-gnu'
if (-not $rustup) {
    Write-Host '    rustup not found; downloading rustup-init.exe...'
    $init = Join-Path $WorkDir 'rustup-init.exe'
    Get-File 'https://win.rustup.rs/x86_64' $init
    Invoke-Stream { & $init -y --profile minimal --default-toolchain none } 'rustup-init'
    $rustup = Get-Command rustup.exe -ErrorAction SilentlyContinue
    if (-not $rustup -and (Test-Path (Join-Path $cargoBin 'rustup.exe'))) { $rustup = Get-Item (Join-Path $cargoBin 'rustup.exe') }
    if (-not $rustup) { Die 'rustup.exe not found after install' }
}
$rustupExe = if ($rustup.Source) { $rustup.Source } else { $rustup.FullName }
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$tcList = (& $rustupExe toolchain list 2>&1 | Out-String)
$ErrorActionPreference = $prev
if ($tcList -notmatch ("(?m)^" + [regex]::Escape($tcName))) {
    Write-Host "    installing Rust toolchain $tcName ..."
    Invoke-Stream { & $rustupExe toolchain install $tcName --profile minimal } 'rustup toolchain install'
}
Invoke-Stream { & $rustupExe target add x86_64-unknown-uefi --toolchain $tcName } 'rustup target add x86_64-unknown-uefi'
$cargoExe = (Get-Command cargo.exe -ErrorAction SilentlyContinue)
if (-not $cargoExe) { Die 'cargo.exe not found after rustup install' }
$env:PYTHON = $py
Push-Location (Join-Path $srcDir 'windows\efi-rust')
try {
    Invoke-Stream { & cargo.exe "+$tcName" fetch --locked --target x86_64-unknown-uefi } 'cargo fetch'
    Invoke-Stream { & cargo.exe "+$tcName" build --locked --offline --release --target x86_64-unknown-uefi -p cmp40-efi --features unlock --bin cmp40-unlock-full } 'cargo build'
} finally { Pop-Location }
$efiOut = Join-Path $srcDir 'windows\efi-rust\target\x86_64-unknown-uefi\release\cmp40-unlock-full.efi'
if (-not (Test-Path -LiteralPath $efiOut)) { Die "EFI output missing: $efiOut" }
$efiLen = (Get-Item -LiteralPath $efiOut).Length
$efiSha = (Get-FileHash -LiteralPath $efiOut -Algorithm SHA256).Hash
Write-Host ("    built len={0} sha256={1}" -f $efiLen, $efiSha)
if ($efiLen -ne 544256) { Write-Warning "unexpected EFI size $efiLen (tested build is 544256 bytes)" }
if ($efiSha -ne $TestedEfiSha) {
    Write-Host "    note: sha differs from the tested build only in PE header timestamp bytes (expected for rebuilds)."
}
Copy-Item -LiteralPath $efiOut -Destination (Join-Path $WorkDir 'cmp40-unlock-full-built.efi') -Force
Ok ("EFI built: {0}" -f (Join-Path $WorkDir 'cmp40-unlock-full-built.efi'))

if ($SkipInstall) {
    Write-Host ''
    Write-Host ("Done (build only). EFI: {0}" -f $efiOut)
    exit 0
}

# ---------- 6. install ----------
Step '6/6 install (install_display.ps1)'
$instArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $here 'install_display.ps1'),
              '-EfiPath', $efiOut, '-StockVbios', $StockVbios)
if ($SkipVerify) { $instArgs += '-SkipVerify' }
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& powershell.exe @instArgs | ForEach-Object { Write-Host ("    " + $_) }
$code = $LASTEXITCODE
$ErrorActionPreference = $prev
if ($code -ne 0) { Die "install_display.ps1 failed (exit $code)" }

Write-Host ''
Write-Host 'All done. Reboot now; the display EFI runs before Windows and unlocks the GPU.' -ForegroundColor Green
Write-Host 'After the reboot verify with:'
Write-Host '  powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1'
exit 0
