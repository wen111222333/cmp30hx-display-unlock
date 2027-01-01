# Windows install & boot persistence scripts

All scripts run from an elevated PowerShell. They never touch SPI flash, OTP
fuses, `bootmgfw.efi`, the BCD, or `\EFI\Boot\bootx64.efi`.

## Files

| file | purpose |
|---|---|
| `CMP30HX-Setup.exe` (built; not tracked - `tools/oneclick/build.ps1`, included in Release zip) | **double-click GUI installer (recommended, v1.2.2, display name "30HX 解锁工具")**: window/header title 30HX 解锁工具; thin progress bar (marquee while reading status / restore / utility ops, determinate install steps 6→100 %); auto-elevates, finds a VBIOS dump or captures one automatically; header banner with 关于 / 检查更新 buttons + tooltips; compact status card (`status_summary.ps1 -Compact`) + log box + flat utility row (刷新状态 / 跑分·自检 / 检查与修复 / 收集报告 / 救急恢复 / 清理旧版 / 切 Gen3 / 切 Gen2) + primary row (开始安装 or 立即重启 / 稍后重启 / 打开日志 / 恢复原状（卸载）); the seven options (开核, ReBAR, 音频 HDA experimental, Secure Boot self-sign, EFI Gen3 stage, Gen3 稳定性 default ON, 145 W 功耗墙开机保持 default OFF) are collapsed inside 高级选项 ▾; remembers choices in `gui-prefs.ini`, auto-opens the log on failure; CLI modes `--status` / `--self-test` / `--collect` / `--clean-old`; streams logs, offers 立即重启 / 稍后重启; source `../tools/oneclick/CMP30HXSetup.cs` |
| `status_summary.ps1` | quick read-only status summary (device, driver + `nvlddmkm.sys` signer, Display Attached/Active, PCIe link via `CMP30HX-Gen3Set.exe --status`, Fast Startup / PCIe ASPM, last `verify-last.txt`, task states + trigger count); default full output for reports, `-Compact` gives the 4-5 line status card used by the GUI (`powershell -ExecutionPolicy Bypass -File scripts\status_summary.ps1 [-Compact]`); installed to `C:\ProgramData\cmp-display\` |
| `boot_health.ps1` | boot health log: appends one line per boot to `work\boot-health.log` (reads all EFI logs of this boot - both the Gen3 stage log and the display stage log - instead of only the newest file; EFI log ran this boot, `HANDOFF_READY`, Gen3 stage, `FUSE_DISPLAY ran`, `sms=`, driver, Display Attached/Active, PCIe link generation, verdict OK/CHECK); runs from the SYSTEM task `CMP30HX-BootHealth` at boot+70 s; installed to `C:\ProgramData\cmp-display\` |
| `power_mode.ps1` | power-limit preset + persistent boot apply: `-Status` (shows current/default/min/max, saved target, task state), `-Limit 125|145` (first change saves `OriginalLimitW` and updates `TargetLimitW` in `power-limit-before.json`, applies `nvidia-smi -pl` now, and registers SYSTEM task `CMP30HX-PowerLimit` AtStartup +45 s running `power_mode.ps1 -Apply`; even if the immediate apply fails before the driver is ready, the task is still registered and retries up to 24×5 s until ready), `-Restore` (removes the task, restores the original limit, deletes the json); GUI checkbox / installer `-PowerLimit145` / `-NoPowerLimit145` call this script; `uninstall_display.ps1` / `emergency_restore.ps1` also remove the task and restore it; installed to `C:\ProgramData\cmp-display\` |
| `verify_release.ps1` / `../Verify-Release.cmd` | compare a release zip's SHA-256 with `SHA256SUMS.txt` (zip looked up in current folder / repo / parent folder; `-ZipPath` and `-SumsPath` override) |
| `collect_reports.ps1` | packs the newest desktop reports (检查与修复 / 诊断报告), work reports + `setup-gui-*.log`, `gen3-set.log`, `display-autostart.log`, `verify-last.txt`, `power-before-unlock.json`, live `status-summary.txt` and `nvidia-smi.csv` into `Desktop\CMP30HX-报告包-yyyyMMdd-HHmmss.zip` (`-OutDir` to change); used by the GUI 收集报告 button; installed to `C:\ProgramData\cmp-display\` |
| `emergency_restore.ps1` / `../Emergency-Restore.cmd` | emergency rollback that needs no EFI / GPU driver / Python (usable from WinRE or Safe Mode; built-in `schtasks`, `bcdedit`, `mountvol`, `reg`, `powercfg`): deletes CMP30HX-* tasks, removes ESP `\EFI\30HX\BOOTX64.EFI` + `DISPLAY.EFI` + `TPC/REBAR/GEN3.CFG`, clears BootNext and deletes the `CMP30HX NOFLR Display` firmware entry, restores `backup\reg-before-display.reg` then removes our profile values, restores Fast Startup / PCIe ASPM originals (`power-before-unlock.json`); keeps `vbios.rom` and the self-signed cert; used by the GUI 救急恢复 button |
| `../OneClick-Install.cmd` | console double-click entry: runs `oneclick_install.ps1` (auto VBIOS capture; 开核 off by default, `-TpcUnlock` opts in) |
| `oneclick_install.ps1` | self-elevating console wrapper: runs `build_and_install.ps1` (with `-StockVbios` or `-AutoDump`), tees log to `C:\ProgramData\cmp-display\work\oneclick-*.log`, asks `Reboot now? [Y/n]`; `-NoRebootPrompt`, `-TpcUnlock`, `-NoTpcUnlock` (compat, default anyway), `-Rebar`, `-NoRebar`, `-SignEfi`, `-NoSignEfi`, `-NoEfiGen3`, `-PowerLimit145`, `-NoPowerLimit145` |
| `build_and_install.ps1` | one-click build + install: stock VBIOS or `-AutoDump` (VbiosGrab in Windows, fallback UEFI dumper + one-shot `CMP30HX-DumpResume` resume) -> structure-driven override ROM + FWSEC -> EFI build -> `install_display.ps1`; options `-StockVbios`, `-AutoDump`, `-TpcUnlock` (opt-in 24 SM; default 22 SM), `-Rebar` (opt-in experimental 8 GiB ReBAR; default OFF), `-NoRebar`, `-SignEfi` (opt-in Secure Boot self-sign; default OFF), `-NoSignEfi`, `-NoEfiGen3` (disable the default EFI Gen3 stage; GEN3.CFG=0), `-PowerLimit145` (apply 145 W and register `CMP30HX-PowerLimit` boot task), `-NoPowerLimit145` (restore original 125 W and remove the task), `-NoPowerTweaks` (keep Fast Startup / PCIe ASPM unchanged), `-SkipInstall`, `-SkipVerify`, `-WorkDir`, `-ForceRebuild` HDA audio: `-Audio` / `-NoAudio` (experimental, default OFF); default VBIOS override = full TU116 `585ecb87…` |
| `install_display.ps1` | one-shot installer: EFI copy to ESP as `BOOTX64.EFI` + `DISPLAY.EFI` (same binary; `-NoEfiGen3` writes `\EFI\40HX\GEN3.CFG=0`, default `=1`: `BOOTX64.EFI` = EFI Gen3 stage -> `DISPLAY.EFI` = display stage -> Windows) (optional `-SignEfi`: signs both copies with a self-signed code-signing cert signs the ESP EFI with a self-signed code-signing cert `CN=CMP30HX-EFI-SelfSign` and exports `C:\ProgramData\cmp-display\CMP30HX-SB.cer`; append it to BIOS Authorized Signatures (db) yourself), `\EFI\40HX\TPC.CFG` + `REBAR.CFG` + `GEN3.CFG` policies, VBIOS override, registry profile, SYSTEM startup task (`CMP30HX-DisplayBootNext`), Gen3 task (`CMP30HX-Gen3Speed`, 6 triggers: boot, boot+10s, boot+45s, logon+5s, logon+60s, wake-from-sleep), power tweaks (default ON: HiberbootEnabled=0 + PCIe ASPM AC/DC=0; originals saved once to `power-before-unlock.json`; `-NoPowerTweaks` restores/skips), power limit (`-PowerLimit145` -> `power_mode.ps1 -Limit 145`; `-NoPowerLimit145` -> `-Restore`), arms BootNext; releases the ESP drive letter again if it mounted one HDA audio: `-Audio` / `-NoAudio` writes `\EFI\40HX\AUDIO.CFG` (experimental, default OFF); default VBIOS override = full TU116 `585ecb87…` (`--display-only` fallback `8e958d28…`) |
| `uninstall_display.ps1` | rollback: removes tasks (DisplayBootNext / Gen3Speed / DumpResume / MaxPerf), releases the clock lock (`nvidia-smi -rgc`), removes registry values (restores backup), restores the saved power settings (`power-before-unlock.json`: HiberbootEnabled + PCIe ASPM AC/DC), removes ESP EFI (`BOOTX64.EFI`, `DISPLAY.EFI`) + dumper files + `TPC.CFG` + `REBAR.CFG` + `GEN3.CFG`, clears BootNext (keeps `CMP30HX-SB.cer` and the self-signed cert in LocalMachine\My); releases the ESP drive letter it mounted also removes `AUDIO.CFG` |
| `clean_old_tools.ps1` | full clean-up for old versions / conflicting 30HX tools (launcher `../Clean-Old.cmd`, GUI 清理旧版, `--clean-old`): runs `uninstall_display.ps1`, then backs up (to `work\backup\old-tools-*`) and removes conflicting third-party tasks (rommel / CMP30HXUnlocker / Gen2 AIO / UnlockTool / AutoHeal ...), leftover firmware boot entries, leftover ESP dirs (`\EFI\30HX`, `\EFI\40HX`, `\EFI\CMP30HX*`, ...), moves other-tool ProgramData folders (e.g. CMP30HXUnlocker) and fixes `RMPcieLinkSpeed=0x80000009 -> 5`; keeps `vbios.rom`, certs and caches |
| `display_autostart.ps1` | SYSTEM AtStartup task: reads the newest ESP EFI log, prunes old EFI logs (keeps 20), calls `display_bootnext_arm.py`; mounts the ESP only if needed and releases that drive letter afterwards |
| `display_bootnext_arm.py` | arms one-shot `BootNext` for the `CMP30HX NOFLR Display` EFI slot and keeps that slot out of `BootOrder` (`--uninstall` clears it); on every arm it also moves the real Windows Boot Manager entry (`\EFI\Microsoft\Boot\bootmgfw.efi`) to the front of `BootOrder`, ahead of device-less duplicate `Windows Boot Manager` entries that MSI H81 firmware promotes after a BootNext boot |
| `uefi_boot_helper.py` | NVRAM BootNext/BootOrder helper (from cat3399/cmp40hx-display-unlock, MIT) |
| `verify_display.ps1` | post-install / post-reboot verification: device OK, `Display Active: Enabled`, PCIe Gen3 x16 via CUDA bandwidth; writes `verify-last.txt`, exit 0=PASS / 2=FAIL |
| `pcie_bw_test.py` | CUDA pinned-memory bandwidth + integrity check used by `verify_display.ps1` (Gen3 x16 ~12 GB/s) |
| `performance_mode.ps1` | optional: registers SYSTEM task `CMP30HX-MaxPerf` (`nvidia-smi -lgc 1500,2100`) to stop idle/app-open display flicker; `-Disable` removes the task and runs `-rgc` |
| `set_pcie_gen.ps1` | switch the PCIe target of `CMP30HX-Gen3Speed` and apply it now: `-Gen 3` (default: `--gen 3 --wait 120 --fallback-gen2`) or `-Gen 2` (`--gen 2 --wait 120`). A Gen3→Gen2 downgrade cannot be done online on the test card (RM returns `0x56`), so it takes effect after the next reboot; `Check-And-Fix` keeps an explicit Gen2 target. When the task does not exist it is registered with the same 6 triggers as the installer |
| `bench_gpu.py` | GPU self-check / FP32 benchmark (CUDA driver API via ctypes, no extra packages): sustained FP32 GFLOPS, SM count, clocks/power/temperature sample under load, `nvcuvid.dll` / `nvEncodeAPI64.dll` presence, BAR1 total (8 GiB ReBAR vs stock). Run `python bench_gpu.py [seconds]`; Check-And-Fix runs it for 2 s in its report; `--stress N [--interval S]` runs sustained FP32 load and reports SM clock / power / temperature / utilization min-avg-max, throttle reasons and PASS/WARN/FAIL; `--json` for machine-readable output |
| `check_and_fix.ps1` | single check + auto-fix + report tool (launcher `../Check-And-Fix.cmd`): releases leftover ESP drive letters, rewrites missing `TPC.CFG=0` and `REBAR.CFG=0`, keeps an explicit `REBAR.CFG=1`, writes/validates `GEN3.CFG` (default `=1` when `DISPLAY.EFI` exists, `=0` for an old single-EFI install) and restores a missing `DISPLAY.EFI` from `BOOTX64.EFI`, re-applies GPU registry profile + `vbios` override (removes stale / high-risk keys), re-registers or re-enables `CMP30HX-DisplayBootNext` / `CMP30HX-Gen3Speed`, disables conflicting third-party tasks (Gen2 AIO / rommel / CMP30HXUnlocker / AutoHeal ...), deletes leftover firmware boot entries of other unlockers (after saving the list to `work\\bcd-firmware-before-*.txt`) and moves leftover ESP dirs (`\\EFI\\CMP30HX*`, `\\EFI\\30HXG3TEST`, `\\EFI\\CMPUNLOCKER` ...) to `work\\backup\\esp-leftover-*`, checks the ESP EFI signature (unsigned / signed subject) and the GPU driver name / Display Attached+Active / newest EFI log markers (warns when the 30HX PnP status is not OK / driver not loaded e.g. Code 43, nvidia-smi cannot communicate, or the driver differs from the tested one - e.g. renamed to GTX 1660 SUPER; the unlock requires a modified driver (RainCandy 621.72 is only a recommendation - fully tested - not a requirement; other modified drivers also work); the fully tested one is RainCandy's 621.72 modified driver showing 'NVIDIA CMP 30HX (RainCandy Technology)'; the official NVIDIA-signed driver was not made to work with the unlock (one report: device Error, possibly Code 43); the Secure Boot guidance also points to the optional self-signed EFI + `CMP30HX-SB.cer` db enrollment - and on Display Active != Enabled or missing HANDOFF_READY), reads `CMPUNLOCKER-REBAR` log lines + BAR1 for ReBAR status, reads the previous EFI log for the Gen3 stage (`CMPUNLOCKER-GEN3STAGE`, `POST_GEN3 Ok/FAILED`, `gpu_tls`, `port_tls`) and lists `nvcuvid.dll` / `nvEncodeAPI64.dll`, keeps an explicit Gen2 target set by `set_pcie_gen.ps1`, and when RM reports Gen1/Gen2-only first checks whether this boot's EFI logs contain the Gen3 stage (FLR=gen3-stage / CMPUNLOCKER-GEN3STAGE / POST_GEN3) - warning to reinstall/restore the two-stage EFI or restart first instead of blaming the slot (as in the Firefly-hello old single-stage EFI report) - then gives slot/BIOS guidance, re-arms `BootNext` via `display_bootnext_arm.py`, runs `CMP30HX-Gen3Set.exe --gen 3 --wait 20 --fallback-gen2` (or `--gen 2` in Gen2 mode), then collects the full read-only diagnostic report (OS/UEFI/Secure Boot, GPU + driver, registry profile, installed files, ESP EFI/TPC.CFG/EFI logs with temporary mount released afterwards, `bcdedit`, tasks, `gen3-set.log` etc., `verify_display.ps1`, `bench_gpu.py` for 2 s, automatic read-out with ReBAR/BAR1 and RMPcieLinkSpeed=0x80000009 detection); fixes RMPcieLinkSpeed 0x80000009 -> 5 with an explicit message; updates old CMP30HX-Gen3Speed installs to the 6 triggers (boot, boot+10 s, boot+45 s, logon+5 s, logon+60 s, wake-from-sleep Power-Troubleshooter event 1); on Gen3 failure distinguishes RM max=Gen1/cap=Gen1 (check the EFI Gen3 stage first, then slot/BIOS) from max=Gen3/cap=Gen3 but cur=Gen1 (training request failed); report section 1 lists HiberbootEnabled / power-before-unlock.json / PCIe ASPM; writes `CMP30HX-检查与修复-*.txt` + `CMP30HX-诊断报告-*.txt` on the Desktop and `report-*.txt` / `checkfix-*.txt` under `C:\ProgramData\cmp-display\work`; lists what cannot be fixed from Windows (Secure Boot, Legacy boot, firmware ignoring BootNext, missing EFI/installer files); also re-registers/enables `CMP30HX-BootHealth`, adds the wake-from-sleep trigger to `CMP30HX-Gen3Speed`, and the report includes the last 48 h WHEA/PCIe event-log excerpt + `boot-health.log` tail with automatic read-out |

## Install

### One-click (recommended)

Double-click `CMP30HX-Setup.exe` from the Release zip, or build it with
`tools/oneclick/build.ps1` (or use `OneClick-Install.cmd` for the console
version). No VBIOS file is required: the installer looks for one, otherwise it
captures the VBIOS from the card (`VbiosGrab` inside Windows; fallback: one
reboot with `VBIOSDUMP.EFI` and an automatic `--resume`).

Requires admin rights and network access. Missing tools are installed
automatically under `C:\ProgramData\cmp-display` (PortableGit, Python 3
embeddable, Rust GNU UEFI toolchain via rustup, `nv-uefi-unlocker` inputs).

Console equivalent:

```powershell
powershell -ExecutionPolicy Bypass -File .\oneclick_install.ps1                 # auto VBIOS
powershell -ExecutionPolicy Bypass -File .\oneclick_install.ps1 -TpcUnlock      # optional 24 SM (default: stock 22 SM)
```

### Manual build + install

```powershell
powershell -ExecutionPolicy Bypass -File .\build_and_install.ps1 -StockVbios <你的.rom>
# or: ... -AutoDump
```

Work dir: `C:\ProgramData\cmp-display\build`. Reboot after installing, then:

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
```

