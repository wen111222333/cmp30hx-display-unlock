# CMP30HX-Gen3Set (PCIe Gen3 link setter)

`Gen3Set.cs` is the repository's own PCIe Gen3 setter for the CMP 30HX
(`10de:2189`). It replaces the boot task from an older third-party unlocker
(`CMP30HX-PCIe-Speed` -> `CMP30HXUnlocker.exe --set-gen 3 --wait 30`).

## What it does

1. Opens `\\.\NvAdminDevice` and enumerates adapters (WDDM, then TCC).
2. Opens an RM session through the NvAdminDevice escape interface
   (`NV01_ROOT_CLIENT` -> `NV01_DEVICE_0` -> `NV20_SUBDEVICE_0`), the same
   path the `40hxcore` tools use (MIT, see `../../THIRD_PARTY_NOTICES.md`).
3. Matches the GPU by `NV2080_CTRL_BUS_GET_PCI_INFO` device id `0x218910DE`
   and reads the link with `NV2080_CTRL_BUS_GET_INFO_V2`
   (`cur / max speed+width`, `genInfo cap/cur/gpu`, `speedChangesDisabled`).
4. If the link is below the requested generation, issues
   `NV2080_CTRL_CMD_BUS_SET_PCIE_SPEED` (`0x20801805`, `--gen 3` -> 8.0 GT/s),
   re-reads the link, and retries with an adaptive interval until `--wait`
   seconds expire: 200 ms during the first 20 s after start (so the link is
   switched as soon as the driver/RM becomes ready), 500 ms from 20–45 s, then
   1 s for slow boots. When starting from Gen1, a Gen3 request first steps
   through Gen2 (`SET(2)` then `SET(3)`, the same order as the proven 40HX
   helper) to avoid transient `0x56`; if the link ends up at Gen2 it bounces
   through Gen1 and asks for Gen3 again.
   `--gen 2` targets Gen2 exactly (a link that is already Gen3 is also stepped
   down when RM allows it; on the test card RM rejects an online Gen3→Gen2
   downgrade with `0x56`, so the Gen2 boot task takes effect after a reboot).

With the default EFI Gen3 stage (`\EFI\40HX\GEN3.CFG=1`) the UEFI stage may
already have trained the link at Gen3 before Windows starts; this tool then
reports `already at target: cur=Gen3 x16` and keeps it. When the EFI Gen3
stage is disabled (`-NoEfiGen3`) or not effective, the display-unlock EFI
leaves the link at Gen1/Gen2 x16 (RM still reports
`cap=Gen3 / max=Gen3` because of `RMPcieLinkSpeed=5`); from Gen1 the request
returns `status=0x0` and the link trains to Gen3 x16. From an already-Gen2
link RM may answer `0x40 NV_ERR_INVALID_STATE` - a reboot resets the link so
the boot task can request Gen3 again. Non-elevated callers get
`0x1B NV_ERR_INSUFFICIENT_PERMISSIONS` (the boot task runs as SYSTEM).

## Usage

```powershell
CMP30HX-Gen3Set.exe --gen 3 --wait 120 --fallback-gen2  # boot task; Gen3, or Gen2 if Gen3 is not possible (exit 0 = target active)
CMP30HX-Gen3Set.exe --gen 2 --wait 30 --fallback-gen2   # explicit Gen2 target
CMP30HX-Gen3Set.exe --status              # read-only link report (exit 0 = Gen3)
CMP30HX-Gen3Set.exe --gen 3 --wait 120 --log C:\path\gen3-set.log
```

`scripts/set_pcie_gen.ps1 -Gen 2|3` (installed to `C:\ProgramData\cmp-display\`)
switches the `CMP30HX-Gen3Speed` boot task target and applies it now: `-Gen 3`
= `--gen 3 --wait 120 --fallback-gen2` (default), `-Gen 2` = `--gen 2 --wait 120`.
`Check-And-Fix` keeps an explicit Gen2 target instead of forcing Gen3 again.

Default log: `C:\ProgramData\cmp-display\gen3-set.log`.
Exit codes: 0 = requested generation active, 2 = status mode and link below
Gen3, 1 = failed / timed out.

## Build

`install_display.ps1` compiles it with the built-in .NET Framework compiler
(no SDK or extra toolchain):

```powershell
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /optimize+ `
    /out:C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe Gen3Set.cs
```

The installer registers the SYSTEM task `CMP30HX-Gen3Speed`
(`CMP30HX-Gen3Set.exe --gen 3 --wait 120 --fallback-gen2`) with six triggers
(same action/args): boot, boot+10s, boot+45s, logon+5s, logon+60s and
wake-from-sleep (`Power-Troubleshooter` event 1), so a slow boot or a link drop
after logon gets another attempt (overlapping runs are skipped by the explicit
IgnoreNew policy). The tool itself polls every 200 ms during the first 20 s
after the trigger fires, so the normal boot does not wait for a 1 s tick after
the driver appears. The installer also disables Fast Startup
(`HiberbootEnabled=0`) and PCIe ASPM (AC/DC=0) by default (`-NoPowerTweaks`
skips/restores them; originals are saved to `power-before-unlock.json` and
restored by `uninstall_display.ps1`). It disables the old `CMP30HX-PCIe-Speed`
task if present. `uninstall_display.ps1` removes the task, restores the power
settings and removes the exe. `Check-And-Fix` upgrades old installs to the six
triggers and corrects `RMPcieLinkSpeed=0x80000009` to 5.

## Verification

- `scripts/verify_display.ps1` reports the link generation from CUDA bandwidth
  (Gen3 x16 ~12 GB/s, Gen2 x16 ~6.7 GB/s); `nvidia-smi -q` prints a misleading
  `PCIe Generation Current: 1` on this card/driver in every state.
- Test boot (2026-12-30 13:30): the SYSTEM task ran at boot, logged
  `SET_PCIE_SPEED(3) status=0x0` with `before cur=Gen1 x16` and
  `after cur=Gen3 x16`, CUDA H2D 12.09 GB/s / D2H 12.60 GB/s.
