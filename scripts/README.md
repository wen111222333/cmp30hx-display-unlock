# Windows install & boot persistence scripts

All scripts run from an elevated PowerShell. They never touch SPI flash, OTP
fuses, `bootmgfw.efi`, the BCD, or `\EFI\Boot\bootx64.efi`.

## Files

| file | purpose |
|---|---|
| `../CMP30HX-Setup.exe` | **double-click GUI installer (recommended)**: auto-elevates, auto-finds the stock VBIOS (`*30hx*.rom` / `*90.16.58*.rom` in exe dir/parent/Desktop/Documents/Downloads) or shows a file dialog, streams the build+install log, then offers 立即重启 / 稍后重启; source `../tools/oneclick/CMP30HXSetup.cs` |
| `../OneClick-Install.cmd` | console double-click entry (root): runs `oneclick_install.ps1`; pick VBIOS in the file dialog, build + install, offers reboot |
| `oneclick_install.ps1` | self-elevating wrapper: VBIOS file dialog (or `-StockVbios`), runs `build_and_install.ps1`, tees log to `C:\ProgramData\cmp-display\work\oneclick-*.log`, asks `Reboot now? [Y/n]`; `-NoRebootPrompt` for scripted runs |
| `build_and_install.ps1` | one-click: stock VBIOS -> override ROM + FWSEC -> nv-uefi-unlocker Booter -> payload -> clone cmpunlocker at dcdf63d + patch -> Rust toolchain + cargo build -> `install_display.ps1` (self-elevates, ~60 s warm) |
| `install_display.ps1` | one-shot installer: ESP EFI copy, VBIOS override build, registry profile, SYSTEM task, arm BootNext |
| `uninstall_display.ps1` | rollback: removes task, clears BootNext/BootOrder slot, removes registry values (restores backup), removes ESP EFI |
| `display_autostart.ps1` | SYSTEM AtStartup wrapper: checks the newest ESP EFI log, prunes old EFI logs (keeps 20), calls `display_bootnext_arm.py`, logs to `C:\ProgramData\cmp-display\display-autostart.log` |
| `display_bootnext_arm.py` | arms one-shot `BootNext` for the `CMP30HX NOFLR Display` EFI slot and keeps that slot out of `BootOrder` (`--uninstall` clears it) |
| `uefi_boot_helper.py` | NVRAM BootNext/BootOrder helper (from cat3399/cmp40hx-display-unlock, MIT) |
| `verify_display.ps1` | post-install / post-reboot verification: device OK, `Display Active: Enabled`, PCIe Gen3 x16 via CUDA bandwidth; writes `verify-last.txt`, exit 0=PASS / 2=FAIL |
| `pcie_bw_test.py` | CUDA pinned-memory bandwidth + integrity check used by `verify_display.ps1` (Gen3 x16 ~12 GB/s) |

## Install

### One-click (build + install)

Requires admin rights and network access. The script self-elevates and
installs anything missing automatically: Git (PortableGit from the
git-for-windows GitHub release) and Python 3 (python.org 3.12.10 embeddable
package) go to `C:\ProgramData\cmp-display` (`PortableGit\`, `python\`), the
Rust `stable-x86_64-pc-windows-gnu` toolchain (with target
`x86_64-unknown-uefi`) is installed via rustup, `nv-uefi-unlocker v2.3.0-rc5`
is downloaded, then everything is built and installed:

```powershell
powershell -ExecutionPolicy Bypass -File .\build_and_install.ps1 `
    -StockVbios <path>\30hx-stock-90.16.58.00.21.rom
```

Work dir: `C:\ProgramData\cmp-display\build` (~115 MB: cmpunlocker clone with
cargo target, nv-uefi-unlocker zip/extracted inputs, extracted FWSEC/ROM).
Options: `-WorkDir`, `-BooterBtl1 <booter_load_tu11x.bin>` (skip the download),
`-SkipInstall` (build only), `-SkipVerify`, `-ForceRebuild`.

### Manual (build first, then install)

1. Build the EFI (`..\efi\README.md`) -> `cmp40-unlock-full.efi`.
2. Get your own stock CMP 30HX VBIOS dump (`90.16.58.00.21`, full 1,047,040 B
   dump or 327,168 B Option ROM copy).
3. Run (elevated):

```powershell
powershell -ExecutionPolicy Bypass -File .\install_display.ps1 `
    -EfiPath <path>\cmp40-unlock-full.efi `
    -StockVbios <path>\30hx-stock-90.16.58.00.21.rom
```

The installer:

- copies the EFI to `<ESP>\EFI\30HX\BOOTX64.EFI`;
- builds and SHA-checks `C:\ProgramData\cmp-display\30hx-display-override-final.rom`;
- backs up the GPU class key to `C:\ProgramData\cmp-display\backup\reg-before-display.reg`;
- sets the registry profile (see `../README.md`);
- registers the `SYSTEM` AtStartup task `CMP30HX-DisplayBootNext`;
- copies `verify_display.ps1` + `pcie_bw_test.py` to `C:\ProgramData\cmp-display`;
- arms one-shot `BootNext` for the next boot;
- runs the post-install self-check (`-SkipVerify` skips it). Before the first
  reboot the check can legitimately show FAIL; run it again after the reboot:

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
```

Reboot after installing. Connect the monitor to the 30HX DisplayPort (J1).

## Why the startup task is needed

The test board's firmware (MSI H81M-E33 V6.8) rewrites `BootOrder` after a
`BootNext` boot, so a fixed `BootOrder`-first EFI slot does not stay first.
Instead the EFI slot is kept out of `BootOrder` (Windows Boot Manager stays
first), and the SYSTEM startup task re-arms `BootNext` for the next boot after
every successful boot. If the EFI ever fails it returns control to firmware,
which falls through to Windows Boot Manager in `BootOrder`.

## Failure guard and EFI log pruning

Each boot the task reads the newest `\EFI\40HX\LOGS\L*.LOG` on the ESP:

- contains `HANDOFF_READY` -> normal: arm `BootNext` for the next boot;
- missing `HANDOFF_READY` (failed/aborted EFI run) -> the task logs
  `SKIP arm: ...` and leaves `BootNext` unchanged, so a broken EFI cannot loop
  on every boot (the next boot goes straight to Windows Boot Manager). After
  fixing the EFI, re-arm manually with
  `python C:\ProgramData\cmp-display\display_bootnext_arm.py` (or rerun
  `install_display.ps1`);
- old EFI logs beyond the newest 20 are deleted (the ESP keeps only the recent
  history).

The task never touches BootOrder or any GPU state; it only reads the ESP logs
and writes the `BootNext` NVRAM variable.

## Rollback

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall_display.ps1
```

Then reboot. If the machine ever fails to boot after an experiment, power off
and use the firmware boot menu (F11) to pick **Windows Boot Manager**, or from
Windows run `uefi_boot_helper.py --cancel-next` as administrator.
