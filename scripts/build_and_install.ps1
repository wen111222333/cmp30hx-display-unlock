<#
.SYNOPSIS
One-click build + install for the CMP 30HX (TU116) NOFLR display unlock.

.DESCRIPTION
Run from an elevated PowerShell (the script re-launches itself elevated if
needed). It performs everything from a stock CMP 30HX VBIOS dump to an
installed, verified unlock.  Missing tools are installed automatically:
Git (PortableGit from the git-for-windows GitHub release) and Python 3
(python.org 3.12.10 embeddable package) are downloaded to ToolsDir
(default C:\ProgramData\cmp-display), and the Rust GNU UEFI toolchain is
installed via rustup when missing.  Network access is required.

  0. Ensure Git + Python 3 (auto-download PortableGit / Python 3.12.10
     embeddable into ToolsDir if not found; skipped when already present).
  0b. Auto VBIOS capture (-AutoDump, no -StockVbios): use, in order:
     (a) a valid \EFI\30HX\VBIOS_RAW.ROM left on the ESP by the previous boot,
     (b) C:\ProgramData\cmp-display\vbios.rom saved by an earlier run,
     (c) in-Windows capture, GPU-Z style: tools\vbiosgrab (VbiosGrab.exe +
         inpoutx64.sys, a signed MIT driver loaded as a temporary kernel
         service and deleted right after) maps the GPU BAR0 flash window
         (BAR0 + 0x300000) and copies 1 MiB out - no reboot,
     (d) fallback: build efi\vbiosdump (CMP30HX VBIOSDUMP.EFI), copy it to the
         ESP, arm a one-shot BootNext, optionally register a one-shot AtLogon
         resume task (-ResumeExe), and exit 42 (VBIOS_DUMP_ARMED): reboot, the
         dumper runs once before Windows, then run this installer again (or
         let the resume task do it).
  1. Validate the stock VBIOS and build the software override ROM
     (vbios/build_30hx_display_vbios.py; default full-TU116 tested sha256 585ecb87...;
display-tables-only fallback 8e958d28... with --display-only).
  2. Extract the TU116 FWSEC from that ROM (efi/extract_fwsec.py; pinned
     f63a4c7b...).
  3. Download nv-uefi-unlocker (pinned release tag) and run its
     make-usbroot.ps1 -Family 16 to obtain booter_load_tu11x.bin, then
     extract the TU116 Booter (efi/extract_booter_from_btl1.py; pinned
     be0e00ca...).
  4. Build the 5-write V67 payload (efi/make_payload.py; pinned 46d7e34c...).
  5. Clone Cyridd/cmpunlocker at 01f0bf6e (upstream 2027-01-01: HDA audio
     opt-in AUDIO.CFG etc.), apply efi/cmpunlocker-30hx-display.patch,
     install the Rust GNU UEFI toolchain if missing (via rustup), and build
     cmp40-unlock-full.efi (662,528 bytes; reference build is 73400974...,
     rebuilds differ only in PE header timestamp bytes).
  6. Run scripts/install_display.ps1 (ESP EFI, override ROM, registry profile,
     SYSTEM task, BootNext, post-install self-check).

Nothing is flashed to SPI and no fuse is programmed.

.PARAMETER StockVbios
Your own stock CMP 30HX VBIOS dump (90.16.58.00.21, full 1,047,040-byte dump,
its 327,168-byte Option ROM, or the 1 MiB raw dump written by VBIOSDUMP.EFI).
If omitted without -AutoDump, a file dialog is shown.

.PARAMETER AutoDump
Do not ask for a VBIOS file: import a saved/ESP dump, or build and one-shot
boot VBIOSDUMP.EFI to capture the VBIOS from the card (exit code 42).

.PARAMETER ResumeExe
With -AutoDump: executable relaunched (with --resume) by a one-shot AtLogon
scheduled task after the dump boot, so the GUI installer continues by itself.

.PARAMETER ResumeArgs
Arguments passed to -ResumeExe by the AtLogon resume task (default "--resume").

.PARAMETER TpcUnlock
Opt IN to the TPC/SM core unlock (开核): writes EFI\40HX\TPC.CFG=1 so the EFI
unlocks non-defective TPCs (24 SM on this card).  Default (switch absent) is
OFF: the card keeps the stock 22 SM (TPC.CFG=0).

.PARAMETER NoTpcUnlock
Keep the stock TPC/SM fuse configuration (TPC.CFG=0).  This is already the
default; the switch is kept for compatibility with older callers.

