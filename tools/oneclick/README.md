# CMP30HX-Setup.exe (double-click GUI installer, v1.2.2 — display name "30HX 解锁工具")

`CMP30HX-Setup.exe` is the one-click installer for the CMP 30HX display
unlock. It is built from `CMP30HXSetup.cs` + `app.manifest` with the built-in
.NET Framework 4 C# compiler (no SDK, no extra runtime). The repository does
not commit the compiled EXE (it is in `.gitignore`); the Release zip includes
an EXE built from the tagged source, or build it yourself with
`tools/oneclick/build.ps1` (default output: repository root, next to
`OneClick-Install.cmd`).

## What it does when you double-click it

1. UAC prompt (`requireAdministrator` manifest). Opening the window does **not**
   start installing by itself: click **开始安装** (bottom left) to begin, or
   **恢复原状（卸载）** (bottom right) if you only want to uninstall (no need to
   run an install first). Only `--uninstall`, `--resume`, a passed / dropped
   `.rom`, or `--tpc` / `--yes` scripted flows start automatically.
2. Looks for a stock VBIOS dump (`*30hx*.rom` / `*30hx*.bin` / `*90.16.58*.rom`
   next to the exe, parent folder, Desktop, Documents, Downloads; also
   `C:\ProgramData\cmp-display\vbios.rom`; override/variant/backup names are
   skipped). **No file needed**: if nothing suitable is found it captures the
   VBIOS from the card (`-AutoDump`: `VbiosGrab` in Windows, fallback one reboot
   with `VBIOSDUMP.EFI` and automatic `--resume`).
3. **开核：同时解锁 TPC/SM** is optional and **off by default** (stock 22 SM).
   If the user ticks it, the **开核提醒** confirmation is shown first; answering
   No installs with the stock 22 SM. The reminder is skipped for `--yes` and
   `--resume` (the choice made before the auto-dump reboot is carried over via
   `--tpc` / `--no-tpc`).
3b. **ReBAR：8 GiB（实验性）** is optional and **off by default** (writes
   `EFI\40HX\REBAR.CFG=0`). If ticked, the **ReBAR 提醒** dialog explains that it
   needs BIOS Above 4G Decoding + a free 8 GiB-aligned 64-bit MMIO window, that
   the EFI skips it otherwise, and how to roll back (delete `\EFI\40HX\REBAR.CFG`
   in WinRE or rerun the installer unticked). The choice is carried over to the
   auto-dump resume run via `--rebar` / `--no-rebar`.
3c. **Secure Boot：自签 EFI（高级）** is optional and **off by default**. If
   ticked, the **Secure Boot 自签提醒** dialog explains that the installer
   creates/reuses a self-signed code-signing cert (`CN=CMP30HX-EFI-SelfSign`,
   LocalMachine\My), signs the ESP EFI, exports `CMP30HX-SB.cer`, and that the
   user must append that `.cer` to BIOS Authorized Signatures (db) before
   enabling Secure Boot (the installer does not change BIOS Secure Boot
   settings). Carried over via `--sign-efi` / `--no-sign-efi`.
3d. **EFI Gen3 阶段（推荐）** is **on by default** (`\EFI\40HX\GEN3.CFG=1`):
   `BOOTX64.EFI` runs the EFI Gen3 stage (4 gates + Gen3 policy/TLS +
   post-Gen3 FLR) and chains to `DISPLAY.EFI` (display stage) -> Windows.
   Unticking it passes `-NoEfiGen3` (`GEN3.CFG=0`; Gen3 only via the Windows
   `CMP30HX-Gen3Speed` task). Carried over via `--efi-gen3` / `--no-efi-gen3`.
3e. **Gen3 稳定性：关快速启动 + ASPM** is **on by default**. It passes
   `-NoPowerTweaks` when unticked; otherwise the installer disables Fast
   Startup (`HiberbootEnabled=0`) and PCIe ASPM (AC/DC=0) and saves the
   originals to `power-before-unlock.json` (restored on uninstall). Carried
   over via `--power-tweaks` / `--no-power-tweaks`.
