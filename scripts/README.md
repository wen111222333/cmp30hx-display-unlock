# Windows install & boot persistence scripts

All scripts run from an elevated PowerShell. They never touch SPI flash, OTP
fuses, `bootmgfw.efi`, the BCD, or `\EFI\Boot\bootx64.efi`.

## Files

| file | purpose |
|---|---|
| `../CMP30HX-Setup.exe` | **double-click GUI installer (recommended)**: auto-elevates, finds a VBIOS dump or captures one automatically, optional 开核 (TPC/SM) checkbox with confirmation, streams the build+install log, offers 立即重启 / 稍后重启, and has a 恢复原状（卸载） button; source `../tools/oneclick/CMP30HXSetup.cs` |
| `../OneClick-Install.cmd` | console double-click entry: runs `oneclick_install.ps1` (auto VBIOS capture; 开核 off by default, `-TpcUnlock` opts in) |
| `oneclick_install.ps1` | self-elevating console wrapper: runs `build_and_install.ps1` (with `-StockVbios` or `-AutoDump`), tees log to `C:\ProgramData\cmp-display\work\oneclick-*.log`, asks `Reboot now? [Y/n]`; `-NoRebootPrompt`, `-TpcUnlock`, `-NoTpcUnlock` (compat, default anyway) |
| `build_and_install.ps1` | one-click build + install: stock VBIOS or `-AutoDump` (VbiosGrab in Windows, fallback UEFI dumper + one-shot `CMP30HX-DumpResume` resume) -> structure-driven override ROM + FWSEC -> EFI build -> `install_display.ps1`; options `-StockVbios`, `-AutoDump`, `-TpcUnlock` (opt-in 24 SM; default 22 SM), `-SkipInstall`, `-SkipVerify`, `-WorkDir`, `-ForceRebuild` |
| `install_display.ps1` | one-shot installer: EFI copy to ESP, `\EFI\40HX\TPC.CFG` policy, VBIOS override, registry profile, SYSTEM startup task (`CMP30HX-DisplayBootNext`), Gen3 task (`CMP30HX-Gen3Speed`), arms BootNext; releases the ESP drive letter again if it mounted one |
| `uninstall_display.ps1` | rollback: removes tasks (DisplayBootNext / Gen3Speed / DumpResume / MaxPerf), releases the clock lock (`nvidia-smi -rgc`), removes registry values (restores backup), removes ESP EFI + dumper files + `TPC.CFG`, clears BootNext; releases the ESP drive letter it mounted |
| `display_autostart.ps1` | SYSTEM AtStartup task: reads the newest ESP EFI log, prunes old EFI logs (keeps 20), calls `display_bootnext_arm.py`; mounts the ESP only if needed and releases that drive letter afterwards |
| `display_bootnext_arm.py` | arms one-shot `BootNext` for the `CMP30HX NOFLR Display` EFI slot and keeps that slot out of `BootOrder` (`--uninstall` clears it) |
| `uefi_boot_helper.py` | NVRAM BootNext/BootOrder helper (from cat3399/cmp40hx-display-unlock, MIT) |
| `verify_display.ps1` | post-install / post-reboot verification: device OK, `Display Active: Enabled`, PCIe Gen3 x16 via CUDA bandwidth; writes `verify-last.txt`, exit 0=PASS / 2=FAIL |
| `pcie_bw_test.py` | CUDA pinned-memory bandwidth + integrity check used by `verify_display.ps1` (Gen3 x16 ~12 GB/s) |
| `performance_mode.ps1` | optional: registers SYSTEM task `CMP30HX-MaxPerf` (`nvidia-smi -lgc 1500,2100`) to stop idle/app-open display flicker; `-Disable` removes the task and runs `-rgc` |
| `check_and_fix.ps1` | single check + auto-fix + report tool (launcher `../Check-And-Fix.cmd`): releases leftover ESP drive letters, rewrites missing `TPC.CFG=0`, re-applies GPU registry profile + `vbios` override (removes stale / high-risk keys), re-registers or re-enables `CMP30HX-DisplayBootNext` / `CMP30HX-Gen3Speed`, disables conflicting third-party tasks (Gen2 AIO / rommel / CMP30HXUnlocker / AutoHeal ...), deletes leftover firmware boot entries of other unlockers (after saving the list to `work\\bcd-firmware-before-*.txt`) and moves leftover ESP dirs (`\\EFI\\CMP30HX*`, `\\EFI\\30HXG3TEST`, `\\EFI\\CMPUNLOCKER` ...) to `work\\backup\\esp-leftover-*`, checks the GPU driver name / Display Attached+Active / newest EFI log markers (warns when the 30HX PnP status is not OK / driver not loaded e.g. Code 43, nvidia-smi cannot communicate, or the driver differs from the tested one - e.g. renamed to GTX 1660 SUPER; the unlock requires a modified driver: the tested 621.72 is RainCandy's modified driver showing 'NVIDIA CMP 30HX (RainCandy Technology)'; the official NVIDIA-signed driver was not made to work with the unlock (one report: device Error, possibly Code 43) - and on Display Active != Enabled or missing HANDOFF_READY) and gives slot/BIOS guidance when RM reports Gen1/Gen2-only, re-arms `BootNext` via `display_bootnext_arm.py`, runs `CMP30HX-Gen3Set.exe --gen 3 --wait 20`, then collects the full read-only diagnostic report (OS/UEFI/Secure Boot, GPU + driver, registry profile, installed files, ESP EFI/TPC.CFG/EFI logs with temporary mount released afterwards, `bcdedit`, tasks, `gen3-set.log` etc., `verify_display.ps1`, automatic read-out); writes `CMP30HX-检查与修复-*.txt` + `CMP30HX-诊断报告-*.txt` on the Desktop and `report-*.txt` / `checkfix-*.txt` under `C:\ProgramData\cmp-display\work`; lists what cannot be fixed from Windows (Secure Boot, Legacy boot, firmware ignoring BootNext, missing EFI/installer files) |

## Install

### One-click (recommended)

Double-click `CMP30HX-Setup.exe` (or `OneClick-Install.cmd` for the console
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