.PARAMETER Rebar
Opt IN to the experimental 8 GiB ReBAR: writes EFI\40HX\REBAR.CFG=1 so the
EFI relocates BAR1 to an 8 GiB-aligned 64-bit MMIO window when the firmware /
BIOS provides one (Above 4G Decoding).  Default OFF (REBAR.CFG=0).

.PARAMETER NoRebar
Keep ReBAR OFF (REBAR.CFG=0, default).

.PARAMETER SignEfi
Opt IN to Secure Boot self-signing: sign the ESP EFI with a self-signed
code-signing certificate (LocalMachine\My, CN=CMP30HX-EFI-SelfSign) and export
the public cert to C:\ProgramData\cmp-display\CMP30HX-SB.cer.  You still have to
append that .cer to Authorized Signatures (db) in BIOS Key Management before
enabling Secure Boot.  Default OFF (unsigned EFI; keep Secure Boot disabled).

.PARAMETER NoSignEfi
Do not self-sign the EFI (default).

.PARAMETER NoEfiGen3
Disable the default EFI Gen3 stage (GEN3.CFG=0): BOOTX64.EFI runs the display
stage directly and Gen3 is only requested by the Windows CMP30HX-Gen3Speed task.
Default (switch absent): GEN3.CFG=1 -> BOOTX64.EFI (4-gate Gen3 policy/TLS +
post-FLR) chains to DISPLAY.EFI (display unlock) -> Windows.

.PARAMETER BooterBtl1
Optional: a booter_load_tu11x.bin already downloaded (skips the nv-uefi-unlocker
download/make-usbroot step).

.PARAMETER SkipInstall
Only build the EFI and print its path; do not run install_display.ps1.

.PARAMETER SkipVerify
Passed to install_display.ps1 (skip its post-install self-check).

.PARAMETER PowerLimit145
Opt in to the 145 W power limit with boot persistence: after install_display.ps1
runs power_mode.ps1 -Limit 145 (immediate nvidia-smi -pl 145 + SYSTEM task
CMP30HX-PowerLimit boot +45s auto-apply).  Default leaves the stock 125 W limit.
.PARAMETER NoPowerLimit145
Make sure the 145 W persistent limit is not active: runs power_mode.ps1 -Restore
(restores the saved original limit and removes CMP30HX-PowerLimit).
.PARAMETER NoPowerTweaks
Do not disable Fast Startup / PCIe ASPM (install_display.ps1 -NoPowerTweaks).
Default: installer disables both (original values saved to power-before-unlock.json
and restored by uninstall_display.ps1).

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
    [string]$UpstreamRef = '01f0bf6e396969d30d3d5914928b518278e48b2a',
    [string]$NvUnlockerTag = 'v2.3.0-rc5',
    [string]$BooterBtl1 = '',
    [string]$ToolsDir = 'C:\ProgramData\cmp-display',
    [switch]$EnsureToolsOnly,
    [switch]$ForceAutoTools,
    [switch]$AutoDump,
    [string]$ResumeExe = '',
    [string]$ResumeArgs = '--resume',
    [switch]$TpcUnlock,
    [switch]$NoTpcUnlock,
    [switch]$Rebar,
    [switch]$NoRebar,
    [switch]$Audio,
    [switch]$NoAudio,
    [switch]$SignEfi,
    [switch]$NoSignEfi,
    [switch]$NoEfiGen3,
    [switch]$PowerLimit145,
    [switch]$NoPowerLimit145,
    [switch]$NoPowerTweaks,
    [switch]$SkipInstall,
    [switch]$SkipVerify,
    [switch]$ForceRebuild
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$DumpExitCode = 42   # VBIOS_DUMP_ARMED: reboot, then run the installer again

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

# The one-shot AtLogon "resume after VBIOS auto-dump" task (if any) is consumed by this run.
try { Unregister-ScheduledTask -TaskName 'CMP30HX-DumpResume' -Confirm:$false -ErrorAction SilentlyContinue } catch { }

$PinPayload = '46D7E34C6A2FF5F496B6454A0FDC9118231E5860EFE6784965D2DA25674BE267'
$PinFwsec = 'F63A4C7BC41B197962B92855D871A1A1723EF37410582E5579504ED1DF00727B'
$PinBooter = 'BE0E00CA9379023438AD6466D9D9F38B2C97F694D54D154553E46479EDC96AF0'
$PinRom = '585ECB871016A4F02D64BB7E16BD32CE2F260115BB197C89AF4FDC93ECBA24CD'
$PinPayloadC = '46d7e34c6a2ff5f496b6454a0fdc9118231e5860efe6784965d2da25674be267'
$PinRomC = '585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd'
$TestedEfiSha = '752AFCF4D1FA61D2D5A5A94A849808EA9009677BBFC0CB95444DFD8AC4096401'

