# 30HX Unlock Tool — CMP 30HX Display Unlock + PCIe Gen3 (Windows)

[中文 README](README.md)

Pure-software unlock for the NVIDIA CMP 30HX (TU116, `10de:2189`, 6 GiB): lights up DP / DVI, switches PCIe to Gen3 x16, optionally unlocks TPC/SM cores (22 → 24 SM), and ships one-click install / restore, Check-And-Fix, emergency restore and stress-test tooling. **No SPI flashing, no fuse programming, no driver modification.**

## Main work and innovations (focus)

Building on the 40HX (TU106) NOFLR / display-unlock approach (the underlying EFI, Booter/TX assets and general ideas come from upstream; see Credits), this repository focuses on a **NOFLR display-unlock handoff for the CMP 30HX (TU116)** — no PCIe FLR before handoff, so the volatile display state created in UEFI is carried straight into the Windows driver. The 40HX approach could not be used as-is; our main 30HX-specific adaptations were:

- **2 MiB Booter staging window**: reduce the EFI Booter `IMAGE_BYTES` from `0x1bfadc8` to `0x200000` (window `[FB-6MiB, FB-1MiB)`), clear of the TU116 Windows driver ACR landing, so the driver initialises in the same boot without a FLR.
- **Minimal 5-write volatile display-unlock payload**: `DEBUGCTRL_PLM`, `FLOORSWEEP_PLM`, `RESET_PLM=0xff`, `WPR2_HI=0`, `WPR2_LO=0x1ffffe00`; gates are closed again before handoff; no fuse data is written.
- **Display tables only, no clock tables**: the VBIOS override patches only BIT pointers, GPIO, DCB/Connector, TMDS, DP `header[11]` + `LEVELS` and `PADCTL`, keeping the stock 30HX PROG / P-State clocks (copying the 40HX clock / DP-script patches may cause occasional 120/144 Hz flicker — single-card A/B observation, limited evidence).
- **Two-stage EFI Gen3**: `BOOTX64.EFI` runs the Gen3 stage (4-gate payload + GPU/root-port `LnkCtl2.TLS=3` + retrain poll + post-Gen3 FLR) and chains to `DISPLAY.EFI` (NOFLR display unlock, TLS re-applied) -> Windows. The 4-gate payload has the same layout / SHA-256 `56e5addb…` as community tools; splitting into two stages keeps both Gen3 and the NOFLR display unlock.
- **Supporting tooling**: structure-driven VBIOS patcher, one-click GUI, Check-And-Fix, Emergency-Restore, stress / power / link switching, boot health log, etc. (see below).

Principles, evidence and the per-item comparison with 40HX: [`docs/NOFLR.md`](docs/NOFLR.md) · [`docs/FINDINGS.md`](docs/FINDINGS.md)

## Features

| Feature | In one line |
|---|---|
| Display unlock (DP / DVI) | EFI opens display engine / display fuse shadows, Windows restores the display tables via a `vbios` registry override; DP (J1) tested, DVI (J5) tables patched but not tested with a monitor |
| PCIe Gen3 (two-stage EFI, default ON) | EFI stage opens Gen3 capability + Windows task `CMP30HX-Gen3Speed` trains the link (5 triggers incl. wake-from-sleep; falls back to Gen2) |
| Gen3 stability | Fast Startup + PCIe ASPM disabled by default (originals saved, restored on uninstall); one health line per boot in `work\boot-health.log` |
| TPC/SM unlock (opt-in, default OFF) | tick the box or pass `-TpcUnlock` to unlock 22 → 24 SM |
| ReBAR 8 GiB (opt-in, default OFF, experimental) | needs BIOS Above 4G Decoding + free 8 GiB MMIO window, otherwise EFI skips it; not verified to activate on the test board |
| Video engines | EFI fuse stage clears NVDEC / NVENC / VIDEO disable shadows (userspace DLL check only, no hardware codec test) |
| Secure Boot self-sign (opt-in, advanced) | signs the ESP EFI and exports `CMP30HX-SB.cer`; you must append it to BIOS Authorized Signatures (db) yourself |
| Installer (GUI v1.1.0 "30HX 解锁工具") | status card, progress bar, collapsed Advanced options, About / Check updates, tooltips, remembers choices, auto-opens the log on failure, CLI modes |
| Check-And-Fix | `Check-And-Fix.cmd`: auto-fix common issues + Desktop diagnostic reports (EFI logs, driver, WHEA/PCIe events, benchmark, automatic read-out) |
| Collect reports / emergency restore | one zip with all reports + logs; `Emergency-Restore.cmd` needs no EFI / driver / Python (works from WinRE) |
| Stress / power / link | `bench_gpu.py --stress N [--json]`; `power_mode.ps1 -Limit 125\|145`; `set_pcie_gen.ps1 -Gen 2\|3`; `performance_mode.ps1` clock lock |

