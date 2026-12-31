# CMP 30HX - Display Unlock + PCIe Gen3 One-Click Install (Windows)

[中文 README](README.md)

A pure-software display-output unlock for the NVIDIA CMP 30HX (TU116, PCI ID `10de:2189`, 6 GiB): lights up the DP / DVI outputs, switches PCIe to Gen3 x16, optionally unlocks the TPC/SM cores, and ships one-click install / restore tooling. **No SPI flashing, no fuse programming, no driver modification.**

- **One-click installer (Windows)** — `CMP30HX-Setup.exe` (GUI v1.0.8): finds a stock VBIOS or captures it from the card inside Windows (falling back to one reboot with a UEFI dumper), builds a structure-driven software VBIOS override, installs the EFI, registry profile and scheduled tasks, and offers restore. The window has a status card (device, driver + signature, PCIe link, power settings, last self-test, tasks), a collapsed **Advanced options** panel (TPC unlock, ReBAR, Secure Boot self-sign, EFI Gen3 stage, Gen3 stability), and utility buttons: 刷新状态 / 跑分·自检 / 检查与修复 / 收集报告 / 救急恢复 / 切 Gen3 / 切 Gen2. Source: [`tools/oneclick/README.md`](tools/oneclick/README.md).
- **Display unlock** — before Windows starts the EFI (`\EFI\30HX\BOOTX64.EFI`) temporarily opens the display engine / display fuse shadows; Windows restores the gutted display tables through a `vbios` registry override and the driver lights up the 30HX DP port. See [`efi/README.md`](efi/README.md) and [`vbios/README.md`](vbios/README.md).
- **PCIe Gen3 (two-stage EFI)** — `CMP30HX-Gen3Speed` / `CMP30HX-Gen3Set.exe` requests Gen3 through RM `BUS_SET_PCIE_SPEED(3)`; by default `GEN3.CFG=1` lets `BOOTX64.EFI` run the Gen3 stage (4-gate payload + GPU/root-port `LnkCtl2.TLS=3` + retrain poll + post-Gen3 FLR) and chain to `DISPLAY.EFI` (NOFLR display unlock + TLS re-apply + cleanup) -> Windows. The Gen3 task has 4 delayed retry triggers plus a wake-from-sleep trigger.
- **Optional ReBAR 8 GiB (experimental, default OFF)** — `REBAR.CFG=1` (`-Rebar` / `--rebar`): lets the EFI relocate BAR1 into an 8 GiB-aligned 64-bit MMIO window (needs BIOS Above 4G Decoding; not verified to activate on the H81 test board).
- **Video engines (NVDEC / NVENC)** — the EFI fuse stage clears `OPT_NVDEC_DISABLE` / `OPT_NVENC_DISABLE` / `OPT_VIDEO_21274`; `bench_gpu.py` checks the user-mode DLLs and runs FP32 benchmarks / stress tests.
- **Secure Boot self-sign (optional, advanced)** — `-SignEfi` / `--sign-efi` signs the ESP EFI with a local self-signed code-signing certificate `CN=CMP30HX-EFI-SelfSign` and exports `CMP30HX-SB.cer`; you must append it to BIOS Authorized Signatures (db) yourself.
- **Gen3 stability** — installer disables Fast Startup and PCIe ASPM by default (originals saved to `power-before-unlock.json`, restored on uninstall); the Gen3 task retries at boot, boot+45 s, logon+15 s, logon+60 s and after wake from sleep; `CMP30HX-BootHealth` appends one health line per boot to `work\boot-health.log`.
- **Diagnostics / recovery** — `Check-And-Fix.cmd` (auto-fix + read-only report, including WHEA/PCIe event-log readout and `RMPcieLinkSpeed=0x80000009` correction), `scripts\collect_reports.ps1` (one zip with reports + logs + live status), `Emergency-Restore.cmd` / `scripts\emergency_restore.ps1` (no EFI / driver / Python needed; usable from WinRE), `scripts\verify_release.ps1` (check a release zip against `SHA256SUMS.txt`).
- **Tools** — `scripts\bench_gpu.py` (`--stress N`, `--json`), `scripts\power_mode.ps1` (`-Limit 125|145`, `-Restore`), `scripts\set_pcie_gen.ps1 -Gen 2|3`, `scripts\status_summary.ps1 -Compact`, `scripts\performance_mode.ps1`, `verify_display.ps1`.

## Requirements

Windows 10/11 64-bit, a **modified (patched) NVIDIA driver** for the 30HX installed (not limited to a single version or source; fully tested: RainCandy 621.72, which shows `NVIDIA CMP 30HX (RainCandy Technology)` and is **recommended**), internet access, and an **iGPU or a second GPU** for install / first reboot. **The official NVIDIA-signed driver was not made to work with this display unlock** (device Error, possibly Code 43).

## Quick start