## ESP drive letter handling

The ESP has no drive letter by default. Scripts mount it as `Q:` only when
needed (read EFI logs, copy/remove EFI files, read a dump) and release **only
the letter they added themselves** when done, so Explorer does not keep showing
the EFI System Partition and other tools can mount it. A reboot task never
leaves `Q:` behind.

## Why the startup task is needed

The test board's firmware (MSI H81M-E33 V6.8) rewrites `BootOrder` after a
`BootNext` boot, so a fixed `BootOrder`-first EFI slot does not stay first.
Instead the EFI slot is kept out of `BootOrder` (Windows Boot Manager stays
first), and the SYSTEM startup task re-arms `BootNext` for the next boot after
every successful boot. If the EFI ever fails it returns control to firmware,
which falls through to Windows Boot Manager in `BootOrder`.

Failure guard: each boot the task checks the newest `\EFI\40HX\LOGS\L*.LOG`.
Without `HANDOFF_READY` it skips arming (`SKIP arm: ...`) so a broken EFI
cannot loop; old logs beyond the newest 20 are pruned.

## Rollback

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall_display.ps1
```

or run `CMP30HX-Setup.exe --uninstall`. Then reboot. If the machine ever fails
to boot, power off and pick **Windows Boot Manager** in the firmware boot menu
(F11), or from Windows run `uefi_boot_helper.py --cancel-next` as admin.