## Quick start

1. Download `cmp30hx-display-unlock.zip` from [Releases](https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest), verify it against `SHA256SUMS.txt` (`Verify-Release.cmd` or `Get-FileHash`), and extract it locally.
2. Run `CMP30HX-Setup.exe` (30HX 解锁工具) as administrator and click **开始安装** (Start install). Recommended defaults are used (TPC off / ReBAR off / self-sign off / EFI Gen3 on / Gen3 stability on); open **高级选项 ▾** to change them.
3. Click **立即重启** (Reboot now).
4. Verify after reboot:

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
# expected: VERIFICATION: PASS
```

**Requirements**: Windows 10/11 64-bit; a **modified (patched) NVIDIA driver** for the 30HX installed (required; the fully tested RainCandy 621.72 is **recommended**, other modified drivers also work; **the official NVIDIA-signed driver was not made to work — it may fail with Code 43**); an iGPU or second GPU (for install / first reboot); a monitor on the 30HX DP port; internet access (toolchains are downloaded on first run).

## Important notes

- Fully tested only on ASUS CMP 30HX (`90.16.58.00.21`) + RainCandy 621.72 modified driver + MSI H81M-E33; other brands / boards / drivers / VBIOS need their own verification (other VBIOS layouts are adapted automatically but were not individually tested).
- The Retrain bit poll in the EFI Gen3 stage logged `retrain=false` on the test box: **actual link training is still done by the Windows task** (~7-9 s); boards where RM reports Gen1/Gen2 only (X99 report) are not verified yet; ReBAR 8 GiB activation, Secure Boot **on** + self-signed EFI, hardware codec tests and DVI are not tested.
- Do not mix with other 30HX unlock tools (rommel v1.1, Asus v2.3, `CMP30HXmodtoGEN2`, etc.); claims with limited evidence are marked as "may / possibly".

Full usage, GUI options, command table, Check-And-Fix, limitations and troubleshooting: [`docs/USAGE.en.md`](docs/USAGE.en.md) (detailed Chinese version: [`docs/USAGE.md`](docs/USAGE.md))

## Documentation

| Document | Content |
|---|---|
| [`docs/USAGE.en.md`](docs/USAGE.en.md) / [`docs/USAGE.md`](docs/USAGE.md) | **Usage**: requirements, GUI options, commands, Check-And-Fix, emergency restore, limitations, troubleshooting (EN / 中文) |
| [`docs/NOFLR.md`](docs/NOFLR.md) | NOFLR handoff approach and differences from the 40HX scheme |
| [`docs/FINDINGS.md`](docs/FINDINGS.md) | Experiment log and evidence |
| [`efi/README.md`](efi/README.md) · [`vbios/README.md`](vbios/README.md) | EFI build / two-stage Gen3; VBIOS patcher |
| [`scripts/README.md`](scripts/README.md) | Script reference (install, uninstall, Check-And-Fix, stress, power, link) |
| [`tools/oneclick/README.md`](tools/oneclick/README.md) | GUI installer behaviour, command line, build |
| [`tools/gen3set/README.md`](tools/gen3set/README.md) · [`tools/vbiosgrab/README.md`](tools/vbiosgrab/README.md) | Gen3 link setter; in-Windows VBIOS capture |
| [`CHANGELOG.md`](CHANGELOG.md) · [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) | Changelog; third-party components and licenses |
| [`README.md`](README.md) | 中文 README |

## Credits and license

Upstream ideas / engines: [physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker) (GPL-2.0), [Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker) (MIT), [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) and others; third-party components and licenses are listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and [`licenses/`](licenses/). This repository is **GPL-2.0** — if you repost or repackage, keep the license and attribution.

## Disclaimer

Hardware research / personal use, beta quality, use at your own risk. Changing boot entries or GPU registry values can prevent booting or cause a black screen — keep the iGPU / a second GPU or a recovery USB; roll back with "恢复原状", `uninstall_display.ps1` or `Emergency-Restore.cmd`. Core unlock may raise power / temperature or make an individual card unstable. No NVIDIA driver files were modified; no SPI or fuses were written.
