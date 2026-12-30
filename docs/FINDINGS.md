# Technical findings (CMP 30HX / TU116 display unlock)

Test card: ASUS CMP 30HX, TU116-100 (`10de:2189`, subsystem `1043:8805`),
6 GiB, VBIOS `90.16.58.00.21`. Host: MSI H81M-E33 (BIOS V6.8), i3-4160,
Windows 10 22H2 19045, NVIDIA driver 621.72 (`32.0.16.2172`), CPU-RM/legacy
mode (`EnableGpuFirmware=0`, `RmDisableGspLoad=1`), Intel HD 4400 iGPU active
for the second monitor.

## 1. Why a normal FLR was not acceptable

The proven pre-OS unlock used a post-fuse PCIe FLR so Windows could start
without Code 43. The FLR also resets the display engine / display fuse
shadows, so the unlocked display state was lost (`Display Active: Disabled`).
The goal was a handoff whose state the Windows driver accepts **without FLR**.

## 2. NOFLR Code 43 root cause: Booter staging WPR window overlap

Even after tearing down `WPR2` (`0x1fa828=0`, `0x1fa824=0x1ffffe00`), resetting
the SEC2 falcon + zeroing DMEM, and leaving all PLM gates closed, Windows
still returned Code 43 in the same boot. The driver's own FWSEC ran and left
its small FRTS window up but its Booter/ACR never completed.

The cause was the **EFI Booter staging WPR window**: with `IMAGE_BYTES =
0x1bfadc8` (the real GSP image size) the staging window is
`[FB-32MiB, FB-1MiB) = [0x17e000000, 0x17ff00000)`. The TU116 Windows driver
places its ACR code inside that range; the leftover/staging WPR (and its
hidden protection state) blocks it, the same class of problem as the 40HX
small-WPR issue.

Fix: reduce `metadata::IMAGE_BYTES` to `0x200000` (2 MiB). The staging window
becomes `[FB-6MiB, FB-1MiB)`, clear of the driver's ACR landing. The TU116
Booter accepts the smaller image (`BOOTER_WAIT first_halt_us=4000`,
`TRANSACTION Ready`), and the Windows driver initialises in the same boot
with no FLR.

This was confirmed with a minimal handoff (no fuse overrides, no display
stage, 0 PLM gates opened, WPR2 down + SEC2 clean) -> driver OK. Adding the
fuse/display stage and gates kept the driver OK.

## 3. Display unlock payload (5 writes) and cleanup

The display stage needs `DEBUGCTRL_PLM` and `FLOORSWEEP_PLM` open, the host
SEC2 reset needs `RESET_PLM=0xff`, and a clean handoff needs both `WPR2_HI=0`
and `WPR2_LO=0x1ffffe00` (5 privileged writes). The TU116 four-d27 payload has
only 4 write slots; a 5th write moves the terminal frame to DMEM `0xFFB0`, and
the stock `0xD27 -> 0xCBD -> 0x1CDD -> 0x7EC6` tail would overflow the 64 KiB
DMEM top (`T+0x54 = 0x10004`).

`0xCBD` only does `mov r10, r0`, which `0xD27` already does (`mov r10, r0`
before its `mpopaddret r5, 8`), so the terminal is shortened to
`0xD27 -> 0x1CDD -> 0x7EC6` with slots at `T+0x2C / T+0x38 / T+0x3C`. `0x1CDD`
is then entered with `sp = 0xFFEC`, exactly the stack address it used in the
field-proven 4-write four-d27 payload (`T=0xFF98`, `T+0x54=0xFFEC`). Simulated
on the 610.43.03 TU116 decrypted booter: 5/5 PRI writes in order, D27 service
writes (`0xD200=0/0xD100=0x8E18`, `0xD200=0xC2/0xD100=0x8E08`), mailbox0=0,
exit @ `0x7EC6`.

Host cleanup (`handoff_cleanup`): host write to `RESET_PLM` is ignored unless
the payload opened it; with `RESET_PLM=0xff` the host pulses the SEC2 engine
reset and wipes SEC2 DMEM (0x10000 bytes via PIO), then clears EXCI/MBOX/
BOOTVEC and restores `MMU_LOCK`/PBUS canaries.

## 4. TU116 display stage in the EFI

`core/src/fuse/display.rs::run_tu116` runs after the fuse-shadow verify:
clears display fuse shadows (`OPT_DISPLAY_DEFECTIVE/DISABLE/DISABLE_CP`,
`CTRL_OPT_DISPLAY`, `UPHY_WR_SECURE`), pulses PDISP (PMC_ENABLE), programs the
TU116 DispPLL/SW_SYS_CAP/66-write UPHY sequence, routes HPD GPIOs
(27/17/18/14), probes AUX0..6, sets pad0/I2C3 for J5 EDID. In the working
boot the driver sees PDISP `0xc5700400`, display shadows cleared, and the
patched VBIOS override -> 4 display IDs (`allOut=0xf00`).