4. Runs `scripts\build_and_install.ps1` with the output streamed into the window
   (and to `C:\ProgramData\cmp-display\work\setup-gui-<timestamp>.log`).
   The installer scripts also disable Fast Startup (`HiberbootEnabled=0`) and
   PCIe ASPM (AC/DC=0) by default to keep Gen3 stable; originals are saved to
   `C:\ProgramData\cmp-display\power-before-unlock.json` and restored on uninstall.
5. On success shows a green summary with **立即重启 / 稍后重启**; on failure shows
   the exit code, common causes, **开始安装** again and a button to open the log.

Window layout (v1.2.2, simplified/restyled): window title and header title are
**30HX 解锁工具** (subtitle "CMP 30HX 显示解锁 + PCIe Gen3 · 一键安装 / 恢复 · v1.2.2");
a thin **progress bar** below the status line (marquee while reading status at
startup / during restore and utility runs; determinate during install: build
steps `=== n/6 ...` map to 22/34/46/58/70/82 %, VBIOS override 40 %, EFI built
80 %, task registration 92 %, 100 % on success; hidden when idle) — a dark blue
**header banner** (title, subtitle, one-line subtitle, **关于** and **检查更新** buttons on the
right; tooltips on the checkboxes and buttons; advanced-option choices are
remembered in `C:\ProgramData\cmp-display\gui-prefs.ini`, CLI flags override
them for that run; the log opens automatically when an install/restore/utility
run fails); a status line with the
**高级选项 ▾** toggle button on the right; a compact white **status card**
(4-5 lines via `status_summary.ps1 -Compact`: device, driver + modified/NVIDIA
signature + Display Attached/Active + clock, PCIe link, Fast Startup/ASPM +
last verification, task states + trigger count when elevated); a white log box;
a flat **utility row** (刷新状态 / 跑分·自检 / 检查与修复 / 收集报告 / 救急恢复 /
清理旧版 / 切 Gen3 / 切 Gen2, 32 px high, light grey; 救急恢复 uses amber text); and the
bottom primary row (**开始安装** blue filled / **立即重启** green filled on the
same slot, **稍后重启**, **打开日志**, **恢复原状（卸载）** red outline on the right).
The six checkboxes (开核, ReBAR, 音频 HDA (experimental), Secure Boot 自签, EFI Gen3 阶段, Gen3 稳定性)
are collapsed inside **高级选项** by default (two-column white panel); the status
card, log box and buttons re-layout when it is toggled or the window is resized.

- **刷新状态** re-runs `scripts\status_summary.ps1 -Compact` and updates the card;

- **开始安装** (bottom left) / **恢复原状（卸载）** (bottom right) as before;
- **刷新状态** re-runs `scripts\status_summary.ps1` and updates the panel;
- **跑分/自检** runs `verify_display.ps1` + `bench_gpu.py` (Python from
  `python-path.txt` or `python`), streaming into the log;
- **检查与修复** runs `scripts\check_and_fix.ps1` (reports on the Desktop);
- **切 Gen3** / **切 Gen2** run `scripts\set_pcie_gen.ps1 -Gen 3|2` (Gen2 asks
  for confirmation; Gen3->Gen2 takes effect after the next reboot);
- **收集报告** runs `scripts\collect_reports.ps1`: packs the newest desktop
  reports (检查与修复 / 诊断报告), work reports + `setup-gui-*.log`, `gen3-set.log`,
  `display-autostart.log`, `verify-last.txt`, `power-before-unlock.json`, a live
  `status-summary.txt` and `nvidia-smi.csv` into
  `Desktop\CMP30HX-报告包-yyyyMMdd-HHmmss.zip`;
- **救急恢复** asks for confirmation, then runs `scripts\emergency_restore.ps1`
  (no EFI / driver / Python needed): deletes CMP30HX-* tasks, removes ESP
  `\EFI\30HX\BOOTX64.EFI` + `DISPLAY.EFI` + `TPC/REBAR/GEN3.CFG`, clears BootNext
  and the `CMP30HX NOFLR Display` firmware entry, restores
  `backup\reg-before-display.reg` then removes our profile values, and restores
  Fast Startup / PCIe ASPM originals; afterwards offers 立即重启 / 稍后重启
  (keeps `vbios.rom` and the self-signed cert);
