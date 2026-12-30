# efi/vbiosdump — automatic VBIOS capture (`VBIOSDUMP.EFI`)

Small Rust UEFI application (`uefi = 0.41.0`, built with
`stable-x86_64-pc-windows-gnu` + target `x86_64-unknown-uefi`) that dumps the
CMP 30HX VBIOS from the card without GPU-Z, Windows drivers, or flash access.

> The installer's preferred capture path is now the in-Windows grabber
> `tools/vbiosgrab` (GPU-Z style, temporary signed driver, no reboot). This
> UEFI dumper is the automatic fallback when that is blocked or unavailable
> (and can still be armed manually with `scripts\build_and_install.ps1 -AutoDump`).

## Why not the PCI ROM BAR

On the ASUS CMP 30HX (3D controller, `10de:2189`):

- PCI config `0x30` (expansion ROM BAR) is hardwired to zero — writing all
  ones reads back `0x00000000`, so there is no ROM address window;
- the MSI H81 firmware also leaves `EFI_PCI_IO_PROTOCOL.RomImage/RomSize` at
  zero for every PCI device.

## What it does instead

The GPU exposes its VBIOS flash in the "PROM" window of its own BAR0:
`NV_PROM_DATA(i) = BAR0 + 0x300000 + i` (same window NVIDIA's RM driver uses
on Turing in `kern_vbios_tu102.c`).

1. Find `10de:2189`, its upstream root port, and BAR0 (`0xf6000000` here).
2. Enable PCI memory decode on the GPU (firmware leaves command = 0) and keep
   it enabled on the root port.
3. Read 1 MiB from `BAR0 + 0x300000`; the first bytes are `55 AA 79 EB ...`.
4. Restore the command register (no flash/OTP writes, no other register
   writes).
5. Write `\EFI\30HX\VBIOS_RAW.ROM` and diagnostics to
   `\EFI\30HX\VBIOSDUMP.TXT` on the ESP from which it was loaded.

The first `0x4FE00` bytes are the stock Option ROM (SHA-256
`107fab88d5c6f51a345bf0fe9ce7b3941631b43ed4ef80b7a7c5ba3e4b3a6d46`);
`vbios/build_30hx_display_vbios.py` accepts this raw dump directly (it uses
`data[:0x4FE00]`).

## Build

Cargo/GNU ld fails from the non-ASCII repo path, so copy the crate to an ASCII
directory first (the installer does this automatically in
`C:\ProgramData\cmp-display\work\vbiosdump-build`):

```powershell
$dst = 'C:\ProgramData\cmp-display\work\vbiosdump-build'
New-Item -ItemType Directory -Force "$dst\src" | Out-Null
Copy-Item Cargo.toml, Cargo.lock $dst -Force
Copy-Item src\main.rs "$dst\src\main.rs" -Force
Push-Location $dst
cargo +stable-x86_64-pc-windows-gnu build --locked --release --target x86_64-unknown-uefi
Pop-Location
# -> target\x86_64-unknown-uefi\release\cmp30hx-vbiosdump.efi (17,920 bytes)
```

## How the installer uses it

`scripts/build_and_install.ps1 -AutoDump` (used by `CMP30HX-Setup.exe` when no
stock VBIOS file is found):

1. If `Q:\EFI\30HX\VBIOS_RAW.ROM` exists and its first `0x4FE00` bytes hash to
   the pinned Option ROM, copy it to `C:\ProgramData\cmp-display\vbios.rom`,
   delete the ESP copy, and continue the normal build + install.
2. Otherwise build `VBIOSDUMP.EFI`, copy it to `\EFI\30HX\VBIOSDUMP.EFI`,
   arm a one-shot `BootNext` (`uefi_boot_helper.py --arm-oneshot`), optionally
   register the one-shot AtLogon resume task (`-ResumeExe`), and exit with
   code 42. `BootOrder` is never modified.

The next boot runs the dumper once before Windows; Windows then starts from
`BootOrder` as usual. Nothing is flashed and no fuse is touched.
