<#
.SYNOPSIS
Switch the CMP 30HX PCIe link target: Gen3 (fallback Gen2) or Gen2 only.

.DESCRIPTION
Changes the PCIe target of the boot task CMP30HX-Gen3Speed (and applies it now
through CMP30HX-Gen3Set.exe -> RM BUS_SET_PCIE_SPEED):
  -Gen 3 (default): --gen 3 --wait 120 --fallback-gen2  (Gen3; if RM says Gen3
                    is not possible / times out on a Gen2-only slot, Gen2 x16)
  -Gen 2          : --gen 2 --wait 120                 (Gen2 x16 only)

Needs administrator rights (self-elevates). Also copied to
C:\ProgramData\cmp-display\set_pcie_gen.ps1 by the installer.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File .\scripts\set_pcie_gen.ps1 -Gen 2
powershell -ExecutionPolicy Bypass -File .\scripts\set_pcie_gen.ps1 -Gen 3
#>
param(
    [ValidateSet(2, 3)][int]$Gen = 3,
    [int]$Wait = 30,
    [switch]$SkipTaskUpdate
)
$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $q = { param($s) '"' + ($s -replace '"', '\"') + '"' }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (& $q $PSCommandPath), '-Gen', [string]$Gen, '-Wait', [string]$Wait)
    if ($SkipTaskUpdate) { $argList += '-SkipTaskUpdate' }
    $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList -PassThru -Wait
    exit $p.ExitCode
}

$InstallDir = 'C:\ProgramData\cmp-display'
$exe = Join-Path $InstallDir 'CMP30HX-Gen3Set.exe'
$taskName = 'CMP30HX-Gen3Speed'
if ($Gen -eq 2) {
    $taskArgs = '--gen 2 --wait 120'
    $nowArgs = @('--gen', '2', '--wait', [string]$Wait)
    $modeText = 'Gen2 x16（约 6 GB/s）'
    $taskDesc = 'CMP 30HX PCIe Gen2 link setter (RM BUS_SET_PCIE_SPEED 2)'
} else {
    $taskArgs = '--gen 3 --wait 120 --fallback-gen2'
    $nowArgs = @('--gen', '3', '--wait', [string]$Wait, '--fallback-gen2')
    $modeText = 'Gen3 x16（失败时回退 Gen2 x16）'
    $taskDesc = 'CMP 30HX PCIe Gen3 link setter (RM BUS_SET_PCIE_SPEED 3; falls back to Gen2)'
}

if (-not (Test-Path -LiteralPath $exe)) {
    Write-Host ("找不到 {0}：请先运行 CMP30HX-Setup.exe 安装。" -f $exe)
    exit 1
}

Write-Host ("[+] 目标: {0}" -f $modeText)
Write-Host ("[+] 立即尝试: CMP30HX-Gen3Set.exe " + ($nowArgs -join ' '))
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
try {
    $o = & $exe @nowArgs 2>&1 | Out-String
    $code = $LASTEXITCODE
} finally { $ErrorActionPreference = $prev }
if ($o.Trim()) { Write-Host $o.TrimEnd() }
if ($code -ne 0) {
    if ($Gen -eq 2 -and $o -match 'before \[cur=Gen3') {
        Write-Host '[i] 当前链路已是 Gen3，RM 不支持在线降级到 Gen2；开机任务已改为 Gen2 目标，重启后生效。'
        $code = 0
    } else {
        Write-Host ("[!] 本次设置未成功（exit={0}）；详见 {1}\gen3-set.log（重启后开机任务会再试）" -f $code, $InstallDir)
    }
}

if (-not $SkipTaskUpdate) {
    $t = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    try {
        if ($t) {
            $a = New-ScheduledTaskAction -Execute $exe -Argument $taskArgs
            Set-ScheduledTask -TaskName $taskName -Action $a -ErrorAction Stop | Out-Null
            Write-Host ("[+] 开机任务 {0} 已更新为: {1}" -f $taskName, $taskArgs)
        } else {
            $a = New-ScheduledTaskAction -Execute $exe -Argument $taskArgs
            $t1 = New-ScheduledTaskTrigger -AtStartup
            $t2 = New-ScheduledTaskTrigger -AtStartup; $t2.Delay = 'PT10S'
            $t3 = New-ScheduledTaskTrigger -AtStartup; $t3.Delay = 'PT45S'
            $t4 = New-ScheduledTaskTrigger -AtLogOn; $t4.Delay = 'PT5S'
            $t5 = New-ScheduledTaskTrigger -AtLogOn; $t5.Delay = 'PT60S'
            $wakeSub = '<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name="Microsoft-Windows-Power-Troubleshooter"] and EventID=1]]</Select></Query></QueryList>'
            $t6 = New-CimInstance -ClassName MSFT_TaskEventTrigger -Namespace root/Microsoft/Windows/TaskScheduler -Property @{ Enabled = $true; Subscription = $wakeSub } -ClientOnly
            $t6.PSObject.TypeNames.Insert(0, 'Microsoft.Management.Infrastructure.CimInstance#MSFT_TaskTrigger')
            $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
            $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
            Register-ScheduledTask -TaskName $taskName -Action $a -Trigger @($t1, $t2, $t3, $t4, $t5, $t6) -Principal $principal -Settings $settings -Force -Description $taskDesc | Out-Null
            Write-Host ("[+] 开机任务 {0} 不存在，已按新目标注册: {1}" -f $taskName, $taskArgs)
        }
    } catch {
        Write-Host ("[!] 更新开机任务失败: " + $_.Exception.Message)
    }
}

if ($code -eq 0) { Write-Host ("[+] 完成: PCIe 目标 = {0}" -f $modeText) }
exit $code
