# tools/vbiosgrab — in-Windows VBIOS capture (GPU-Z style, no reboot)

`VbiosGrab.exe` (+ `VbiosGrab.cs`) reads the stock CMP 30HX VBIOS directly from
the card while Windows is running — no reboot, no GPU-Z, no flash access.

## How it works

GPU-Z captures the VBIOS the same way: it loads a small signed kernel driver
temporarily and reads the hardware from kernel mode. This tool does that with
the MIT-licensed, signed `inpoutx64.sys` (InpOut32/InpOutx64 by Phil Gibbons,
Highresolution Enterprises) instead of GPU-Z's own driver:

1. Find the GPU (`10de:2189`) memory BARs from its PnP resource list in
   `HKLM\SYSTEM\CurrentControlSet\Enum\PCI\VEN_10DE&DEV_2189...\LogConf`
   (`BootConfig` / `ConfigVector`, `CM_RESOURCE_LIST`).
2. Load `inpoutx64.sys` (next to the exe) as the temporary kernel service
   `Cmp30hxVbiosGrab`.
3. Map `BAR0 + 0x300000` (`NV_PROM_DATA(i)`, the flash window NVIDIA's RM
   driver uses on Turing; see `efi/vbiosdump/README.md`) read-only for 1 MiB
   and copy it to `C:\ProgramData\cmp-display\vbios.rom`.
4. Stop and delete the service again. The EXE checks that the dump starts with
   `55 AA`; the installer then verifies the pinned Option ROM SHA-256
   (`107fab88…`).

The card's PCI ROM BAR (config `0x30`) is hardwired to zero, so there is no
"normal" ROM window to read — this GPU-internal window is the only in-Windows
path. No flash/OTP writes and no GPU register writes are performed.

## Files

| file | purpose |
|---|---|
| `VbiosGrab.cs` | tool source (built with the built-in .NET Framework 4 x64 `csc.exe`, no SDK) |
| `inpoutx64.sys` | signed 64-bit driver from InpOut32 v1.5.0.1 (MIT, see `licenses/inpout32-MIT.txt`), SHA-256 `F8965FDCE668692C3785AFA3559159F9A18287BC0D53ABB21902895A8ECF221B` |

The installer copies both files to `C:\ProgramData\cmp-display\vbiosgrab\` and
compiles `VbiosGrab.exe` there at install time (or you can compile it yourself
with `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo
/optimize+ /out:VbiosGrab.exe VbiosGrab.cs`).

## Where it is used

`scripts/build_and_install.ps1 -AutoDump` (used by `CMP30HX-Setup.exe` when no
stock VBIOS file is found) tries, in order:

1. a valid `\EFI\30HX\VBIOS_RAW.ROM` left on the ESP by the UEFI dumper,
2. `C:\ProgramData\cmp-display\vbios.rom` saved by an earlier run,
3. **this in-Windows capture** (no reboot),
4. fallback only: the one-shot UEFI dumper `efi/vbiosdump` (reboot once, then
   the GUI resumes automatically).

If the driver is blocked (e.g. by security software or kernel-isolation
settings on newer Windows), `VbiosGrab.exe` exits non-zero and the installer
falls back to step 4 automatically.

## Notes

- Needs administrator rights (the installer is already elevated).
- The service name `Cmp30hxVbiosGrab` is unique to this tool and removed after
  every run (also on failure); a leftover from an interrupted run is cleaned
  up at the next start.
- After any successful build the installer also saves the validated stock
  Option ROM to `C:\ProgramData\cmp-display\vbios.rom`, so reinstalls need
  neither this grabber nor a VBIOS file.