- **清理旧版** asks for confirmation, then runs `scripts\clean_old_tools.ps1`
  (same as `Clean-Old.cmd` / `--clean-old`): uninstalls the current / old
  installation, backs up (to `work\backup\old-tools-*`) and removes conflicting
  third-party tasks, leftover firmware boot entries, leftover ESP dirs and other
  tools' ProgramData folders (e.g. `CMP30HXUnlocker`), and fixes a leftover
  `RMPcieLinkSpeed=0x80000009`; keeps `vbios.rom` / certs / caches;
- **打开日志** opens the current log (install / restore / utility runs each
  write `work\setup-gui-<mode>-<timestamp>.log`).

Utility buttons are disabled while a run is in progress; on finish the status
line reports success/failure, the log button appears and the status card is
refreshed.

## Command line

```text
CMP30HX-Setup.exe --status          print status summary (CLI, no window, needs elevation)
CMP30HX-Setup.exe --self-test       verify_display.ps1 + bench_gpu.py (CLI)
CMP30HX-Setup.exe --collect         pack reports + logs into Desktop\CMP30HX-报告包-*.zip (CLI)
CMP30HX-Setup.exe --clean-old       uninstall old version + clean leftovers of rommel / CMP30HXUnlocker / Gen2 AIO ... (CLI)
CMP30HX-Setup.exe --audio | --no-audio  experimental HDA audio (AUDIO.CFG=1/0, 30HX 10DE:1AEB)
CMP30HX-Setup.exe [<vbios.rom>]     drag a rom / pass the path to skip auto-find
CMP30HX-Setup.exe --tpc             tick the TPC/SM core unlock (still asks first)
CMP30HX-Setup.exe --no-tpc          keep the TPC/SM core unlock off (default)
CMP30HX-Setup.exe --rebar           tick the experimental 8 GiB ReBAR option (still asks first)
CMP30HX-Setup.exe --no-rebar        keep ReBAR off (default)
CMP30HX-Setup.exe --sign-efi         sign the ESP EFI with a self-signed cert (still asks first)
CMP30HX-Setup.exe --no-sign-efi      keep the EFI unsigned (default)
CMP30HX-Setup.exe --efi-gen3         enable the EFI Gen3 stage (default)
CMP30HX-Setup.exe --no-efi-gen3      disable the EFI Gen3 stage (Windows task only)
CMP30HX-Setup.exe --power-tweaks     disable Fast Startup + PCIe ASPM on install (default)
CMP30HX-Setup.exe --no-power-tweaks  leave Fast Startup / PCIe ASPM unchanged
CMP30HX-Setup.exe --uninstall       start in restore mode (uninstall_display.ps1)
CMP30HX-Setup.exe --uninstall --yes no confirmation dialog
CMP30HX-Setup.exe --resume          used by the one-shot CMP30HX-DumpResume task
```

## Requirements (same as the script)

Windows 10/11 with .NET Framework 4.x (built in), internet access, a
**modified (魔改) driver** for the 30HX installed (RainCandy 621.72 is only a
recommendation - fully tested - not a requirement; other modified drivers also
work; fully tested: RainCandy 621.72
modified driver, device name `NVIDIA CMP 30HX (RainCandy Technology)`, CPU-RM;
the official NVIDIA-signed driver was not made to work with the unlock - it may
fail with Code 43), and a CMP 30HX (`10de:2189`). A VBIOS dump is optional
(auto-captured). **Git, Python 3 and the Rust UEFI toolchain do not need to be
preinstalled**: `build_and_install.ps1` downloads/installs what is missing under
`C:\ProgramData\cmp-display`; `nv-uefi-unlocker` and crates are downloaded on
first run.

