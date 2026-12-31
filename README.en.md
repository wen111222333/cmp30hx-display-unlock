# 30HX Unlock Tool — CMP 30HX Display Unlock + PCIe Gen3 (Windows)

[中文 README](README.md)

Pure-software unlock for the NVIDIA CMP 30HX (TU116, `10de:2189`, 6 GiB): lights up DP / DVI, switches PCIe to Gen3 x16, optionally unlocks TPC/SM cores (22 → 24 SM), and ships one-click install / restore, Check-And-Fix, emergency restore and stress-test tooling. **No SPI flashing, no fuse programming, no driver modification.**

## Features

| Feature | In one line |
|---|---|
| Display unlock (DP / DVI) | EFI opens display engine / display fuse shadows, Windows restores the display tables via a `vbios` registry override; DP (J1) tested, DVI (J5) tables patched but not tested with a monitor |
| Multi-brand VBIOS | Structure-driven: ASUS `90.16.58.00.21` fully tested; **the Colorful 30HX (`90.16.58.00.27`) VBIOS patch was verified on the card's own stock ROM** (same anchors, 77 edits, output hash matches the override built on that card; DP output there still needs a monitor/EDID to confirm). The installer captures the card's own VBIOS; if an anchor is missing use `--diagnose` and send the output for an adapter |
| PCIe Gen3 (two-stage EFI, default ON) | EFI stage opens Gen3 capability + Windows task `CMP30HX-Gen3Speed` trains the link (5 triggers incl. wake-from-sleep; falls back to Gen2) |
| Gen3 stability | Fast Startup + PCIe ASPM disabled by default (originals saved, restored on uninstall); one health line per boot in `work\boot-health.log` |
| TPC/SM unlock (opt-in, default OFF) | tick the box or pass `-TpcUnlock` to unlock 22 → 24 SM |
| ReBAR 8 GiB (opt-in, default OFF, experimental) | needs BIOS Above 4G Decoding + free 8 GiB MMIO window, otherwise EFI skips it; not verified to activate on the test board |
| Video engines | EFI fuse stage clears NVDEC / NVENC / VIDEO disable shadows (userspace DLL check only, no hardware codec test) |
| Secure Boot self-sign (opt-in, advanced) | signs the ESP EFI and exports `CMP30HX-SB.cer`; you must append it to BIOS Authorized Signatures (db) yourself |
| Installer (GUI v1.2.0 "30HX 解锁工具") | status card, progress bar, collapsed Advanced options, About / Check updates, tooltips, remembers choices, auto-opens the log on failure, clean old versions / other tool leftovers, CLI modes |
| Check-And-Fix | `Check-And-Fix.cmd`: auto-fix common issues + Desktop diagnostic reports (EFI logs, driver, WHEA/PCIe events, benchmark, automatic read-out) |
| Collect reports / emergency restore / clean old | one zip with all reports + logs; `Emergency-Restore.cmd` needs no EFI / driver / Python (works from WinRE); 清理旧版 (GUI button / `Clean-Old.cmd` / `--clean-old`) uninstalls the old install and backs up + removes leftovers of other 30HX tools |
| Stress / power / link | `bench_gpu.py --stress N [--json]`; `power_mode.ps1 -Limit 125\|145`; `set_pcie_gen.ps1 -Gen 2\|3`; `performance_mode.ps1` clock lock |

## Main work and innovations

Compared with the 40HX (TU106) scheme (the underlying EFI, Booter/TX assets and general ideas come from upstream; see Credits), the main difference on the 30HX (TU116) is that we skip the pre-handoff PCIe FLR and carry the volatile display state built in UEFI straight into the Windows driver. The 40HX NOFLR approach could not be copied as-is; the work centres on the **differences** below and a few simple, low-key **approaches**:

- **Different: the Booter staging window must clear the TU116 ACR landing** — 40HX uses `IMAGE_BYTES = 0x1bfadc8` (window `[FB-32MiB, FB-1MiB)`), which on the 30HX overlaps where the TU116 Windows driver places its ACR; the leftover WPR blocks it and the same-boot driver init fails (Code 43). Here it is reduced to `0x200000` (2 MiB, `[FB-6MiB, FB-1MiB)`), so the driver initialises in the same boot without a FLR.
- **Approach: only five volatile privileged writes** — open `DEBUGCTRL_PLM` / `FLOORSWEEP_PLM`, write `RESET_PLM=0xff`, `WPR2_HI=0`, `WPR2_LO=0x1ffffe00`, then close the gates before handoff; no fuse data is written, yet the unlocked state survives into Windows without a FLR.
- **Different: display tables only, no clock tables** — 40HX needs rebuilt PROG / P-State clocks and DP script patches; the stock 30HX clock tables are usable, and copying those patches may cause occasional 120 / 144 Hz flicker (single-card A/B, limited evidence), so only BIT pointers, GPIO, DCB/Connector, TMDS, DP `header[11]` + `LEVELS` and `PADCTL` are patched.
- **Approach: two-stage EFI to keep both Gen3 and the NOFLR display** — the Gen3 stage needs a post-Gen3 FLR for cleanup, while the display unlock must not FLR; so `BOOTX64.EFI` (Gen3 stage) → `DISPLAY.EFI` (NOFLR display stage, re-applying TLS while the gates are still open) → Windows. The 4-gate payload has the same layout as community tools (SHA-256 `56e5addb…`).
- **Tooling**: structure-driven VBIOS patcher, one-click GUI, Check-And-Fix / Emergency-Restore / stress / power / link switching / boot health — engineering work to make the ideas above rollback-able and diagnosable.

Principles, evidence and the per-item comparison with 40HX: [`docs/NOFLR.md`](docs/NOFLR.md) · [`docs/FINDINGS.md`](docs/FINDINGS.md)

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

- End-to-end display unlock is fully tested only on ASUS CMP 30HX (`90.16.58.00.21`) + RainCandy 621.72 modified driver + MSI H81M-E33; **the Colorful 30HX (`90.16.58.00.27`) VBIOS patch was verified against the stock ROM dumped from a Colorful card** (same layout, 77 edits, 0 warnings, output hash equals the override built on that machine), but no monitor/EDID was attached there, so DP output on Colorful and other brands / boards / drivers still need their own verification.
- The Retrain bit poll in the EFI Gen3 stage logged `retrain=false` on the test box: **actual link training is still done by the Windows task** (~7-9 s); boards where RM reports Gen1/Gen2 only (X99 report) are not verified yet; ReBAR 8 GiB activation, Secure Boot **on** + self-signed EFI, hardware codec tests and DVI are not tested.
- Do not mix with other 30HX unlock tools (rommel v1.1, Asus v2.3, `CMP30HXmodtoGEN2`, etc.); if an old version or another tool was installed, click **清理旧版** in the GUI (or run `Clean-Old.cmd`) to remove its leftovers before a fresh install; claims with limited evidence are marked as "may / possibly".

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