## 5. VBIOS override: checksums and patch set

The original build script wrongly used the 40HX block boundaries (`0xF400`,
`0x20400`, `0x2BA00`, `0x4E200`...), which corrupted **five real bytes** of
the 30HX ROM. Even changing the VBIOS version string then gave Code 43.

Actual 30HX ROM zero-sum blocks:

| block | checksum byte |
|---|---|
| `[0x00000, 0x0F200)` Option ROM image (`PCIR.ImageLength=0x79`) | `0xF1FF` |
| `[0x20200, 0x2B800)` PROG / clock table block | `0x2B7FF` |
| `[0x2B800, 0x4E000)` P-State block | `0x4DFFF` |

(`0x47FFF` is inside the P-State block and is not a checksum byte.)

With correct checksums, the following VBIOS edits were accepted by the driver
and produced 4 display outputs: BIT display pointers, GPIO HPD entries, DCB
4.1 + Connector tables, TMDS/DP tables/scripts/PADCTL, PROG entries, full
P-State[0/3/6] records.

**Clock-curve entries `0x75B5` (HUBCLK) / `0x75D6` (DISPCLK):** patching
either to the GTX 1660 SUPER values or to 40HX V19-style values gave Code 43
in every combination tested (with/without P-State/PROG, with/without the EFI
display stage, even with the display stage disabled). They are intentionally
left stock; with stock curves + patched P-State/PROG the driver initialises
and drives DP correctly.

## 6. Windows registry profile (GPU class key `...\0001`)

- `vbios` REG_BINARY = the 327,168-byte final override ROM
- `AdapterType=1`, `EnableMsHybrid=0`, `EnableGpuFirmware=0`,
  `RmDisableGspLoad=1`, `RmDpuHdcpOffload=0`, `RmDisableHdcp22=1`,
  `RMHdcpOffload=0`, `RMDisableDispNotifyCfgCmd=1`, `RMEnableIMP=0`,
  `RmDisableDisplayMux=17`, `RMDisableOptimalPowerForPadlinkPll=1`,
  `RMDisableDispClkDisablement=1`, `RmDispLowPowerFeatures=0`,
  `RmDispInitLatencyDispclkOptimization=0`, `RMI2cValidatedPortMask=0x3ff`,
  `RMI2cRevalidateDdcPortWAR=1`, `RMPcieLinkSpeed=5`
- removed: `DevicesConnected`, `RmDisableGsp`, `RmDisableDisplay`, `EdidLock`

Never use `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` /
`RmDisableFsp` / `RmDisableGsp` — those caused BSOD loops in earlier tests.

## 7. Boot persistence

The board firmware rewrites `BootOrder` after a `BootNext` boot. The display
EFI slot (`CMP30HX NOFLR Display` -> `\EFI\30HX\BOOTX64.EFI`) is therefore
kept out of `BootOrder` and armed as a one-shot `BootNext` on every boot by a
`SYSTEM` AtStartup task (`CMP30HX-DisplayBootNext`). `BootOrder` keeps
Windows Boot Manager first. If the EFI fails, it returns to firmware which
falls through to Windows Boot Manager.

The startup task also guards against a repeating bad EFI: it reads the newest
`\EFI\40HX\LOGS\L*.LOG` on the ESP and, if it lacks `HANDOFF_READY`
(failed/aborted run), logs `SKIP arm` and leaves `BootNext` unchanged instead
of arming another attempt. Old EFI logs beyond the newest 20 are deleted. After
fixing the EFI, re-arm manually (`display_bootnext_arm.py`) or rerun
`install_display.ps1`. `scripts/verify_display.ps1` re-checks device status,
`Display Active: Enabled` and Gen3 x16 bandwidth after installation/reboot.

## 8. Verification summary

- `nvidia-smi`: `Display Attached: Yes`, `Display Active: Enabled`, GSP
  Firmware `N/A`
- NVAPI: `GPU[0] CMP 30HX | allOut=0xf00 conn=0x400 active=0x400`;
  Out `0x400` EDID OK (256 B, `P2710R-PRO`), `NvAPI_I2CRead(0xA0)` rc=0
- Windows QDC: NVIDIA LUID `DP_EXT` target `P2710R-PRO` 2560x1440@120 Hz
  (`pclk=497.75 MHz`) active with live scanlines, primary; Intel iGPU keeps
  `H24F8` 1920x1080@120 Hz as secondary
- PCIe link after driver load: **Gen3 x16 (8.0 GT/s)**. RM
  `NV2080_CTRL_CMD_BUS_GET_INFO_V2` raw `caps=00454d03 sta=11030140 gen=00022000`
  -> `cur=Gen3 x16, max=Gen3 x16, cap=Gen3, speedChangesDisabled=false`.
  CUDA pinned-memory copies (256 MiB): H2D 12.03-12.13 GB/s (96-97 Gbit/s),
  D2H 12.53-12.61 GB/s (100-101 Gbit/s), 256 MiB pattern round-trip PASS.
  PCIe 2.0 x16 cannot exceed ~6.4 GB/s, so the link is genuinely Gen3.
