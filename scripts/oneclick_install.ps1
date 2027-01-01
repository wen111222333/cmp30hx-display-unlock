<#
.SYNOPSIS
Double-click one-click installer for the CMP 30HX (TU116) display unlock.

.DESCRIPTION
Launched by ..\OneClick-Install.cmd (or run directly).  It:
  1. asks for administrator rights (UAC),
  2. finds your own stock CMP 30HX VBIOS dump automatically (a file dropped
     onto the .cmd / passed as -StockVbios, *30hx*.rom / *90.16.58*.rom in the
     repo, Desktop, Documents or Downloads, or a previously captured
     C:\ProgramData\cmp-display\vbios.rom),
  3. runs scripts\build_and_install.ps1: if no dump exists yet, the script
     first captures the VBIOS inside Windows, GPU-Z style (tools\vbiosgrab,
     temporary signed driver, no reboot).  Only if that fails it installs
     VBIOSDUMP.EFI, arms a one-shot BootNext, exits 42, and this script offers
     to reboot; after that reboot run it again and it imports the captured
     VBIOS and continues (builds the EFI from source, installs override ROM,
     registry profile, ESP EFI, SYSTEM tasks CMP30HX-DisplayBootNext +
     CMP30HX-Gen3Speed, one-shot BootNext),
  4. offers to reboot now once the install is complete.

Nothing is flashed to SPI and no fuse is programmed.

.PARAMETER StockVbios
Path to the stock VBIOS dump.  If omitted, a file dialog is shown.

.PARAMETER NoRebootPrompt
Do not ask about rebooting (for scripted runs / tests).

.PARAMETER TpcUnlock
Opt IN to the TPC/SM core unlock (开核): unlocks non-defective TPCs
(24 SM on this card).  Default (switch absent) is OFF: stock 22 SM.

.PARAMETER NoTpcUnlock
Keep the stock TPC/SM fuse configuration (this is already the default; the
switch is kept for compatibility with older callers).

.PARAMETER Rebar
Opt IN to the experimental 8 GiB ReBAR (EFI\40HX\REBAR.CFG=1).  Default OFF.

.PARAMETER NoRebar
Keep ReBAR OFF (REBAR.CFG=0, default).

.PARAMETER SignEfi
Opt IN to Secure Boot self-signing (signs the ESP EFI with a self-signed cert
and exports C:\ProgramData\cmp-display\CMP30HX-SB.cer; append it to BIOS db
yourself before enabling Secure Boot).  Default OFF.

.PARAMETER NoSignEfi
Do not self-sign the EFI (default).

.PARAMETER NoEfiGen3
Disable the default EFI Gen3 stage (GEN3.CFG=0; Gen3 then only via the Windows task).

.PARAMETER PowerLimit145
Opt IN to the 145 W power limit with boot persistence (power_mode.ps1 -Limit 145).
.PARAMETER NoPowerLimit145
Restore the stock 125 W limit and remove CMP30HX-PowerLimit.
#>
param(
    [string]$StockVbios = '',
    [switch]$NoRebootPrompt,
    [switch]$TpcUnlock,
    [switch]$NoTpcUnlock,
    [switch]$Rebar,
    [switch]$NoRebar,
    [switch]$SignEfi,
    [switch]$NoSignEfi,
    [switch]$NoEfiGen3,
    [switch]$PowerLimit145,
    [switch]$NoPowerLimit145
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# ---------- self elevation ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $q = { param($s) '"' + ($s -replace '"', '\"') + '"' }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (& $q $PSCommandPath))
    if ($StockVbios) { $argList += '-StockVbios'; $argList += (& $q $StockVbios) }
    if ($NoRebootPrompt) { $argList += '-NoRebootPrompt' }
    if ($TpcUnlock) { $argList += '-TpcUnlock' }
    if ($NoTpcUnlock) { $argList += '-NoTpcUnlock' }
    if ($Rebar) { $argList += '-Rebar' }
    if ($NoRebar) { $argList += '-NoRebar' }
    if ($SignEfi) { $argList += '-SignEfi' }
    if ($NoSignEfi) { $argList += '-NoSignEfi' }
    if ($NoEfiGen3) { $argList += '-NoEfiGen3' }
    if ($PowerLimit145) { $argList += '-PowerLimit145' }
    if ($NoPowerLimit145) { $argList += '-NoPowerLimit145' }
    try {
        $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -PassThru -Wait
        exit $p.ExitCode
    } catch {
        Write-Host 'Administrator rights are required. Right-click OneClick-Install.cmd and choose "Run as administrator".'
        Read-Host 'Press Enter to close'
        exit 1
    }
}

