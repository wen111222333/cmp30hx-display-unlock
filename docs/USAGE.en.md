# Usage (30HX Unlock Tool)

This repository primarily publishes a **DP / DVI display output unlock solution** (EFI patch: [`efi/README.md`](../efi/README.md); VBIOS override generator: [`vbios/README.md`](../vbios/README.md)); `CMP30HX-Setup.exe` (GUI "30HX 解锁工具") is an additional one-click install / management tool. This document is the detailed guide for the additional tools and scripts; detailed Chinese version: [`USAGE.md`](USAGE.md). Main work / principles: [`NOFLR.md`](NOFLR.md), [`FINDINGS.md`](FINDINGS.md).

## 1. Requirements

- Windows 10/11 64-bit, administrator rights, UEFI boot (keep Secure Boot off, or self-sign and append the certificate to BIOS db).
- **A modified (patched) driver for the 30HX installed (required)**: **the official NVIDIA-signed driver was not made to work with this display unlock** (device Error, possibly Code 43). **Recommended**: fully tested RainCandy 621.72 (`32.0.16.2172`, shows `NVIDIA CMP 30HX (RainCandy Technology)`, CPU-RM, non-NVIDIA signature); other working modified drivers also work, behaviour may differ.
- **iGPU or a second discrete GPU** for install / first reboot (and as a recovery display).
- A monitor connected to the 30HX DisplayPort (J1); it stays dark before the unlock.
- Internet access on first run (Git / Python / Rust toolchain + `nv-uefi-unlocker` inputs are downloaded to `C:\ProgramData\cmp-display`). No preinstalled tools or VBIOS file are required.
- Do not mix with other 30HX unlock tools (rommel v1.1, Asus v2.3, `CMP30HXmodtoGEN2`, ...): EFI / tasks / `BootOrder` will conflict.

## 1b. Colorful and other-brand 30HX