- See `evidence/final-verify.txt` and `evidence/pcie-gen3-verify.txt`.

## 9. PCIe Gen3: what is and is not needed (observed, not forced)

- The EFI log's `LCAP=00453d02 / gpu_tls=false` is the state **before** the
  Windows driver loads. The 5-write display payload only opens `DEBUGCTRL_PLM`
  and `FLOORSWEEP_PLM`; the fuse-shadow stage clears the three Gen3 disable
  shadows (`g3=0 g23=0 bg3=0`: `OPT_DISABLE_GEN3_SPEED` 0x21250,
  `OPT_PCIE_BOOT_GEN23_DISABLE` 0x2157c, `OPT_PCIE_BOOT_GEN3_DISABLE` 0x21580).
- After driver load `nvlddmkm` (with `RMPcieLinkSpeed=5` in the display class
  key) applies its own PCIe policy: RM `BUS_GET_INFO_V2` reports `cap=Gen3`,
  `max=Gen3`, `speedChangesDisabled=false` even though the EFI-time LCAP is
  0x00453d02. No XVE/XP3G policy writes or LnkCtl2 target-speed writes from
  the EFI are required on TU116, so the payload does not need `XVE_B_PLM` /
  `XP3G_PLM0`.
- **The link then trains to Gen3 x16 (8.0 GT/s) on most boots, but not all.**
  Measured on the test board (2026-12-30): 6 of 8 boots came up Gen3 x16
  (RM `cur=Gen3 x16`, raw `caps=00454d03 sta=11030140 gen=00022000`; CUDA
  pinned copies 12.1-12.7 GB/s H2D/D2H, 256 MiB round-trip PASS) and 2 of 8
  boots (12:43, 12:47) stayed at Gen2 x16 (`caps=00453d03 sta=11020140
  gen=00012000`, 6.7 GB/s) with the same EFI and registry. The EFI binary was
  interchangeable: the tested 15E8AC36 build and a one-click rebuild
  (F16498ED, differing only in the COFF timestamp + PDB GUID) both produced
  Gen3 x16 on later boots.
- When the link is at Gen2, RM `NV2080_CTRL_CMD_BUS_SET_PCIE_SPEED(3)` does
  not upgrade it: elevated returns `0x40 NV_ERR_INVALID_STATE` (non-elevated
  `0x1B NV_ERR_INSUFFICIENT_PERMISSIONS`); the link stays Gen2 until a later
  warm reboot re-trains (observed: the next reboots returned to Gen3 x16).
  `SET_PCIE_SPEED(2)` from Gen2 also returned 0x40 (elevated) - not retried.
- `nvidia-smi -q` on this card/driver prints a misleading
  `PCIe Generation Current: 1 / Device Current: 1 / Device Max: 1 / Host Max: 3`
  in **both** the Gen3 and the Gen2 states; use RM `BUS_GET_INFO_V2` and/or
  `scripts/pcie_bw_test.py` instead.
- Tested alternatives that were rejected (all aimed at forcing the policy
  from the EFI, which needs 7 payload writes = 4 gates + RESET_PLM + WPR2
  HI/LO):
  - Host (EFI) cannot open `XVE_B_PLM`/`XP3G_PLM0` by writing `0xffffffff`
    (read-back stays `ffffff8f`).
  - 7-write payloads do not fit the TU116 `0x18`-frame chain together with the
    proven 0xD27 cleanup terminal (terminal slot moves to DMEM 0xFFE0, only 8
    words left).  Forcing them gave:
    - direct `0x1CDD` terminal: EFI and handoff cleanup succeed, Windows driver
      Code 43 (D27's `0x8E18`/`0x8E08` PRI submits are skipped);
    - host reproducing those two service submits by writing `0xD200`/`0xD100`
      from the EFI (`HANDOFF_PRI PRE/POST` log): read-back of `0xD100` became
      `0x00008e00` (not the written value) and the driver still gave Code 43;
    - direct `0x7EAA` park exit or the stock completion terminal `0x7E62`
      (`mbox0=5` in the simulator): on silicon the Booter never halts
      (`first_halt_us=None`, `MailboxStatus observed=0x31`);
    - a 6-write Gen3 payload that skipped `WPR2_LO` halted and reached Windows
      (LCAP=00453d03, gpu_tls=true) but Windows hung during early boot;
    - a 6-write payload without `RESET_PLM` (host reset of SEC2 fails) or
      without `WPR2_HI` (WPR2 window stays up) both gave Code 43.
  - None of these experiments is part of the shipped EFI; the tested display
    build and the clean-clone rebuild remain the only shipped EFI.