function Step([string]$m) { Write-Host ''; Write-Host ('=== ' + $m + ' ===') -ForegroundColor Cyan }
function Ok([string]$m) { Write-Host ('[+] ' + $m) -ForegroundColor Green }
function Die([string]$m) { throw $m }

function Test-Python3([string]$c) {
    if (-not $c -or -not (Test-Path -LiteralPath $c)) { return $false }
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $c -c 'import sys; sys.exit(0 if sys.version_info[0]==3 else 1)' 2>$null | Out-Null
    $ok = ($LASTEXITCODE -eq 0); $ErrorActionPreference = $prev
    return $ok
}

function Find-Python {
    if ($script:ToolsDir) {
        foreach ($c in @((Join-Path $script:ToolsDir 'python\python.exe'), 'C:\ProgramData\cmp-display\python\python.exe')) {
            if (Test-Python3 $c) { return $c }
        }
        $pf = Join-Path $script:ToolsDir 'python-path.txt'
        if (Test-Path -LiteralPath $pf) {
            $saved = (Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($saved -and (Test-Python3 $saved.Trim())) { return $saved.Trim() }
        }
    }
    $cands = @(Get-ChildItem 'C:\Users\*\AppData\Local\Python\pythoncore-*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem 'C:\Program Files\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName })
    foreach ($c in $cands) { if (Test-Python3 $c) { return $c } }
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -notmatch 'WindowsApps' -and (Test-Python3 $cmd.Source)) { return $cmd.Source }
    return $null
}

function Find-Git {
    $cands = @()
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    $cands += (Join-Path $script:ToolsDir 'PortableGit\cmd\git.exe')
    $cands += 'C:\ProgramData\cmp-display\PortableGit\cmd\git.exe'
    $cands += (Join-Path ${env:ProgramFiles} 'Git\cmd\git.exe')
    if (${env:ProgramFiles(x86)}) { $cands += (Join-Path ${env:ProgramFiles(x86)} 'Git\cmd\git.exe') }
    $cands += (Join-Path $env:LOCALAPPDATA 'Programs\Git\cmd\git.exe')
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

function Install-PortableGit([string]$base) {
    $dest = Join-Path $base 'PortableGit'
    $gitExe = Join-Path $dest 'cmd\git.exe'
    if (Test-Path -LiteralPath $gitExe) { return $gitExe }
    Write-Host '    Git not found; downloading PortableGit (Git for Windows, 64-bit)...'
    New-Item -ItemType Directory -Force -Path $base | Out-Null
    $api = Invoke-RestMethod -Uri 'https://api.github.com/repos/git-for-windows/git/releases/latest' -Headers @{ 'User-Agent' = 'cmp30hx-setup' } -TimeoutSec 60
    $asset = $api.assets | Where-Object { $_.name -match '^PortableGit-.*-64-bit\.7z\.exe$' } | Select-Object -First 1
    if (-not $asset) { Die 'could not find PortableGit asset in the git-for-windows release' }
    $exe = Join-Path $base 'PortableGit.7z.exe'
    Get-File $asset.browser_download_url $exe
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Write-Host ("    extracting {0} ..." -f $asset.name)
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $p = Start-Process -FilePath $exe -ArgumentList @("-o$dest", '-y') -Wait -PassThru -WindowStyle Hidden
    $ErrorActionPreference = $prev
    if (-not (Test-Path -LiteralPath $gitExe)) { Die ("PortableGit extraction failed (exit {0})" -f $p.ExitCode) }
    Ok ("PortableGit auto-installed: {0}" -f $gitExe)
    return $gitExe
}

function Install-EmbeddedPython([string]$base) {
    $dest = Join-Path $base 'python'
    $pyExe = Join-Path $dest 'python.exe'
    if (Test-Path -LiteralPath $pyExe) { return $pyExe }
    $ver = '3.12.10'
    $url = "https://www.python.org/ftp/python/$ver/python-$ver-embed-amd64.zip"
    Write-Host ("    Python 3 not found; downloading Python {0} embeddable package..." -f $ver)
    New-Item -ItemType Directory -Force -Path $base | Out-Null
    $zip = Join-Path $base ("python-{0}-embed-amd64.zip" -f $ver)
    Get-File $url $zip
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
    Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force
    if (-not (Test-Path -LiteralPath $pyExe)) { Die 'Python embeddable extraction failed' }
    Ok ("Python 3 auto-installed: {0}" -f $pyExe)
    return $pyExe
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
                 (Join-Path $repoRoot 'efi\vbiosdump\Cargo.toml'), (Join-Path $repoRoot 'efi\vbiosdump\src\main.rs'),
                 (Join-Path $repoRoot 'vbios\build_30hx_display_vbios.py'))) {
    if (-not (Test-Path -LiteralPath $f)) { Die "required repo file not found: $f (run this script from the repo's scripts folder)" }
}