- The installer captures **the card's own VBIOS** (in-Windows `VbiosGrab`, UEFI dumper fallback) and builds the override from it; no ASUS ROM is needed and nothing is flashed.
- **Colorful 30HX** (TU116, `10de:2189`) sample VBIOS **`90.16.58.00.27`** is verified: it uses the same anchors as the ASUS reference ROM (`bit=0x1b0`, TMDS `0x5225`, DISPLAY `0x4f29`, DP `0x680d`, DCB `0x53a2`, Connector `0x55bb`), gets the same 77 edits with 0 warnings, and its output SHA-256 `de1ef5e7…` matches the `30hx-display-override-final.rom` built on that card. The full dump is `76ae2115…` (1,047,040 B) and the Option ROM is `082e0ae1…` (327,168 B). This verifies **the VBIOS patch itself**; no monitor/EDID was attached on that machine (`Display Attached=No`), so DP output on a Colorful card still needs to be confirmed with a display.
- Tolerant fallbacks for non-reference HPD skeleton bytes and placeholder BIT pointers remain in place (with warnings) for other brands / versions.
- If the install log says `needs a dedicated adapter` / `unsupported VBIOS layout`: run `python vbios\build_30hx_display_vbios.py <stock.rom> --diagnose` (read-only) and send the output (ideally with that card's `.rom`) to add an adapter.
- Other brands / VBIOS versions: same layout is expected to adapt automatically; larger differences need a sample.

## 1c. Clean old versions / other tool leftovers (recommended before a fresh install)

The **清理旧版** button in the GUI utility row, `Clean-Old.cmd` in the repo root, `CMP30HX-Setup.exe --clean-old` or `scripts\clean_old_tools.ps1` (self-elevates) performs a "back up first, then remove" clean-up:

1. runs `uninstall_display.ps1` to remove this tool's current / old installation (tasks, ESP EFI files, policy files, registry profile; restores Fast Startup / ASPM / power limit)
2. backs up and removes conflicting third-party scheduled tasks (rommel / `CMP30HXUnlocker`, `CMP30HXmodtoGEN2` Gen2 AIO, Asus UnlockTool, AutoHeal, Guard ... by task-name pattern)
3. backs up the firmware boot list to `work\backup\old-tools-*\bcd-firmware-before.txt`, then deletes leftover unlock entries (`CMP30HX NOFLR Display`, `CMP30HX Unlock`, `VBIOS-dump`, and any entry whose path is under `\EFI\CMP30HX*` / `\EFI\30HX\` / `\EFI\40HXUNLOCK*` ...; Windows Boot Manager is kept)
4. backs up and removes leftover ESP directories: `\EFI\30HX`, `\EFI\40HX`, `\EFI\CMP30HX*`, `\EFI\CMPUNLOCKER`, `\EFI\30HXG3TEST`, `\EFI\40HXUNLOCK*`, ...
5. moves other tools' folders under `C:\ProgramData` (e.g. `CMP30HXUnlocker`) into the backup
6. corrects a leftover Gen2 lock `RMPcieLinkSpeed=0x80000009` to `5`

- Everything removed is first copied to `C:\ProgramData\cmp-display\work\backup\old-tools-<timestamp>\` (task XML, firmware boot list, ESP dirs, ProgramData dirs), so it can be restored manually
- **Kept**: `C:\ProgramData\cmp-display\vbios.rom` (stock VBIOS backup), `CMP30HX-SB.cer` / self-signed cert, tool and build caches (a reinstall needs neither a VBIOS file nor a capture)
- Difference from "恢复原状 (uninstall)" / "救急恢复": those only remove this tool's own installation; **清理旧版** also handles leftovers of other 30HX unlock tools (old single-EFI installs, rommel, Gen2 AIO ...), so use it before upgrading from an old version or reinstalling
- After cleaning, reinstall (`CMP30HX-Setup.exe` → 开始安装) and reboot

## 2. Install and restore (GUI "30HX 解锁工具" v1.2.2)

`CMP30HX-Setup.exe` (Release zip root, display name **30HX 解锁工具**; the repo does not commit the binary - build it from source with `tools\oneclick\build.ps1`):

- **Header**: About / Check for updates (queries the latest GitHub Release, compares with `v1.0.8`); tooltips on controls.
- **Status card**: device, driver + signature (NVIDIA signed / modified / unsigned), Display Attached/Active, PCIe link (`Gen3 x16 (max Gen3 / cap Gen3)`), Fast Startup / ASPM, last self-test, task states + trigger count; **刷新状态** re-reads it (`scripts\status_summary.ps1 -Compact`; drop `-Compact` for the full text).
- **Progress bar**: marquee while reading status at startup (async query) and during restore / utility runs; determinate during install (build steps `=== n/6`: 0 → 6 %, 0b → 12 %, 1/6 → 22 % ... 6/6 → 82 %, VBIOS override 40 %, EFI built 80 %, task registration 92 %, 100 % on success); hidden when idle.
- **Utility row**: 刷新状态 / 跑分·自检 / 检查与修复 / 收集报告 / 救急恢复 / 清理旧版 / 切 Gen3 / 切 Gen2.
- **Primary row**: 开始安装 (or 立即重启) / 稍后重启 / 打开日志 (opens automatically on failure) / 恢复原状（卸载）.
- **高级选项 ▾** (collapsed by default, two-column panel):
  - **开核：同时解锁 TPC/SM (22 → 24 SM)** — default OFF; asks for confirmation; may raise power / temperature, lower benchmark scores or make an individual card unstable.
  - **ReBAR：8 GiB（实验性）** — default OFF; writes `\EFI\40HX\REBAR.CFG=1`; needs BIOS Above 4G Decoding + a free 8 GiB-aligned MMIO window, otherwise EFI logs `SKIPPED`; rollback by reinstalling unticked or deleting `REBAR.CFG` in WinRE.
  - **Secure Boot：自签 EFI（高级）** — default OFF; creates / reuses a self-signed code-signing certificate `CN=CMP30HX-EFI-SelfSign`, signs `BOOTX64.EFI` + `DISPLAY.EFI`, exports `CMP30HX-SB.cer`; you must append it in BIOS → Key Management → Authorized Signatures (db); the installer never changes BIOS Secure Boot settings.
  - **EFI Gen3 阶段（推荐）** — default ON; `GEN3.CFG=1`: `BOOTX64.EFI` (Gen3 stage) → `DISPLAY.EFI` (display stage) → Windows; untick for `=0` (single EFI, Gen3 via Windows task only).
  - **Gen3 稳定性：关快速启动 + ASPM** — default ON; installer sets `HiberbootEnabled=0` and PCIe ASPM AC/DC=0, originals saved once to `power-before-unlock.json`, restored on uninstall or with `-NoPowerTweaks`.
  - **功耗墙：145 W 开机保持（原厂 125 W）** — default OFF; ticking calls `power_mode.ps1 -Limit 145` (applies `nvidia-smi -pl 145` immediately and registers SYSTEM task `CMP30HX-PowerLimit`, boot +45s `-Apply` with retries); unticking restores the stock 125 W limit and removes the task (`-NoPowerLimit145`). CLI equivalents: `--power145` / `--no-power145` (GUI) or `-PowerLimit145` / `-NoPowerLimit145` (installers). Unlocking TPC + 145 W raises heat/power stress.
  - **音频：DP/HDMI 声音（实验性）** — default OFF; writes `\EFI\40HX\AUDIO.CFG=1`; the display-stage EFI exposes the hidden HDA function (30HX `10DE:1AEB`) and assigns its BAR0. Verified on ASUS 30HX + MSI H81M-E33: HDA controller / `NVIDIA High Definition Audio` / `P2710R-PRO (NVIDIA High Definition Audio)` endpoint enumerated OK; **actual audible playback and other motherboards are not confirmed** (root-port window layout dependent; failures affect audio only; see ESP `\EFI\40HX\HDAEXP.TXT`, common tags `VISIBLE_NO_ROOM` / `VISIBLE_RESOURCE_SKIPPED`).
  - Choices are remembered in `C:\ProgramData\cmp-display\gui-prefs.ini`; CLI flags override for that run.
- Opening the window does **not** start installing (only `--uninstall`, `--resume`, a passed / dropped `.rom` etc. auto-start).
- `BootOrder` always keeps Windows Boot Manager first; the EFI runs through a one-shot `BootNext` re-armed by the SYSTEM task `CMP30HX-DisplayBootNext`; if the newest EFI log lacks `HANDOFF_READY`, arming stops (no boot loop).

Verify after reboot:

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
# expected: VERIFICATION: PASS
```

## 3. Common commands

| Task | Command |
|---|---|
| Check and fix (recommended) | double-click `Check-And-Fix.cmd` (auto-fix → two Desktop reports) |
| Emergency restore (WinRE OK) | double-click `Emergency-Restore.cmd` or GUI 救急恢复 |
| GUI CLI modes (no window, admin) | `CMP30HX-Setup.exe --status` / `--self-test` / `--collect` |
| Option flags | `--tpc` / `--no-tpc`, `--rebar` / `--no-rebar`, `--audio` / `--no-audio`, `--sign-efi` / `--no-sign-efi`, `--efi-gen3` / `--no-efi-gen3`, `--power-tweaks` / `--no-power-tweaks`, `--power145` / `--no-power145`, `--resume` |
| Uninstall | GUI 恢复原状（卸载） or `CMP30HX-Setup.exe --uninstall [--yes]` (or `scripts\uninstall_display.ps1`) |
| Clean old version / other tool leftovers | GUI 清理旧版, `Clean-Old.cmd` or `CMP30HX-Setup.exe --clean-old` (or `scripts\clean_old_tools.ps1`) |
| Verify / benchmark / stress | `verify_display.ps1`; `python scripts\bench_gpu.py`; `python scripts\bench_gpu.py --stress 60 [--json]` |
| Power / clocks | **145 W power limit with boot persistence**: tick the GUI Advanced option (or `scripts\power_mode.ps1 -Limit 145` / installer `-PowerLimit145`) to apply `nvidia-smi -pl 145` immediately and register SYSTEM task `CMP30HX-PowerLimit` (saves `TargetLimitW`; boot+45s runs `-Apply`, retries until the driver is ready); `-Limit 125` or unticking in the GUI (`-NoPowerLimit145`) returns to the stock 125 W limit; `-Status` shows current/target/task state, `-Restore` removes the task and restores the original limit; **VBIOS override default output is the full TU116 tables `585ecb87…` (`--display-only` falls back to `8e958d28…`)**; `scripts\performance_mode.ps1` (lock 1500–2100 MHz) |
| Switch PCIe target | `scripts\set_pcie_gen.ps1 -Gen 2` / `-Gen 3` (Gen3 → Gen2 takes effect after reboot) |
| Collect reports | GUI 收集报告 or `scripts\collect_reports.ps1` (Desktop `CMP30HX-报告包-*.zip`) |
| Verify release | `Verify-Release.cmd` (against `SHA256SUMS.txt`) |
| Driver signature | "驱动签名" line of `scripts\status_summary.ps1` (signer of `nvlddmkm.sys`) |
| Console install | `scripts\build_and_install.ps1 -StockVbios <your.rom>` or `-AutoDump`; optional `-TpcUnlock`, `-Rebar`, `-Audio` (experimental HDA audio), `-SignEfi`, `-NoEfiGen3`, `-NoPowerTweaks` |
| Full script reference | [`scripts/README.md`](../scripts/README.md) |

## 4. Check-And-Fix (all-in-one)

`Check-And-Fix.cmd` runs **check → auto-fix → read-only report** (~10–30 s, self-elevates). The fix log goes to Desktop `CMP30HX-检查与修复-*.txt`; the report to Desktop `CMP30HX-诊断报告-*.txt` (backup under `work\report-*.txt`).

### 4.1 Auto check and fix

| Item | Action |
|---|---|
| Leftover ESP drive letters (`Q:/R:/S:/T:/W:/V:/U:` pointing at the EFI partition) | released |
| `\EFI\40HX\TPC.CFG` / `REBAR.CFG` / `AUDIO.CFG` / `GEN3.CFG` missing or wrong | rewritten to defaults (`TPC=0`, `REBAR=0`, `AUDIO=0`, `GEN3=1` when `DISPLAY.EFI` exists, `0` for an old single EFI); an explicit `REBAR.CFG=1` / `AUDIO.CFG=1` is kept |
| `GEN3.CFG=1` but `\EFI\30HX\DISPLAY.EFI` missing | copied from `BOOTX64.EFI` |
| 17 GPU display profile registry values | completed / corrected |
| `RMPcieLinkSpeed=0x80000009` (old Gen2 / Vietnamese Gen2 lock) | reported and corrected to `5` |
| stale / high-risk keys | removes `DevicesConnected`, `RmDisableGsp`, `RmDisableDisplay`, `EdidLock`, `RmDisableSec2`, ... |
| `vbios` override missing / different | rewritten from the installed file |
| `CMP30HX-DisplayBootNext` / `CMP30HX-Gen3Speed` / `CMP30HX-BootHealth` / `CMP30HX-PowerLimit` tasks | re-registered if missing, enabled if disabled (`PowerLimit` only when a `TargetLimitW` was saved); old Gen3 task gets the 6 triggers (boot 0/10/45s, logon 5/60s, wake-from-sleep `Power-Troubleshooter` event 1) |
| conflicting third-party tasks (Gen2 AIO / rommel / CMP30HXUnlocker / AutoHeal ...) | disabled (our tasks untouched) |
| leftover firmware boot entries of other unlockers (e.g. `CMP30HX Unlock` → `\EFI\CMP30HX\CMP30HX.EFI`) | saved to `work\bcd-firmware-before-*.txt`, then deleted (keeps `CMP30HX NOFLR Display`, Windows Boot Manager) |
| leftover ESP dirs (`\EFI\CMP30HX*`, `\EFI\30HXG3TEST`, `\EFI\CMPUNLOCKER` ...) | backed up to `work\backup\esp-leftover-*`, then removed |
| `BootNext` not armed | re-armed via `display_bootnext_arm.py` |
| PCIe not at Gen3 | tries `CMP30HX-Gen3Set.exe --gen 3 --wait 20 --fallback-gen2` now: falls back to **Gen2 x16 (~6 GB/s)** if Gen3 is impossible; a Gen2 target set by `set_pcie_gen.ps1 -Gen 2` is kept; failures distinguish `max=Gen1/cap=Gen1` (slot / riser / BIOS, with EFI log `LCAP` hint) from `max=Gen3/cap=Gen3 but cur=Gen1` (training request failed) |
| Driver / display / EFI log read-out | 30HX PnP status not OK (driver not loaded / possibly Code 43), nvidia-smi not communicating, driver differs from the tested one, `Display Active` not Enabled, missing `HANDOFF_READY`, ReBAR not effective, media DLL presence, ... |

### 4.2 Read-only report

System / UEFI or Legacy / Secure Boot / `powercfg /a`, Fast Startup & PCIe ASPM, `power-before-unlock.json`; display devices and `nvidia-smi` (incl. BAR1); GPU registry `vbios` / RM keys / stale / high-risk keys; installed `ProgramData` files and ESP contents (`BOOTX64.EFI` signature, `DISPLAY.EFI`, `TPC/REBAR/GEN3.CFG`); EFI logs (newest display stage head 30 + tail 30 + `[检查]` markers, previous Gen3-stage markers); `bcdedit` firmware entries, `CMP30HX-*` tasks, `gen3-set.log` / `display-autostart.log` / `verify-last.txt` / newest install log; **WHEA / PCIe related System events of the last 48 h** (max 10) and `boot-health.log` tail 10; `verify_display.ps1` + `bench_gpu.py`; automatic read-out.

### 4.3 Typical manual items

- **Secure Boot on** → turn it off in BIOS, or reinstall with "Secure Boot 自签 EFI" and append `CMP30HX-SB.cer` to BIOS Authorized Signatures (db).
- **Legacy / CSM boot** → switch to pure UEFI and reinstall.
- **Firmware ignores `BootNext` (common on some older boards)** → pick `CMP30HX NOFLR Display` in the firmware boot menu, or put it first in BIOS.
- **Missing `BOOTX64.EFI` / `DISPLAY.EFI` / installer files** → rerun `CMP30HX-Setup.exe` (or `Check-And-Fix.cmd` restores `DISPLAY.EFI`).
- **No `HANDOFF_READY` in the EFI log** / **post-Gen3 FLR failed** → send the report; the latter can be bypassed with `-NoEfiGen3` / unticking "EFI Gen3 阶段".
- **30HX device status not OK (driver not loaded / possibly Code 43)** → check Device Manager; a modified driver is required (RainCandy 621.72 recommended, not mandatory); the official signed driver may give Code 43.
- **Driver differs from the tested one** → any working modified driver is fine; if DP stays dark or only Gen1 shows, compare with RainCandy 621.72.
- **RM reports Gen1 / Gen2 only** → Gen2 fallback is automatic; for Gen3 use the CPU-direct x16 slot, no riser/adapter, BIOS PCIe Auto/Gen3; `RMPcieLinkSpeed=0x80000009` is corrected.
- **`REBAR.CFG=1` but not effective** → BIOS Above 4G Decoding missing or no free 8 GiB-aligned MMIO window; untick if not needed.
- **EFI ran but `Display Attached=No` / `Display Active=Disabled`** → make sure the monitor cable is on the 30HX DP port.

> No SPI / fuse writes, `BootOrder` untouched, driver files untouched; usernames in logs are redacted.

## 5. Emergency restore (no EFI / driver / Python needed)

- GUI **救急恢复** or **`Emergency-Restore.cmd`** (self-elevates; from WinRE / Safe Mode: `powershell -ExecutionPolicy Bypass -File scripts\emergency_restore.ps1`).
- Uses only `schtasks` / `bcdedit` / `mountvol` / `reg` / `powercfg`: deletes `CMP30HX-*` tasks; clears `BootNext` and deletes the `CMP30HX NOFLR Display` firmware entry; removes `\EFI\30HX\BOOTX64.EFI`, `DISPLAY.EFI` and `TPC/REBAR/GEN3.CFG` from the ESP; restores `backup\reg-before-display.reg` then removes our profile values; restores Fast Startup / PCIe ASPM and the power limit original values (if recorded).
- Keeps `C:\ProgramData\cmp-display\vbios.rom` and the self-signed certificate / `.cer`. Reboot to return to the locked state.

## 6. Files and logs

| Path | Content |
|---|---|
| `C:\ProgramData\cmp-display\vbios.rom` | your stock VBIOS backup (kept) |
| `C:\ProgramData\cmp-display\30hx-display-override-final.rom` | generated display-tables override (written to registry `vbios`, never flashed) |
| `C:\ProgramData\cmp-display\backup\reg-before-display.reg` | pre-install GPU registry backup |
| `C:\ProgramData\cmp-display\power-before-unlock.json` | original Fast Startup / PCIe ASPM values |
| `C:\ProgramData\cmp-display\power-limit-before.json` | original `OriginalLimitW` + boot target `TargetLimitW` (after `power_mode.ps1 -Limit`; removed by `-Restore`) |
| `C:\ProgramData\cmp-display\gui-prefs.ini` | remembered GUI advanced options |
| `C:\ProgramData\cmp-display\gen3-set.log` / `display-autostart.log` / `verify-last.txt` | Gen3 task, BootNext arming, verification log |
| `C:\ProgramData\cmp-display\work\boot-health.log` | one health line per boot (EFI ran, `HANDOFF_READY`, display, link, SM, OK/CHECK) |
| `C:\ProgramData\cmp-display\work\report-*.txt` / `checkfix-*.txt` / `setup-gui-*.log` | reports / fix logs / install and utility logs |

## 7. Limitations and notes

- **For personal testing only: it may have bugs, the unlock may fail, and the system may fail to boot. Prepare system recovery tools before use (iGPU / second GPU, Windows install media or WinRE / recovery USB, VBIOS backup and `Emergency-Restore.cmd`).**
- **HDA audio (experimental, default OFF)**: verified on ASUS 30HX + MSI H81M-E33 only to the point that the HDA controller and an NVIDIA High Definition Audio endpoint appear; actual audible playback and other motherboards are not confirmed. Failures affect audio only; reinstall unticked (`AUDIO.CFG=0`) or delete the file to disable.
- End-to-end display unlock is fully tested only on **ASUS CMP 30HX (`90.16.58.00.21`) + RainCandy 621.72 modified driver + MSI H81M-E33**; other brands / boards / drivers / VBIOS need their own verification.
- **Colorful 30HX (`90.16.58.00.27`)** VBIOS override was verified against the card's stock ROM (same layout, 77 edits, 0 warnings, output hash matches the file built on that machine); no monitor/EDID was attached there, so DP output is still to be confirmed. Other 30HX VBIOS layouts are adapted automatically but **not individually tested**; missing anchors stop with `needs a dedicated adapter` — run `--diagnose` and send the output / `.rom` for an adapter (see section 1b).
- **A modified driver is required**; RainCandy 621.72 is only a recommendation (fully tested), not mandatory; the official signed driver was not made to work (one report so far, root cause not isolated).
- The EFI Gen3 retrain poll logs `retrain=false` in both stages on the test box: **actual link training is done by the Windows task**, which steps through `SET(2)` then `SET(3)` and retries every 200 ms during the first 20 s; on the test box the boot task reached Gen3 x16 on attempt 1.
- ReBAR 8 GiB activation, Secure Boot **on** + self-signed EFI, hardware NVDEC / NVENC codec tests and DVI (J5) are not verified/tested.
- Refresh rates: 2560×1440 8 bpc works at 60 / 75 / 100 / 144 Hz (single card / monitor; 144 Hz is close to the limit and may flicker over long runs, 120 Hz is safest); 165 / 180 Hz exceed the DP 1.2 HBR2 margin and may be unstable.
- Idle / app-open blink (stable while playing video / gaming) **may** be the display link briefly losing lock during GPU power-state transitions (hypothesis, no register-level measurement); locking max performance usually avoids it (`performance_mode.ps1`).
- Core clock under sustained load is ~1905 MHz (stock boost ceiling; `nvidia-smi` `Max Clocks 2100` is only the top table entry; PROG / P-State tables are stock; forcing `-lgc 2100,2100` still ~1905 MHz; ~100 W / 125 W, no throttling).
- `nvidia-smi`'s `PCIe Generation Current: 1` is misleading on this card / driver; trust `verify_display.ps1` bandwidth or `CMP30HX-Gen3Set.exe --status`.
- Do not set `RmDisableSec2` / `RMDisableAcr` / `RMAllowPrivSecDisabled` / `RmDisableFsp` / `RmDisableGsp` (caused BSOD loops in testing).
- If `ngthaihoc/CMP30HXmodtoGEN2` was installed, its task may lock the link back to Gen2 (`RMPcieLinkSpeed=0x80000009`) — uninstall / disable it (`Check-And-Fix` corrects and warns).
- The installer disables Fast Startup and PCIe ASPM by default only to reduce Gen3 speed drops; it does not change hardware capability. Overlapping `CMP30HX-Gen3Speed` runs are skipped (IgnoreNew); its 6 triggers are boot 0/10/45s, logon 5/60s and wake-from-sleep, and `Gen3Set` retries every 200 ms for the first 20 s (500 ms up to 45 s, then 1 s) so it switches as soon as the driver is ready.
- Claims with limited evidence are marked "may / possibly"; see [`FINDINGS.md`](FINDINGS.md).

## 8. Relation to other 30HX tools

- **Upstream ideas / engines**: [physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker) (GPL-2.0, generic UEFI unlock engine), [Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker) (MIT, 40HX EFI / display-unlock approach), [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) (BootNext persistence idea).
- **Complementary / conflicting**: [rommel193911-sudo/cmp30hx-unlocker](https://github.com/rommel193911-sudo/cmp30hx-unlocker) (no display output), [ngthaihoc/CMP30HXmodtoGEN2](https://github.com/ngthaihoc/CMP30HXmodtoGEN2) (Gen2 scheme, task conflicts with our Gen3). Do not mix.
