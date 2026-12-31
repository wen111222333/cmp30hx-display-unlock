<#
.SYNOPSIS
Verify a release zip against SHA256SUMS.txt (and print the SHA-256).
.DESCRIPTION
Looks for cmp30hx-display-unlock.zip (or -ZipPath) and SHA256SUMS.txt next to
it / in the current folder / in the repo parent folder. Compares the SHA-256
line "<hash>  <file name>" with the actual file. Exit 0 = match, 1 = mismatch
or missing file.
.EXAMPLE
powershell -ExecutionPolicy Bypass -File .\scripts\verify_release.ps1
powershell -ExecutionPolicy Bypass -File .\scripts\verify_release.ps1 -ZipPath D:\cmp30hx-display-unlock.zip -SumsPath D:\SHA256SUMS.txt
#>
param(
    [string]$ZipPath = '',
    [string]$SumsPath = ''
)
$ErrorActionPreference = 'Stop'
$zipName = 'cmp30hx-display-unlock.zip'
$here = $PSScriptRoot
$repoRoot = Split-Path -Parent $here

function Find-File([string]$name, [string[]]$dirs) {
    foreach ($d in $dirs) {
        if (-not $d) { continue }
        $p = Join-Path $d $name
        if (Test-Path -LiteralPath $p) { return (Resolve-Path -LiteralPath $p).Path }
    }
    return $null
}

if (-not $ZipPath) {
    $zipName = $zipName
    $dirs = @((Get-Location).Path, $repoRoot, (Split-Path -Parent $repoRoot), $here)
    $ZipPath = Find-File $zipName $dirs
    if (-not $ZipPath) {
        Write-Host ("[!] 找不到 {0}：请把 zip 放在当前目录 / 仓库目录 / 上一级目录，或用 -ZipPath 指定。" -f $zipName)
        exit 1
    }
}
if (-not (Test-Path -LiteralPath $ZipPath)) { Write-Host ("[!] 找不到文件: " + $ZipPath); exit 1 }
$ZipPath = (Resolve-Path -LiteralPath $ZipPath).Path
$zipDir = Split-Path -Parent $ZipPath
$zipLeaf = Split-Path -Leaf $ZipPath
if (-not $SumsPath) {
    $SumsPath = Find-File 'SHA256SUMS.txt' @($zipDir, (Get-Location).Path, $repoRoot)
}
$actual = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash.ToLower()
Write-Host ("文件   : {0}" -f $ZipPath)
Write-Host ("大小   : {0:N0} 字节" -f (Get-Item -LiteralPath $ZipPath).Length)
Write-Host ("SHA-256: {0}" -f $actual)
if (-not $SumsPath -or -not (Test-Path -LiteralPath $SumsPath)) {
    Write-Host '[!] 没有找到 SHA256SUMS.txt（可放在 zip 同目录，或用 -SumsPath 指定）；请手动对照 Release 页面上的 SHA-256。'
    exit 1
}
$line = @(Get-Content -LiteralPath $SumsPath -Encoding UTF8 | Where-Object { $_ -match '^\s*[0-9a-fA-F]{64}\s+' -and ($_ -match [regex]::Escape($zipLeaf)) } | Select-Object -First 1)
if ($line.Count -eq 0) {
    Write-Host ("[!] {0} 里没有 {1} 的记录（{2}）" -f $SumsPath, $zipLeaf, $SumsPath)
    exit 1
}
$expected = ($line[0].Trim() -split '\s+')[0].ToLower()
if ($expected -eq $actual) {
    Write-Host ("[OK] SHA-256 一致（{0}）" -f $SumsPath)
    exit 0
} else {
    Write-Host ("[FAIL] SHA-256 不一致！`n  期望: {0}`n  实际: {1}" -f $expected, $actual)
    exit 1
}
