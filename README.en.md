# CMP 30HX Display Output Unlock (DP / DVI) + Tools

[中文 README](README.md)

This repository primarily publishes a **pure-software display output (DP / DVI) unlock solution** for the NVIDIA CMP 30HX (TU116, `10de:2189`, 6 GiB): the UEFI unlock EFI (NOFLR display unlock, with optional Gen3 / TPC / ReBAR / video-engine stages) and the structure-driven VBIOS override generator that restores the display tables gutted from the mining VBIOS. **No SPI flashing, no fuse programming, no driver modification.**

`CMP30HX-Setup.exe` (the "30HX 解锁工具" GUI) is an **additional one-click installer tool** that wraps the core code and helper scripts; the core code can also be built / used without the GUI via [`efi/README.md`](efi/README.md), [`vbios/README.md`](vbios/README.md) and [`scripts/README.md`](scripts/README.md).

## Core code: DP / DVI display output unlock

| Component | Description |
|---|---|
| `efi/cmpunlocker-30hx-display.patch` ([`efi/README.md`](efi/README.md)) | UEFI display unlock patch: five volatile privileged writes in UEFI open the display engine / display fuse shadows, with **no pre-handoff FLR** (NOFLR), carrying the display state straight into the Windows driver; optional two-stage Gen3, NVDEC/NVENC shadows and TPC/ReBAR switches. `efi/make_payload.py` builds the 5-write / 4-gate payloads |
| `vbios/build_30hx_display_vbios.py` ([`vbios/README.md`](vbios/README.md)) | Structure-driven VBIOS override generator: parses the BIT tokens, locates TMDS / DISPLAY / DP / GPIO HPD / DCB / Connector / PADCTL tables, patches the display tables and recomputes the sum8 checksums; **by default it also restores the full TU116 tables** (DP `before_lt` + PROG/P-State, identical to a retail GTX 1660 Super, reference output `585ecb87…`); `--display-only` falls back to display tables only (`8e958d28…`). Outputs a 327,168-byte Option ROM for the driver's `vbios` registry override (nothing is flashed to SPI) |
| Sample verification | ASUS `90.16.58.00.21` fully tested (default full TU116 output `585ecb87…`; display-only `8e958d28…`); Colorful 30HX `90.16.58.00.27` verified against the card's own stock ROM (same layout, 77 edits, 0 warnings; display-only output `de1ef5e7…` matches the build on that card, full output adapts the same tables; DP output there still needs a monitor to confirm) |
| Low-level scripts (optional) | `scripts/build_and_install.ps1` runs the complete flow from a stock VBIOS to an installed unlock (`-StockVbios` / `-AutoDump`, `-TpcUnlock`, `-Rebar`, `-NoEfiGen3`, ...); `scripts/install_display.ps1` / `uninstall_display.ps1` install / remove the EFI, policy files and registry override |

Common commands without the GUI:

```powershell
# 1) Build the display-table override ROM (--check = read-only validation, --diagnose = anchor report)
python vbios\build_30hx_display_vbios.py <stock-vbios.rom> -o 30hx-display-override-final.rom

# 2) Build the EFI: apply efi/cmpunlocker-30hx-display.patch, build payloads, compile with Rust
#    (dependencies and steps in efi/README.md); output is cmp40-unlock-full.efi

# 3) Install: ESP EFI, vbios registry override, boot entry and scheduled tasks (administrator)
powershell -ExecutionPolicy Bypass -File scripts\build_and_install.ps1 -StockVbios <stock-vbios.rom>
```

Principles, evidence and the per-item comparison with 40HX: [`docs/NOFLR.md`](docs/NOFLR.md) · [`docs/FINDINGS.md`](docs/FINDINGS.md)

## Main work and innovations

Compared with the 40HX (TU106) scheme (the underlying EFI, Booter/TX assets and general ideas come from upstream; see Credits), the main difference on the 30HX (TU116) is that we skip the pre-handoff PCIe FLR and carry the volatile display state built in UEFI straight into the Windows driver. The 40HX NOFLR approach could not be copied as-is; the work centres on the **differences** below and a few simple, low-key **approaches**:

- **Different: the Booter staging window must clear the TU116 ACR landing** — 40HX uses `IMAGE_BYTES = 0x1bfadc8` (window `[FB-32MiB, FB-1MiB)`), which on the 30HX overlaps where the TU116 Windows driver places its ACR; the leftover WPR blocks it and the same-boot driver init fails (Code 43). Here it is reduced to `0x200000` (2 MiB, `[FB-6MiB, FB-1MiB)`), so the driver initialises in the same boot without a FLR.
- **Approach: only five volatile privileged writes** — open `DEBUGCTRL_PLM` / `FLOORSWEEP_PLM`, write `RESET_PLM=0xff`, `WPR2_HI=0`, `WPR2_LO=0x1ffffe00`, then close the gates before handoff; no fuse data is written, yet the unlocked state survives into Windows without a FLR.
- **Different: full TU116 VBIOS tables by default (matches retail GTX 1660 Super), with display-only fallback** — the 30HX mining VBIOS has its DP `before_lt`, `LEVELS` and PROG/P-State gutted. The default build patches the display tables (BIT pointers, GPIO, DCB/Connector, TMDS, DP `header[11]` + `LEVELS`, `PADCTL`) **plus** DP `before_lt` + PROG/P-State, producing `585ecb87…`. A 2027-01-02 comparison against a retail ASUS GTX 1660 Super (TU116, `90.16.42.00.60`) confirmed those tables match and the override was stable in a short test at 2560×1440@179 Hz (the earlier occasional 120/144 Hz black flashes did not reproduce; single-card short test). A retail GTX 1660 Ti differs only in 7 bytes of `P-State[6]` and applying those causes Code 43 on the 30HX — do not mix them. `--display-only` still produces the conservative display-tables-only `8e958d28…`.
- **Approach: two-stage EFI to keep both Gen3 and the NOFLR display** — the Gen3 stage needs a post-Gen3 FLR for cleanup, while the display unlock must not FLR; so `BOOTX64.EFI` (Gen3 stage) → `DISPLAY.EFI` (NOFLR display stage, re-applying TLS while the gates are still open) → Windows. The 4-gate payload has the same layout as community tools (SHA-256 `56e5addb…`).
- **Tooling**: the structure-driven VBIOS patcher (core); the one-click GUI installer, Check-And-Fix / Emergency-Restore / clean-old / stress / power / link switching / boot health are **additional tools** that make the ideas above rollback-able and diagnosable.

## Additional tool: CMP30HX-Setup.exe (GUI "30HX 解锁工具" v1.2.2)

`CMP30HX-Setup.exe` is an **additional one-click install / management tool** (the core unlock code is still the EFI patch and the VBIOS override generator above). It wraps the core code and helper scripts in a GUI. **The repository does not commit the compiled EXE**: build it from source with `tools\oneclick\build.ps1`, or use the `CMP30HX-Setup.exe` in the Release zip (built from the tagged source; version constants `GuiVersion` / `ReleaseTag` live in `tools/oneclick/CMP30HXSetup.cs`):

- Install / restore: captures the card's own VBIOS automatically or uses a given `.rom`, builds the override and EFI, writes them to the ESP and registry; **开始安装** / **恢复原状（卸载）**
- Status card, progress bar, **高级选项 ▾** (TPC off / ReBAR off / **audio (experimental) off** / Secure Boot self-sign off / EFI Gen3 on / Gen3 stability on / **145 W power limit with boot persistence off** by default; unticked keeps/restores the stock 125 W limit)
- Utility row: refresh status / benchmark & self-test / Check-And-Fix (`Check-And-Fix.cmd`) / collect reports / emergency restore (`Emergency-Restore.cmd`, works from WinRE) / **清理旧版** (`Clean-Old.cmd`, uninstalls the old install and backs up + removes leftovers of rommel / `CMP30HXUnlocker` / Gen2 AIO ...) / switch Gen3 / switch Gen2
- About / check updates, tooltips, remembered choices (`gui-prefs.ini`), auto-open log on failure, CLI `--status` / `--self-test` / `--collect` / `--clean-old`

Quick start with the additional GUI:

1. Download `cmp30hx-display-unlock.zip` from [Releases](https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest), verify it against `SHA256SUMS.txt` (`Verify-Release.cmd` or `Get-FileHash`), and extract it locally.
2. Run `CMP30HX-Setup.exe` (30HX 解锁工具) as administrator and click **开始安装** (Start install). Recommended defaults are used; open **高级选项 ▾** to change them.
3. Click **立即重启** (Reboot now).
4. Verify after reboot:

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
# expected: VERIFICATION: PASS
```

**Requirements** (same for the GUI and manual install): Windows 10/11 64-bit; a **modified (patched) NVIDIA driver** for the 30HX installed (required; the fully tested RainCandy 621.72 is **recommended**, other modified drivers also work; **the official NVIDIA-signed driver was not made to work — it may fail with Code 43**); an iGPU or second GPU (for install / first reboot); a monitor on the 30HX DP port; internet access (the GUI downloads toolchains on first run).

## Features

| Feature | In one line |
|---|---|
| Display unlock (DP / DVI, core) | EFI opens display engine / display fuse shadows, Windows restores the display tables via a `vbios` registry override; DP (J1) tested, DVI (J5) tables patched but not tested with a monitor |
| Multi-brand VBIOS (core) | Structure-driven: ASUS `90.16.58.00.21` fully tested; **the Colorful 30HX (`90.16.58.00.27`) VBIOS patch was verified on the card's own stock ROM** (same anchors, 77 edits, output hash matches the override built on that card; DP output there still needs a monitor/EDID to confirm). The installer captures the card's own VBIOS; if an anchor is missing use `--diagnose` and send the output for an adapter |
| PCIe Gen3 (two-stage EFI, default ON) | EFI stage opens Gen3 capability + Windows task `CMP30HX-Gen3Speed` trains the link (staged `SET(2)` then `SET(3)`; 6 triggers: boot 0/10/45s, logon 5/60s, wake-from-sleep; 200 ms retry during the first 20 s; falls back to Gen2) |
| Gen3 stability | Fast Startup + PCIe ASPM disabled by default (originals saved, restored on uninstall); one health line per boot in `work\boot-health.log` |
| TPC/SM unlock (opt-in, default OFF) | tick the box or pass `-TpcUnlock` to unlock 22 → 24 SM |
| ReBAR 8 GiB (opt-in, default OFF, experimental) | needs BIOS Above 4G Decoding + free 8 GiB MMIO window, otherwise EFI skips it; not verified to activate on the test board |
| Audio: DP/HDMI sound (experimental, default OFF) | upstream HDA unlock step (writes `\EFI\40HX\AUDIO.CFG=1`); on ASUS 30HX + H81M-E33 the HDA controller `10DE:1AEB`, `NVIDIA High Definition Audio` and the `P2710R-PRO (NVIDIA High Definition Audio)` endpoint enumerated OK; actual audible playback and other motherboards are not confirmed (failures affect audio only; see `HDAEXP.TXT`) |
| Video engines | EFI fuse stage clears NVDEC / NVENC / VIDEO disable shadows (userspace DLL check only, no hardware codec test) |
| Secure Boot self-sign (opt-in, advanced) | signs the ESP EFI and exports `CMP30HX-SB.cer`; you must append it to BIOS Authorized Signatures (db) yourself |
| Installer (additional, GUI v1.2.2 "30HX 解锁工具") | status card, progress bar, collapsed Advanced options (incl. experimental audio and **145 W persistent power limit**), About / Check updates, tooltips, remembers choices, auto-opens the log on failure, clean old versions / other tool leftovers, CLI modes; default VBIOS override is the full TU116 `585ecb87…` |
| Check-And-Fix (additional) | `Check-And-Fix.cmd`: auto-fix common issues + Desktop diagnostic reports (EFI logs, driver, WHEA/PCIe events, benchmark, automatic read-out) |
| Collect reports / emergency restore / clean old (additional) | one zip with all reports + logs; `Emergency-Restore.cmd` needs no EFI / driver / Python (works from WinRE); 清理旧版 (GUI button / `Clean-Old.cmd` / `--clean-old`) uninstalls the old install and backs up + removes leftovers of other 30HX tools |
| Stress / power / link (additional) | `bench_gpu.py --stress N [--json]`; `set_pcie_gen.ps1 -Gen 2\|3`; `performance_mode.ps1` clock lock |
| 145 W power limit with boot persistence (additional) | `power_mode.ps1 -Limit 145` applies `nvidia-smi -pl 145` immediately and registers the SYSTEM task `CMP30HX-PowerLimit` (boot +45s runs `-Apply`, retrying until the driver is ready); `-Status` / `-Restore` inspect and roll back; uninstall / emergency restore remove the task and restore the original limit |

## Important notes

- End-to-end display unlock is fully tested only on ASUS CMP 30HX (`90.16.58.00.21`) + RainCandy 621.72 modified driver + MSI H81M-E33; **the Colorful 30HX (`90.16.58.00.27`) VBIOS patch was verified against the stock ROM dumped from a Colorful card** (same layout, 77 edits, 0 warnings, output hash equals the override built on that machine), but no monitor/EDID was attached there, so DP output on Colorful and other brands / boards / drivers still need their own verification.
- The EFI Gen3 Retrain still logs `retrain=false` in both stages on the test box: **actual link training is done by the Windows task**, which now steps through `SET(2)` then `SET(3)` and retries every 200 ms during the first 20 s; on 2027-01-02 the boot task reached Gen3 x16 on attempt 1. Later X99 reports also reached Gen3 x16, but DP output there still needs a monitor / dummy plug to confirm; ReBAR 8 GiB activation, Secure Boot **on** + self-signed EFI, hardware codec tests and DVI are not tested.
- The full VBIOS override `585ecb87…` (display tables + DP `before_lt` + PROG/P-State, matching a retail ASUS GTX 1660 Super) is the **default builder output** and was stable in a short test at 2560×1440@179 Hz with no TDR on the test card. A retail GTX 1660 Ti differs by 7 bytes in `P-State[6]` and causes Code 43 on the 30HX — do not use it. Use `--display-only` for the conservative display-tables-only `8e958d28…`. The 145 W persistent power limit is available in the GUI Advanced options (`--power145` / `-PowerLimit145`; default off = stock 125 W; ticked applies it and registers `CMP30HX-PowerLimit`, unticked restores 125 W).
- Do not mix with other 30HX unlock tools (rommel v1.1, Asus v2.3, `CMP30HXmodtoGEN2`, etc.); if an old version or another tool was installed, click **清理旧版** in the GUI (or run `Clean-Old.cmd`) to remove its leftovers before a fresh install; claims with limited evidence are marked as "may / possibly".

Full usage, GUI options, command table, Check-And-Fix, limitations and troubleshooting: [`docs/USAGE.en.md`](docs/USAGE.en.md) (detailed Chinese version: [`docs/USAGE.md`](docs/USAGE.md))

## Documentation

| Document | Content |
|---|---|
| [`efi/README.md`](efi/README.md) · [`vbios/README.md`](vbios/README.md) | **Core code**: EFI patch / build / two-stage Gen3; VBIOS override generator |
| [`docs/NOFLR.md`](docs/NOFLR.md) · [`docs/FINDINGS.md`](docs/FINDINGS.md) | NOFLR handoff approach and differences from the 40HX scheme; experiment log and evidence |
| [`docs/USAGE.en.md`](docs/USAGE.en.md) / [`docs/USAGE.md`](docs/USAGE.md) | **Additional tools usage**: requirements, GUI options, commands, Check-And-Fix, emergency restore, limitations, troubleshooting (EN / 中文) |
| [`scripts/README.md`](scripts/README.md) | Script reference (install, uninstall, Check-And-Fix, stress, power, link, clean old) |
| [`tools/oneclick/README.md`](tools/oneclick/README.md) | GUI installer behaviour, command line, build |
| [`tools/gen3set/README.md`](tools/gen3set/README.md) · [`tools/vbiosgrab/README.md`](tools/vbiosgrab/README.md) | Gen3 link setter; in-Windows VBIOS capture |
| [`CHANGELOG.md`](CHANGELOG.md) · [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) | Changelog; third-party components and licenses |
| [`README.md`](README.md) | 中文 README |

## Credits and license

Upstream ideas / engines: [physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker) (GPL-2.0), [Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker) (MIT), [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) and others; third-party components and licenses are listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and [`licenses/`](licenses/). This repository is **GPL-2.0** — if you repost or repackage, keep the license and attribution.

## Disclaimer

**For personal testing only: it may have bugs, the unlock may fail, and the system may fail to boot. Prepare system recovery tools before use (iGPU / second GPU, Windows install media or WinRE / recovery USB, VBIOS backup and `Emergency-Restore.cmd`).** Hardware research / personal use, beta quality, use at your own risk. Changing boot entries or GPU registry values can prevent booting or cause a black screen — keep the iGPU / a second GPU or a recovery USB; roll back with "恢复原状", `uninstall_display.ps1` or `Emergency-Restore.cmd`. Core unlock may raise power / temperature or make an individual card unstable. No NVIDIA driver files were modified; no SPI or fuses were written.
