<#
.SYNOPSIS
Double-click one-click installer for the CMP 30HX (TU116) display unlock.

.DESCRIPTION
Launched by ..\OneClick-Install.cmd (or run directly).  It:
  1. asks for administrator rights (UAC),
  2. asks for your own stock CMP 30HX VBIOS dump (GPU-Z "Save BIOS" .rom,
     or a file dropped onto the .cmd / passed as -StockVbios),
  3. runs scripts\build_and_install.ps1 (builds the EFI from source and
     installs everything: override ROM, registry profile, ESP EFI, SYSTEM
     tasks CMP30HX-DisplayBootNext + CMP30HX-Gen3Speed, one-shot BootNext),
  4. offers to reboot now.

Nothing is flashed to SPI and no fuse is programmed.

.PARAMETER StockVbios
Path to the stock VBIOS dump.  If omitted, a file dialog is shown.

.PARAMETER NoRebootPrompt
Do not ask about rebooting (for scripted runs / tests).
#>
param(
    [string]$StockVbios = '',
    [switch]$NoRebootPrompt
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

# ---------- pick the stock VBIOS ----------
if (-not $StockVbios) {
    $initial = [Environment]::GetFolderPath('UserProfile')
    foreach ($cand in @((Join-Path $initial 'Downloads'), (Join-Path $initial 'Desktop'), $initial)) {
        if (Test-Path -LiteralPath $cand) { $initial = $cand; break }
    }
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = 'Select your stock CMP 30HX VBIOS dump (GPU-Z "Save BIOS" .rom, 90.16.58.00.21)'
    $dlg.Filter = 'VBIOS dump (*.rom;*.bin)|*.rom;*.bin|All files (*.*)|*.*'
    $dlg.InitialDirectory = $initial
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
        Write-Host 'No VBIOS file selected - cancelled.'
        Start-Sleep -Seconds 2
        exit 1
    }
    $StockVbios = $dlg.FileName
}
if (-not (Test-Path -LiteralPath $StockVbios)) {
    Write-Host "VBIOS file not found: $StockVbios"
    Read-Host 'Press Enter to close'
    exit 1
}
$StockVbios = [IO.Path]::GetFullPath($StockVbios)
Write-Host ("Using stock VBIOS: {0}" -f $StockVbios)
Write-Host ''

New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$t0 = Get-Date
try {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $builder -StockVbios $StockVbios 2>&1 |
        ForEach-Object { Write-Host $_ } |
        Tee-Object -FilePath $logFile
    $code = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prevEap
}
$elapsed = [Math]::Round(((Get-Date) - $t0).TotalSeconds, 1)

Write-Host ''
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