1. Download `cmp30hx-display-unlock.zip` from [Releases](https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest), verify it against `SHA256SUMS.txt` (`Get-FileHash .\cmp30hx-display-unlock.zip -Algorithm SHA256`, or run `Verify-Release.cmd`), and extract it locally.
2. Run `CMP30HX-Setup.exe` as administrator and click **开始安装** (Start install). Recommended defaults are used unless you open **高级选项 ▾** (TPC unlock OFF, ReBAR OFF, Secure Boot self-sign OFF, EFI Gen3 stage ON, Gen3 stability ON).
3. Reboot when asked (the installer offers 立即重启 / 稍后重启).
4. Verify after reboot:
   ```powershell
   powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
   # expected: VERIFICATION: PASS
   python C:\ProgramData\cmp-display\bench_gpu.py --stress 60   # optional stress test
   ```

`BootOrder` keeps Windows Boot Manager first; the EFI runs through a one-shot `BootNext` re-armed by the SYSTEM task `CMP30HX-DisplayBootNext`. If the newest EFI log lacks `HANDOFF_READY`, arming is skipped (no boot loop).

## Command line

```powershell
CMP30HX-Setup.exe --status          # print status summary (CLI, no window)
CMP30HX-Setup.exe --self-test       # verify_display.ps1 + bench_gpu.py
CMP30HX-Setup.exe --collect         # pack reports + logs into Desktop\CMP30HX-报告包-*.zip
CMP30HX-Setup.exe --uninstall [--yes] [--resume]
CMP30HX-Setup.exe --tpc|--no-tpc --rebar|--no-rebar --sign-efi|--no-sign-efi --efi-gen3|--no-efi-gen3 --power-tweaks|--no-power-tweaks
.\Verify-Release.cmd [zip]          # compare zip SHA-256 with SHA256SUMS.txt
.\Check-And-Fix.cmd                 # check -> auto-fix -> report (Desktop)
.\Emergency-Restore.cmd             # emergency rollback (also works from WinRE)
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Limit 145   # power limit 125/145 W
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Restore
python .\scripts\bench_gpu.py --stress 60 --json
```

## Check-And-Fix (all-in-one)

Double-click `Check-And-Fix.cmd`: releases leftover ESP drive letters, rewrites `TPC.CFG=0` / `REBAR.CFG=0`, validates `GEN3.CFG` and `DISPLAY.EFI`, fixes GPU registry profile and `vbios` override, corrects `RMPcieLinkSpeed=0x80000009` to 5, re-registers / enables `CMP30HX-*` tasks (adds the delayed retry + wake triggers and the BootHealth task to old installs), disables conflicting third-party tasks, deletes leftover firmware entries / ESP dirs of other unlockers, tries Gen3 now, re-arms `BootNext`, then writes two read-only reports to the Desktop (`CMP30HX-检查与修复-*.txt`, `CMP30HX-诊断报告-*.txt`, including EFI logs, verify + bench, WHEA/PCIe event-log excerpt, boot-health log and automatic read-out). Manual items it lists: Secure Boot on, Legacy boot, firmware ignoring BootNext, missing files, driver not loaded / Code 43, RM Gen1/Gen2-only slot, display not attached, ReBAR skipped, post-Gen3 FLR failure.

## Known limitations

- Fully tested only on ASUS CMP 30HX (`90.16.58.00.21`) + RainCandy 621.72 modified driver + MSI H81M-E33; other brands / VBIOS / boards need their own verification (structure-driven VBIOS patcher adapts other layouts but was not individually tested).
- The Retrain bit poll in the EFI Gen3 stage logged `retrain=false` on the H81 test box: **actual link training is still done by the Windows task** (~7-9 s after boot). Whether EFI Gen3 helps on boards where RM reports `max=Gen1/cap=Gen1` (X99 report) is not verified yet.
- ReBAR 8 GiB activation was not verified on the test board; Secure Boot **on** with the self-signed EFI was not tested; NVDEC/NVENC only checked fuse shadows + userspace DLL presence (no hardware encode/decode test).
- `nvidia-smi`'s `PCIe Generation Current: 1` is misleading on this card/driver; trust `verify_display.ps1` bandwidth or `CMP30HX-Gen3Set.exe --status`.
- Core clock: sustained load sits at ~1905 MHz (the stock boost ceiling; `Max Clocks 2100` is only the top table entry; PROG/P-State tables are stock).
- The original contribution of this repository is the **30HX (TU116) NOFLR handoff** (Booter staging window `IMAGE_BYTES=0x200000`, 5-write volatile display payload, display-tables-only VBIOS override); see [`docs/NOFLR.md`](docs/NOFLR.md) and [`docs/FINDINGS.md`](docs/FINDINGS.md). The Gen3 EFI stage and 4-gate payload layout follow the same approach as community tools (payload SHA-256 `56e5addb…`); no third-party closed-source binaries are bundled.

## License / credits

GPL-2.0. UEFI engine and ideas build on [Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker) (MIT), [physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker) (GPL-2.0), [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) and others; see [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and [`licenses/`](licenses/). If you repost or repackage, please keep the license and attribution, and verify the SHA-256 above.

## Disclaimer

Hardware research / personal use, beta quality. Use at your own risk. No SPI / fuse writes; you can roll back with “恢复原状”, `uninstall_display.ps1`, or `Emergency-Restore.cmd`.