## Build

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\oneclick\build.ps1
# or specify an output path:
powershell -ExecutionPolicy Bypass -File .\tools\oneclick\build.ps1 -OutFile D:\CMP30HX-Setup.exe
```

`build.ps1` runs the in-box csc (`/nologo /optimize+ /target:winexe` with
`app.manifest`, `System.Windows.Forms.dll`, `System.Drawing.dll`) and prints
the output size, SHA-256 and the `GuiVersion` / `ReleaseTag` constants found
in `CMP30HXSetup.cs`. The in-box .NET Framework csc does **not** support
`/deterministic`: each build embeds a fresh PE timestamp and MVID, so
rebuilding the same source gives a different SHA-256. Source + version
constants are canonical; hashes recorded below identify a particular build
only. CI (`.github/workflows/ci.yml`) rebuilds the GUI from source and also
fails if a compiled `CMP30HX-Setup.exe` is ever committed.

Change the version string in `CMP30HXSetup.cs` (`GuiVersion` / `ver.Text`, currently
`v1.2.2`; `ReleaseTag` = `v1.0.8` for the update check; the window/header title
is `30HX 解锁工具`) and `CHANGELOG.md` when releasing. v1.2.2 has seven checkboxes inside 高级选项:
开核, ReBAR, 音频 HDA (experimental, default OFF; `-Audio` / `-NoAudio` / `AUDIO.CFG=1`),
Secure Boot 自签, EFI Gen3 阶段 (default ON), Gen3 稳定性
(关快速启动 + ASPM, default ON), 功耗墙 145 W 开机保持 (default OFF; `--power145` / `--no-power145`,
`-PowerLimit145` / `-NoPowerLimit145`; ticking applies 145 W + registers `CMP30HX-PowerLimit`,
unticking restores the original 125 W and removes the task) and passes `-TpcUnlock`/`-NoTpcUnlock`,
`-Rebar`/`-NoRebar`, `-Audio`/`-NoAudio`, `-SignEfi`/`-NoSignEfi`, `-NoEfiGen3`, `-NoPowerTweaks`,
`-PowerLimit145`/`-NoPowerLimit145`
to `build_and_install.ps1`; the utility buttons call `status_summary.ps1`,
`verify_display.ps1` + `bench_gpu.py`, `check_and_fix.ps1`, `set_pcie_gen.ps1`,
`collect_reports.ps1`, `emergency_restore.ps1` and `clean_old_tools.ps1` from `scripts\` (or
`C:\ProgramData\cmp-display\`).

## Tested

2026-12-31 on the test machine: VBIOS auto-grab in Windows and UEFI-dump
fallback, 开核 on/off (`tpc_unlk=1 sms=24` / `tpc_unlk=0 sms=22`), structure
adaptation from GPU-Z / nvflash / raw dumps, restore (`--uninstall`), and
`VERIFICATION: PASS`. v1.0.4 (2027-01-01): rebuilt with csc after adding the
ReBAR, Secure Boot self-sign and EFI Gen3-stage checkboxes. v1.0.5
(2027-01-01): rebuilt with csc (31,744 bytes, SHA-256
`7ed82b3f45df49c604060cb5b07fa49b32d26dab884771d3c900791d28cd0f23`) after adding
the status panel, 刷新状态 / 跑分·自检 / 检查与修复 / 切 Gen3 / 切 Gen2 buttons and
the Gen3 稳定性 checkbox; launched elevated on the test machine and the status
panel was verified to show device, driver+signature, PCIe Gen3 x16, power
settings, last verification PASS and tasks (4 triggers); the bench command
(verify_display.ps1 + bench_gpu.py) was verified from the shell; the button
clicks themselves were not automated in the elevated window. v1.0.6
(2027-01-01): rebuilt with csc (34,304 bytes, SHA-256
`5909d0abd33545c1353131277dcee4c92f222f2d1bea915e8ef02aa060f70ab9`) after adding
收集报告 and 救急恢复 buttons (utility row moved above the bottom row, log box
shortened); launched elevated and all 17 controls (5 checkboxes, status panel,
7 utility buttons, 开始安装 / 恢复原状) were verified via UI Automation;
`collect_reports.ps1` produced a 14-file zip from the shell and
`emergency_restore.ps1` was run end-to-end (tasks, ESP EFI+CFG, firmware entry,
registry profile, power settings all cleaned/restored) followed by a successful
reinstall. v1.0.7 (2027-01-01): rebuilt with csc (36,352 bytes, SHA-256
`0ef9a840f1d4d2a1393d7072836ea664084fdec96030d3c479fec5942ec3c306`) with the
simplified layout (header banner, collapsible 高级选项, compact 4-5 line status
card via `-Compact`, flat buttons); launched elevated and screenshotted
(collapsed), and an asInvoker test build was used to click 高级选项 (panel
opens, status card/log shift down) and 收集报告 (report zip created on the
Desktop); layout re-verification via screenshot. v1.0.8 (2027-01-01): rebuilt with csc
(45,056 bytes, SHA-256
`7ad163b6c6f6a7813de3d5bcdf530068c8b3ab4ea6af8dcf77f361e1bd960b47`) adding 关于 /
检查更新 header buttons, tooltips, remembered preferences (`gui-prefs.ini`),
auto-open log on failure and the CLI modes `--status` (status summary printed
to the parent console), `--collect` (report zip created) - both verified from an
elevated shell; GUI launch / layout not re-screenshotted after these small
additions. v1.0.9 (2027-01-01): rebuilt with csc (47,104 bytes, SHA-256
`5d151cbdb65ab97f3630e0d733a81b3e48337e7d577dd36fab49d0a8a74ca84c`) adding the
thin progress bar; launch screenshots at ~1 s (marquee visible while reading
status) and ~7 s (status loaded, bar hidden) verified. v1.1.0 (2027-01-01):
rebuilt with csc (47,104 bytes, SHA-256
`16e8b4d4d695b70e144314bd0fcc1f401b1934a7d3f61dd171636ffaf14b67d3`) — display
name changed to **30HX 解锁工具** (window title, header title, About dialog);
exe file name stays `CMP30HX-Setup.exe`; launch verified via UI Automation
(window name "30HX 解锁工具", header "30HX 解锁工具", subtitle v1.1.0). v1.2.0 (2027-01-01):
rebuilt with csc (49,152 bytes, SHA-256
`9dea2cb2d77ee17a88d7a550612186a2e8fd06270892e88440664dceb51bd6fb`) adding the
清理旧版 button (script `clean_old_tools.ps1`, CLI `--clean-old`); compile
verified, `clean_old_tools.ps1` verified end-to-end from an elevated shell with
probe leftovers (task, ProgramData folder, firmware entries, ESP `\EFI\40HX`)
and followed by a successful `build_and_install.ps1` reinstall; the new button
click itself was not automated.

v1.2.1 (2027-01-01): rebuilt with csc (50,688 bytes, per-build SHA-256) adding the experimental HDA audio checkbox (`--audio` / `--no-audio`, `-Audio` / `-NoAudio`, `\EFI\40HX\AUDIO.CFG`), while upstream cmpunlocker was moved to `01f0bf6e` (HDA audio step) and the 30HX patch gained `10DE:1AEB` / resource-assignment support; verified on ASUS 30HX + MSI H81M-E33 that Windows enumerates `High Definition Audio 控制器` (`10DE:1AEB`) OK and endpoint `P2710R-PRO (NVIDIA High Definition Audio)`; audible playback and other motherboards not yet confirmed. GUI button click for 音频 was not UI-automated.

v1.2.2 (2027-01-02): adds the 145 W persistent power-limit checkbox (default OFF; passes `-PowerLimit145` / `-NoPowerLimit145` to `build_and_install.ps1`, which forwards to `install_display.ps1` -> `power_mode.ps1 -Limit 145` / `-Restore`), remembers `power145` in `gui-prefs.ini`, carries `--power145` / `--no-power145` through `--resume`, and defaults to the full TU116 VBIOS override `585ecb87…` (display tables + DP `before_lt` + PROG/P-State; `install_display.ps1` / `build_and_install.ps1` expected hash updated).
