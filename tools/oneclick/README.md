# CMP30HX-Setup.exe (double-click GUI installer, v1.0.1)

`CMP30HX-Setup.exe` (repository root) is the one-click installer for the
CMP 30HX display unlock. It is built from `CMP30HXSetup.cs` + `app.manifest`
with the built-in .NET Framework 4 C# compiler (no SDK, no extra runtime).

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
4. Runs `scripts\build_and_install.ps1` with the output streamed into the window
   (and to `C:\ProgramData\cmp-display\work\setup-gui-<timestamp>.log`).
5. On success shows a green summary with **立即重启 / 稍后重启**; on failure shows
   the exit code, common causes, **开始安装** again and a button to open the log.

Other controls: **恢复原状（卸载）** (bottom right) runs
`scripts\uninstall_display.ps1` and offers a reboot; **打开日志文件** opens the
current log.

## Command line

```text
CMP30HX-Setup.exe [<vbios.rom>]     drag a rom / pass the path to skip auto-find
CMP30HX-Setup.exe --tpc             tick the TPC/SM core unlock (still asks first)
CMP30HX-Setup.exe --no-tpc          keep the TPC/SM core unlock off (default)
CMP30HX-Setup.exe --uninstall       start in restore mode (uninstall_display.ps1)
CMP30HX-Setup.exe --uninstall --yes no confirmation dialog
CMP30HX-Setup.exe --resume          used by the one-shot CMP30HX-DumpResume task
```

## Requirements (same as the script)

Windows 10/11 with .NET Framework 4.x (built in), internet access, a
**modified (魔改) driver** for the 30HX installed (tested: RainCandy 621.72
modified driver, device name `NVIDIA CMP 30HX (RainCandy Technology)`, CPU-RM;
the official NVIDIA-signed driver was not made to work with the unlock - it may
fail with Code 43), and a CMP 30HX (`10de:2189`). A VBIOS dump is optional
(auto-captured). **Git, Python 3 and the Rust UEFI toolchain do not need to be
preinstalled**: `build_and_install.ps1` downloads/installs what is missing under
`C:\ProgramData\cmp-display`; `nv-uefi-unlocker` and crates are downloaded on
first run.

## Build

```powershell
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /optimize+ ^
  /target:winexe /win32manifest:app.manifest ^
  /r:System.Windows.Forms.dll /r:System.Drawing.dll ^
  /out:..\..\CMP30HX-Setup.exe CMP30HXSetup.cs
```

Change the version string in `CMP30HXSetup.cs` (`title.Text`, currently
`… v1.0.0`) and `CHANGELOG.md` when releasing.

## Tested

2026-12-31 on the test machine: VBIOS auto-grab in Windows and UEFI-dump
fallback, 开核 on/off (`tpc_unlk=1 sms=24` / `tpc_unlk=0 sms=22`), structure
adaptation from GPU-Z / nvflash / raw dumps, restore (`--uninstall`), and
`VERIFICATION: PASS`.