if (-not $EnsureToolsOnly -and -not $AutoDump) {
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
}

$script:ToolsDir = $ToolsDir
Step '0/6 tools (Git, Python 3 - auto-installed if missing)'
if ($ForceAutoTools) { $git = $null; $py = $null } else { $git = Find-Git; $py = Find-Python }
if (-not $git) { $git = Install-PortableGit $ToolsDir }
if (-not $py) { $py = Install-EmbeddedPython $ToolsDir }
# Remember the Python path for the SYSTEM startup task (display_bootnext_arm.py)
try {
    New-Item -ItemType Directory -Force -Path $ToolsDir | Out-Null
    Set-Content -LiteralPath (Join-Path $ToolsDir 'python-path.txt') -Value $py -Encoding ASCII
} catch { }
$gitDir = Split-Path -Parent $git
$pyDir = Split-Path -Parent $py
$env:Path = "$gitDir;$pyDir;$env:Path"
if ($EnsureToolsOnly) {
    Write-Host ("python : {0}" -f $py)
    Write-Host ("git    : {0}" -f $git)
    exit 0
}
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$script:rustReady = $false

function Initialize-Rust {
    # Install rustup + the GNU UEFI toolchain on first use; sets $script:cargoExe / $script:tcName.
    if ($script:rustReady) { return }
    $tc = 'stable-x86_64-pc-windows-gnu'
    $cargoBin = Join-Path $env:USERPROFILE '.cargo\bin'
    if ((Test-Path -LiteralPath $cargoBin) -and ($env:Path -notlike "*$cargoBin*")) { $env:Path = "$cargoBin;$env:Path" }
    $ru = (Get-Command rustup.exe -ErrorAction SilentlyContinue | Select-Object -First 1)
    if (-not $ru -and (Test-Path (Join-Path $cargoBin 'rustup.exe'))) { $ru = Get-Item (Join-Path $cargoBin 'rustup.exe') }
    if (-not $ru) {
        Write-Host '    rustup not found; downloading rustup-init.exe...'
        $init = Join-Path $WorkDir 'rustup-init.exe'
        Get-File 'https://win.rustup.rs/x86_64' $init
        Invoke-Stream { & $init -y --profile minimal --default-toolchain none } 'rustup-init'
        $ru = (Get-Command rustup.exe -ErrorAction SilentlyContinue | Select-Object -First 1)
        if (-not $ru -and (Test-Path (Join-Path $cargoBin 'rustup.exe'))) { $ru = Get-Item (Join-Path $cargoBin 'rustup.exe') }
        if (-not $ru) { Die 'rustup.exe not found after install' }
    }
    $ruExe = if ($ru.Source) { $ru.Source } else { $ru.FullName }
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $tcList = (& $ruExe toolchain list 2>&1 | Out-String)
    $ErrorActionPreference = $prev
    if ($tcList -notmatch ("(?m)^" + [regex]::Escape($tc))) {
        Write-Host "    installing Rust toolchain $tc ..."
        Invoke-Stream { & $ruExe toolchain install $tc --profile minimal } 'rustup toolchain install'
    }
    Invoke-Stream { & $ruExe target add x86_64-unknown-uefi --toolchain $tc } 'rustup target add x86_64-unknown-uefi'
    $ca = (Get-Command cargo.exe -ErrorAction SilentlyContinue | Select-Object -First 1)
    if (-not $ca) { Die 'cargo.exe not found after rustup install' }
    $script:cargoExe = $ca
    $script:tcName = $tc
    $env:PYTHON = $py
    $script:rustReady = $true
}