$here = $PSScriptRoot
$repoRoot = Split-Path -Parent $here
$builder = Join-Path $here 'build_and_install.ps1'
$logDir = 'C:\ProgramData\cmp-display\work'
$logFile = Join-Path $logDir ('oneclick-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

Write-Host ''
Write-Host '=============================================================='
Write-Host '  CMP 30HX (TU116) display unlock - one-click install'
Write-Host '=============================================================='
Write-Host ''

if (-not (Test-Path -LiteralPath $builder)) {
    Write-Host "Required file missing: $builder"
    Write-Host 'Make sure you extracted the whole repository ZIP and run OneClick-Install.cmd from its folder.'
    Read-Host 'Press Enter to close'
    exit 1
}

# ---------- pick the stock VBIOS (file on disk, saved dump, or auto-dump) ----------
function Find-StockVbios {
    $dirs = @($repoRoot, (Split-Path -Parent $repoRoot),
              [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('MyDocuments'),
              (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'))
    $cands = @()
    foreach ($d in $dirs) {
        if (-not $d -or -not (Test-Path -LiteralPath $d)) { continue }
        foreach ($pat in '*30hx*.rom', '*30hx*.bin', '*90.16.58*.rom') {
            try {
                foreach ($f in @(Get-ChildItem -LiteralPath $d -Recurse -Depth 3 -Filter $pat -File -ErrorAction SilentlyContinue)) {
                    $n = $f.Name.ToLowerInvariant()
                    if ($n -match 'override|final|var|mod|backup|cmpunlocker|gen2|patched') { continue }
                    if ($cands -notcontains $f.FullName) { $cands += $f.FullName }
                }
            } catch { }
            if ($cands.Count -gt 0) { break }
        }
        if ($cands.Count -gt 0) { break }
    }
    if ($cands.Count -eq 1) { return $cands[0] }
    if ($cands.Count -gt 1) {
        foreach ($c in $cands) { if ((Split-Path -Leaf $c).ToLowerInvariant() -match 'stock') { return $c } }
        return $null
    }
    $saved = 'C:\ProgramData\cmp-display\vbios.rom'
    if (Test-Path -LiteralPath $saved) { return $saved }
    return $null
}

$autoDump = $false
if (-not $StockVbios) {
    $StockVbios = Find-StockVbios
    if ($StockVbios) { Write-Host ("Auto-found stock VBIOS: {0}" -f $StockVbios) }
    else { $autoDump = $true }
}
if ($autoDump) {
    Write-Host 'No stock VBIOS file found - will capture it from the card (one reboot).'
} else {
    if (-not (Test-Path -LiteralPath $StockVbios)) {
        Write-Host "VBIOS file not found: $StockVbios"
        Read-Host 'Press Enter to close'
        exit 1
    }
    $StockVbios = [IO.Path]::GetFullPath($StockVbios)
    Write-Host ("Using stock VBIOS: {0}" -f $StockVbios)
}
Write-Host ''

New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$t0 = Get-Date
try {
    $builderArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $builder)
    if ($autoDump) { $builderArgs += '-AutoDump' } else { $builderArgs += @('-StockVbios', $StockVbios) }
    if ($TpcUnlock -and -not $NoTpcUnlock) { $builderArgs += '-TpcUnlock' }
    if ($Rebar -and -not $NoRebar) { $builderArgs += '-Rebar' }
    if ($SignEfi -and -not $NoSignEfi) { $builderArgs += '-SignEfi' }
    if ($NoEfiGen3) { $builderArgs += '-NoEfiGen3' }
    if ($PowerLimit145 -and -not $NoPowerLimit145) { $builderArgs += '-PowerLimit145' }
    elseif ($NoPowerLimit145) { $builderArgs += '-NoPowerLimit145' }
    & powershell.exe @builderArgs 2>&1 |
        ForEach-Object { Write-Host $_ } |
        Tee-Object -FilePath $logFile
    $code = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prevEap
}
$elapsed = [Math]::Round(((Get-Date) - $t0).TotalSeconds, 1)

Write-Host ''
if ($code -eq 42) {
    Write-Host '==============================================================' -ForegroundColor Yellow
    Write-Host ("  VBIOS AUTO-DUMP SCHEDULED ({0}s)" -f $elapsed) -ForegroundColor Yellow
    Write-Host '==============================================================' -ForegroundColor Yellow
    Write-Host ("  Log: {0}" -f $logFile)
    Write-Host ''
    Write-Host '  * Reboot now: VBIOSDUMP.EFI runs once before Windows, reads the VBIOS'
    Write-Host '    from the card, writes \EFI\30HX\VBIOS_RAW.ROM, then Windows starts.'
    Write-Host '  * After the reboot run OneClick-Install.cmd again; it picks up the dump'
    Write-Host '    automatically and finishes the install.'
    Write-Host ''
    if ($NoRebootPrompt) { exit 0 }
    $ans = Read-Host 'Reboot now to capture the VBIOS? [Y/n]'
    if ($ans -eq '' -or $ans -match '^(?i)y') {
        Write-Host 'Rebooting in 5 seconds...'
        & shutdown.exe /r /t 5 /c "CMP 30HX VBIOS auto-dump"
    } else {
        Write-Host 'Not rebooting. Reboot manually, then run OneClick-Install.cmd again.'
        Read-Host 'Press Enter to close'
    }
    exit 0
}
if ($code -ne 0) {
    Write-Host '==============================================================' -ForegroundColor Red
    Write-Host ("  INSTALL FAILED (exit {0}, {1}s)" -f $code, $elapsed) -ForegroundColor Red
    Write-Host '==============================================================' -ForegroundColor Red
    Write-Host ("  Full log: {0}" -f $logFile)
    Write-Host '  Common causes: no internet, Python 3 or Git missing, VBIOS dump not from a CMP 30HX 90.16.58.00.21.'
    Read-Host 'Press Enter to close'
    exit $code
}

Write-Host '==============================================================' -ForegroundColor Green
Write-Host ("  INSTALL COMPLETE ({0}s)" -f $elapsed) -ForegroundColor Green
Write-Host '==============================================================' -ForegroundColor Green
Write-Host ("  Log: {0}" -f $logFile)
Write-Host ''
Write-Host '  * Reboot now: the EFI runs before Windows, unlocks the display, and'
Write-Host '    the SYSTEM boot task sets PCIe Gen3 x16.'
Write-Host '  * Keep the monitor on the 30HX DisplayPort (J1).'
Write-Host '  * After the reboot verify with:'
Write-Host '      powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1'
Write-Host ''

if ($NoRebootPrompt) { exit 0 }

$ans = Read-Host 'Reboot now? [Y/n]'
if ($ans -eq '' -or $ans -match '^(?i)y') {
    Write-Host 'Rebooting in 5 seconds...'
    & shutdown.exe /r /t 5 /c "CMP 30HX display unlock installed"
    exit 0
}
Write-Host 'Not rebooting. Reboot manually when ready.'
Read-Host 'Press Enter to close'
exit 0
