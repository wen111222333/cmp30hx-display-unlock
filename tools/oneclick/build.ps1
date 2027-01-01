<#
.SYNOPSIS
Build CMP30HX-Setup.exe (the "30HX 解锁工具" GUI installer) from source.

.DESCRIPTION
The repository does not commit the compiled CMP30HX-Setup.exe: it is built
from CMP30HXSetup.cs + app.manifest with the .NET Framework 4 C# compiler
(csc.exe, no SDK).  The Release zip ships an EXE built from the tagged source
with this script.

Note: the in-box .NET Framework csc does not support /deterministic; every
build embeds a fresh PE timestamp and MVID, so rebuilding the same source
produces a different SHA-256.  Treat the source + version constants
(GuiVersion / ReleaseTag in CMP30HXSetup.cs) as canonical, and use the
printed size/SHA-256 only to record a particular build.

.PARAMETER OutFile
Output path. Defaults to CMP30HX-Setup.exe in the repository root (ignored by
git, placed next to OneClick-Install.cmd so the GUI can find scripts/).
#>
param(
    [string]$OutFile = ''
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = (Resolve-Path (Join-Path $here '..\..')).Path
if (-not $OutFile) { $OutFile = Join-Path $repo 'CMP30HX-Setup.exe' }
$OutFile = [IO.Path]::GetFullPath($OutFile)
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) {
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $csc)) { throw 'csc.exe (.NET Framework 4.x) not found' }
$src = Join-Path $here 'CMP30HXSetup.cs'
$manifest = Join-Path $here 'app.manifest'
$outDir = Split-Path -Parent $OutFile
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

& $csc /nologo /optimize+ /target:winexe "/win32manifest:$manifest" /r:System.Windows.Forms.dll /r:System.Drawing.dll "/out:$OutFile" "$src"
if ($LASTEXITCODE -ne 0) { throw "csc failed (exit $LASTEXITCODE)" }
if (-not (Test-Path -LiteralPath $OutFile)) { throw "build output not found: $OutFile" }

$ver = ''
$tag = ''
foreach ($ln in (Get-Content -LiteralPath $src -Encoding UTF8)) {
    if ($ln -match 'const\s+string\s+GuiVersion\s*=\s*"([^"]+)"') { $ver = $Matches[1] }
    if ($ln -match 'const\s+string\s+ReleaseTag\s*=\s*"([^"]+)"') { $tag = $Matches[1] }
}
$fi = Get-Item -LiteralPath $OutFile
$sha = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host ("built {0}" -f $fi.FullName)
Write-Host ("  bytes   : {0}" -f $fi.Length)
Write-Host ("  sha256  : {0}" -f $sha)
Write-Host ("  source  : tools\oneclick\CMP30HXSetup.cs (GuiVersion={0}, ReleaseTag={1})" -f $ver, $tag)
Write-Host '  note    : csc PE timestamp/MVID differ between rebuilds, so the hash is per-build, not a fixed source hash.'