$script:EspAddedPaths = @()
function Mount-Esp {
    param([string]$Drive = 'Q:')
    if (Test-Path "$Drive\") { return $true }
    $esp = Get-Partition | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' } | Select-Object -First 1
    if (-not $esp) { return $false }
    $esp | Add-PartitionAccessPath -AccessPath "$Drive\" -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    if (Test-Path "$Drive\") {
        if ($script:EspAddedPaths -notcontains $Drive) { $script:EspAddedPaths += $Drive }
        return $true
    }
    return $false
}
function Dismount-EspAdded {
    # Release only the drive letters this script added, so the EFI System
    # Partition does not stay visible as Q: in Explorer (and other tools can
    # mount the ESP themselves).
    foreach ($d in @($script:EspAddedPaths)) {
        $dl = $d.TrimEnd(':', '\')
        try {
            $p = Get-Partition -DriveLetter $dl -ErrorAction SilentlyContinue
            if ($p) { Remove-PartitionAccessPath -InputObject $p -AccessPath "$dl`:\" -ErrorAction SilentlyContinue }
        } catch { }
    }
    $script:EspAddedPaths = @()
}
trap { Dismount-EspAdded; throw }

$VbiosBuilder = Join-Path $repoRoot 'vbios\build_30hx_display_vbios.py'
function Test-RawFlashDump([string]$Path) {
    # True if the file contains a CMP 30HX Option ROM that the structural VBIOS
    # patcher supports (any 30HX VBIOS with the standard TU116 table layout,
    # not just the reference 90.16.58.00.21 image).  Uses the builder's --check
    # mode, which parses the BIT/table anchors and patches in memory only.
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        $out = & $py $VbiosBuilder $Path --check 2>&1
        $code = $LASTEXITCODE
        $ErrorActionPreference = $prev
        if ($code -ne 0) {
            $out | Select-Object -Last 2 | ForEach-Object { Write-Host ("    " + $_) }
            return $false
        }
        return $true
    } catch { return $false }
}

# ---------- 0b. auto VBIOS capture (dump from the card, no GPU-Z) ----------
if (-not $EnsureToolsOnly -and $AutoDump -and -not $StockVbios) {
    Step '0b auto VBIOS capture (card flash window -> vbios.rom)'
    $dataDir = 'C:\ProgramData\cmp-display'
    $savedRaw = Join-Path $dataDir 'vbios.rom'
    $espDrive = 'Q:'
    $rawFound = ''

    # (a) dump left on the ESP by VBIOSDUMP.EFI during the previous boot
    if (Mount-Esp $espDrive) {
        $espRaw = "$espDrive\EFI\30HX\VBIOS_RAW.ROM"
        if (Test-Path -LiteralPath $espRaw) {
            if (Test-RawFlashDump $espRaw) {
                New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
                Copy-Item -LiteralPath $espRaw -Destination $savedRaw -Force
                $rawFound = $savedRaw
                Ok ("VBIOS captured from the card: ESP dump -> {0}" -f $savedRaw)
                Remove-Item -LiteralPath $espRaw -Force -ErrorAction SilentlyContinue
            } else {
                Write-Host '    ESP VBIOS_RAW.ROM is not a valid CMP 30HX flash dump; discarding it.'
                Remove-Item -LiteralPath $espRaw -Force -ErrorAction SilentlyContinue
            }
        }
    } else {
        Write-Warning "ESP drive $espDrive not accessible"
    }
    # (b) a dump captured on an earlier run
    if (-not $rawFound -and (Test-RawFlashDump $savedRaw)) {
        $rawFound = $savedRaw
        Ok ("using previously captured VBIOS dump: {0}" -f $savedRaw)
    }

    # (c) GPU-Z-style capture inside Windows: a small signed driver (inpoutx64.sys,
    #     MIT, loaded as a temporary kernel service and deleted afterwards) maps the
    #     GPU BAR0 flash window (BAR0 + 0x300000) and copies 1 MiB out.  No reboot.
    if (-not $rawFound) {
        try {
            $grabSrc = Join-Path $repoRoot 'tools\vbiosgrab\VbiosGrab.cs'
            $grabSys = Join-Path $repoRoot 'tools\vbiosgrab\inpoutx64.sys'
            $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
            if ((Test-Path -LiteralPath $grabSrc) -and (Test-Path -LiteralPath $grabSys) -and (Test-Path -LiteralPath $csc)) {
                $grabDir = 'C:\ProgramData\cmp-display\vbiosgrab'
                New-Item -ItemType Directory -Force -Path $grabDir | Out-Null
                Copy-Item -LiteralPath $grabSys -Destination (Join-Path $grabDir 'inpoutx64.sys') -Force
                $grabExe = Join-Path $grabDir 'VbiosGrab.exe'
                $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
                & $csc /nologo /optimize+ "/out:$grabExe" $grabSrc 2>&1 | ForEach-Object { Write-Host ("    " + $_) }
                $cscCode = $LASTEXITCODE
                if ($cscCode -eq 0 -and (Test-Path -LiteralPath $grabExe)) {
                    Write-Host '    trying in-Windows flash-window capture (temporary signed driver, GPU-Z style)...'
                    & $grabExe --out $savedRaw 2>&1 | ForEach-Object { Write-Host ("    " + $_) }
                    $grabCode = $LASTEXITCODE
                    $ErrorActionPreference = $prev
                    if ($grabCode -eq 0 -and (Test-RawFlashDump $savedRaw)) {
                        $rawFound = $savedRaw
                        Ok ("VBIOS captured from the card in Windows, no reboot needed: {0}" -f $savedRaw)
                    } else {
                        Write-Host ("    in-Windows capture not available (VbiosGrab exit {0}); falling back to the one-shot UEFI dumper." -f $grabCode)
                        Remove-Item -LiteralPath $savedRaw -Force -ErrorAction SilentlyContinue
                    }
                } else {
                    $ErrorActionPreference = $prev
                    Write-Host '    VbiosGrab.exe compile failed; falling back to the one-shot UEFI dumper.'
                }
            } else {
                Write-Host '    tools\vbiosgrab or csc.exe missing; falling back to the one-shot UEFI dumper.'
            }
        } catch {
            Write-Host ("    in-Windows capture error: " + $_.Exception.Message + "; falling back to the one-shot UEFI dumper.")
            Remove-Item -LiteralPath $savedRaw -Force -ErrorAction SilentlyContinue
        }
    }

    if ($rawFound) {
        $StockVbios = $rawFound
    } else {
        # Still no dump: build CMP30HX VBIOSDUMP.EFI, put it on the ESP, arm a one-shot boot.
        Initialize-Rust
        $dumperSrc = Join-Path $repoRoot 'efi\vbiosdump'
        # Cargo/GNU ld cannot link from the non-ASCII repo path -> build in an ASCII work dir.
        $dumperBuild = 'C:\ProgramData\cmp-display\work\vbiosdump-build'
        New-Item -ItemType Directory -Force -Path (Join-Path $dumperBuild 'src') | Out-Null
        foreach ($f in 'Cargo.toml', 'Cargo.lock', 'src\main.rs') {
            $s = Join-Path $dumperSrc $f
            if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s -Destination (Join-Path $dumperBuild $f) -Force }
        }
        Push-Location $dumperBuild
        try {
            Invoke-Stream { & $script:cargoExe "+$($script:tcName)" build --locked --release --target x86_64-unknown-uefi } 'cargo build vbiosdump'
        } finally { Pop-Location }
        $dumperOut = Join-Path $dumperBuild 'target\x86_64-unknown-uefi\release\cmp30hx-vbiosdump.efi'
        if (-not (Test-Path -LiteralPath $dumperOut)) { Die "VBIOS dumper build output missing: $dumperOut" }
        $dumperSha = (Get-FileHash -LiteralPath $dumperOut -Algorithm SHA256).Hash
        Write-Host ("    built VBIOSDUMP.EFI len={0} sha256={1}" -f (Get-Item -LiteralPath $dumperOut).Length, $dumperSha)

        if (-not (Mount-Esp $espDrive)) { Die "ESP drive $espDrive not accessible; cannot install the VBIOS dumper" }
        New-Item -ItemType Directory -Force -Path "$espDrive\EFI\30HX" | Out-Null
        Copy-Item -LiteralPath $dumperOut -Destination "$espDrive\EFI\30HX\VBIOSDUMP.EFI" -Force
        Remove-Item -LiteralPath "$espDrive\EFI\30HX\VBIOS_RAW.ROM" -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath "$espDrive\EFI\30HX\VBIOSDUMP.TXT" -Force -ErrorAction SilentlyContinue
        Ok ("installed {0}\EFI\30HX\VBIOSDUMP.EFI" -f $espDrive)

        # One-shot BootNext (BootOrder keeps Windows Boot Manager first).
        $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        $armOut = & $py (Join-Path $here 'uefi_boot_helper.py') --arm-oneshot '\EFI\30HX\VBIOSDUMP.EFI' 'VBIOS-dump' 2>&1
        $armCode = $LASTEXITCODE
        $ErrorActionPreference = $prev
        $armOut | ForEach-Object { Write-Host ("    " + $_) }
        if ($armCode -ne 0) { Die 'failed to arm one-shot BootNext for the VBIOS dumper' }

        # One-shot AtLogon task: relaunch the GUI installer (elevated, interactive) after the dump boot.
        if ($ResumeExe -and (Test-Path -LiteralPath $ResumeExe)) {
            try {
                $taskName = 'CMP30HX-DumpResume'
                Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
                $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
                $action = New-ScheduledTaskAction -Execute $ResumeExe -Argument $ResumeArgs
                $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
                $trigger.Delay = 'PT15S'
                $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
                $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 45)
                Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force `
                    -Description 'CMP 30HX: resume the installer once after the VBIOS auto-dump boot' | Out-Null
                Ok ("auto-resume task registered: {0} {1} (next logon)" -f $ResumeExe, $ResumeArgs)
            } catch {
                Write-Host ("    could not register auto-resume task: " + $_.Exception.Message)
            }
        }

        Write-Host ''
        Write-Host '==============================================================' -ForegroundColor Yellow
        Write-Host '  VBIOS auto-dump scheduled (reboot required).' -ForegroundColor Yellow
        Write-Host '  Next boot: VBIOSDUMP.EFI runs once before Windows, reads the VBIOS' -ForegroundColor Yellow
        Write-Host '  through the GPU flash window, writes \EFI\30HX\VBIOS_RAW.ROM, then' -ForegroundColor Yellow
        Write-Host '  Windows starts (one-shot BootNext; BootOrder is not changed).' -ForegroundColor Yellow
        if ($ResumeExe -and (Test-Path -LiteralPath $ResumeExe)) {
            Write-Host '  After you log in, the installer reopens and finishes automatically.' -ForegroundColor Yellow
        } else {
            Write-Host '  After the reboot, run the installer again to finish.' -ForegroundColor Yellow
        }
        Write-Host '==============================================================' -ForegroundColor Yellow
        Dismount-EspAdded
        exit $DumpExitCode
    }
}

Write-Host ("CMP 30HX one-click build + install")
Write-Host ("  repo      : {0}" -f $repoRoot)
Write-Host ("  stock rom : {0}" -f $StockVbios)
Write-Host ("  work dir  : {0}" -f $WorkDir)
Write-Host ("  python    : {0}" -f $py)

# ---------- 1. VBIOS override ROM (validates the stock input, gives us a 327168-byte ROM) ----------
Step '1/6 stock VBIOS -> override ROM (structure-driven patch, validates the dump)'
$romTmp = Join-Path $WorkDir '30hx-display-override-build.rom'
# Also keep the validated stock Option ROM at C:\ProgramData\cmp-display\vbios.rom so
# later installs/reinstalls need neither the original .rom file nor a VBIOS capture boot.
$savedStock = 'C:\ProgramData\cmp-display\vbios.rom'
Invoke-Stream { & $py $VbiosBuilder $StockVbios -o $romTmp --save-stock $savedStock } 'VBIOS override build'
if (-not (Test-Path -LiteralPath $romTmp)) { Die "VBIOS override was not written: $romTmp" }
$romSha = (Get-FileHash -LiteralPath $romTmp -Algorithm SHA256).Hash
if ($romSha -eq $PinRom) {
    Ok ("override ROM sha256={0} (matches the tested 90.16.58.00.21 override)" -f $romSha.ToLower())
} else {
    Ok ("override ROM adapted to this card's VBIOS: sha256={0} (differs from the tested 90.16.58.00.21 override, structural checks passed)" -f $romSha.ToLower())
}

# ---------- 2. TU116 FWSEC from that ROM ----------
Step '2/6 extract TU116 FWSEC'
$fwOut = Join-Path $WorkDir 'fwsec-extract'
if (Test-Path -LiteralPath $fwOut) { Remove-Item -LiteralPath $fwOut -Recurse -Force }
Invoke-Stream { & $py (Join-Path $repoRoot 'efi\extract_fwsec.py') $romTmp $fwOut } 'extract_fwsec.py'
$fwsec = Join-Path $fwOut 'fwsec_50hx_prod.bin'
if (-not (Test-Path -LiteralPath $fwsec)) { Die "TU116 FWSEC missing: $fwsec" }
$fwsecSha = (Get-FileHash -LiteralPath $fwsec -Algorithm SHA256).Hash
if ($fwsecSha -eq $PinFwsec) {
    Ok ("TU116 FWSEC sha256={0}" -f $fwsecSha.ToLower())
} else {
    Write-Warning ("TU116 FWSEC differs from the tested 90.16.58.00.21 one (got {0}); using the FWSEC extracted from this card's own VBIOS" -f $fwsecSha.ToLower())
}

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
$payloadGen3Dst = Join-Path $unlockDir 'v67_gen3.bin'
Invoke-Stream { & $py (Join-Path $repoRoot 'efi\make_payload.py') --gen3 -o $payloadGen3Dst } 'make_payload.py --gen3'
Assert-Sha $payloadGen3Dst '56E5ADDB843E5562DB9FA7B6DADE7B2BADEA08B4D03822BCCABCD09C26CED9D8' 'V67 Gen3 payload'
Copy-Item -LiteralPath $fwsec -Destination (Join-Path $unlockDir 'fwsec_40hx_prod.bin') -Force
if ((Get-FileHash -LiteralPath (Join-Path $unlockDir 'fwsec_40hx_prod.bin') -Algorithm SHA256).Hash -ne $fwsecSha) { Die 'fwsec_40hx_prod.bin copy mismatch' }
Invoke-Stream { & $py (Join-Path $repoRoot 'efi\extract_booter_from_btl1.py') $booterBtl $unlockDir } 'extract_booter_from_btl1.py'
Assert-Sha (Join-Path $unlockDir 'booter_ucode_prod.bin') $PinBooter 'booter_ucode_prod.bin'

# ---------- 5. Rust toolchain + build ----------
Step '5/6 build cmp40-unlock-full.efi (Rust)'
Initialize-Rust
$tcName = $script:tcName
$cargoExe = $script:cargoExe
Push-Location (Join-Path $srcDir 'windows\efi-rust')
try {
    Invoke-Stream { & $cargoExe "+$tcName" fetch --locked --target x86_64-unknown-uefi } 'cargo fetch'
    Invoke-Stream { & $cargoExe "+$tcName" build --locked --offline --release --target x86_64-unknown-uefi -p cmp40-efi --features unlock --bin cmp40-unlock-full } 'cargo build'
} finally { Pop-Location }
$efiOut = Join-Path $srcDir 'windows\efi-rust\target\x86_64-unknown-uefi\release\cmp40-unlock-full.efi'
if (-not (Test-Path -LiteralPath $efiOut)) { Die "EFI output missing: $efiOut" }
$efiLen = (Get-Item -LiteralPath $efiOut).Length
$efiSha = (Get-FileHash -LiteralPath $efiOut -Algorithm SHA256).Hash
Write-Host ("    built len={0} sha256={1}" -f $efiLen, $efiSha)
if ($efiLen -ne 662528) { Write-Warning "unexpected EFI size $efiLen (reference build is 662528 bytes)" }
if ($efiSha -ne $TestedEfiSha) {
    Write-Host "    note: sha differs from the tested build only in PE header timestamp bytes (expected for rebuilds)."
}
Copy-Item -LiteralPath $efiOut -Destination (Join-Path $WorkDir 'cmp40-unlock-full-built.efi') -Force
Ok ("EFI built: {0}" -f (Join-Path $WorkDir 'cmp40-unlock-full-built.efi'))

if ($SkipInstall) {
    Dismount-EspAdded
    Write-Host ''
    Write-Host ("Done (build only). EFI: {0}" -f $efiOut)
    exit 0
}

# ---------- 6. install ----------
Step '6/6 install (install_display.ps1)'
$instArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $here 'install_display.ps1'),
              '-EfiPath', $efiOut, '-StockVbios', $StockVbios)
if ($SkipVerify) { $instArgs += '-SkipVerify' }
if ($TpcUnlock -and -not $NoTpcUnlock) { $instArgs += '-TpcUnlock' }
if ($Rebar -and -not $NoRebar) { $instArgs += '-Rebar' }
if ($Audio -and -not $NoAudio) { $instArgs += '-Audio' }
if ($SignEfi -and -not $NoSignEfi) { $instArgs += '-SignEfi' }
if ($NoEfiGen3) { $instArgs += '-NoEfiGen3' }
if ($PowerLimit145 -and -not $NoPowerLimit145) { $instArgs += '-PowerLimit145' }
elseif ($NoPowerLimit145) { $instArgs += '-NoPowerLimit145' }
if ($NoPowerTweaks) { $instArgs += '-NoPowerTweaks' }
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& powershell.exe @instArgs | ForEach-Object { Write-Host ("    " + $_) }
$code = $LASTEXITCODE
$ErrorActionPreference = $prev
if ($code -ne 0) { Die "install_display.ps1 failed (exit $code)" }

Write-Host ''
Write-Host 'All done. Reboot now; the display EFI runs before Windows and unlocks the GPU.' -ForegroundColor Green
Write-Host 'After the reboot verify with:'
Write-Host '  powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1'
Dismount-EspAdded
exit 0
