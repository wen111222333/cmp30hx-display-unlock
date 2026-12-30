# Windows install & boot persistence scripts

All scripts run from an elevated PowerShell. They never touch SPI flash, OTP
fuses, `bootmgfw.efi`, the BCD, or `\EFI\Boot\bootx64.efi`.

## Files

| file | purpose |
|---|---|
| `install_display.ps1` | one-shot installer: ESP EFI copy, VBIOS override build, registry profile, SYSTEM task, arm BootNext |
| `uninstall_display.ps1` | rollback: removes task, clears BootNext/BootOrder slot, removes registry values (restores backup), removes ESP EFI |
| `display_autostart.ps1` | SYSTEM AtStartup wrapper that calls `display_bootnext_arm.py` and logs to `C:\ProgramData\cmp-display\display-autostart.log` |
| `display_bootnext_arm.py` | arms one-shot `BootNext` for the `CMP30HX NOFLR Display` EFI slot and keeps that slot out of `BootOrder` (`--uninstall` clears it) |
| `uefi_boot_helper.py` | NVRAM BootNext/BootOrder helper (from cat3399/cmp40hx-display-unlock, MIT) |
| `pcie_bw_test.py` | post-boot verification: CUDA pinned-memory bandwidth + integrity check to confirm the active PCIe generation (Gen3 x16 ~12 GB/s) |

## Install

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
- arms one-shot `BootNext` for the next boot.

Reboot after installing. Connect the monitor to the 30HX DisplayPort (J1).

## Why the startup task is needed

The test board's firmware (MSI H81M-E33 V6.8) rewrites `BootOrder` after a
`BootNext` boot, so a fixed `BootOrder`-first EFI slot does not stay first.
Instead the EFI slot is kept out of `BootOrder` (Windows Boot Manager stays
first), and the SYSTEM startup task re-arms `BootNext` for the next boot after
every successful boot. If the EFI ever fails it returns control to firmware,
which falls through to Windows Boot Manager in `BootOrder`.

## Rollback

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall_display.ps1
```

Then reboot. If the machine ever fails to boot after an experiment, power off
and use the firmware boot menu (F11) to pick **Windows Boot Manager**, or from
Windows run `uefi_boot_helper.py --cancel-next` as administrator.
