# Building the CMP 30HX (TU116) NOFLR display EFI

This directory contains a source patch against upstream
[Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker), plus small helpers
to create the three binary inputs. **No NVIDIA firmware binaries are included
in this repository.**

The test build used Rust 1.101.0 with the `stable-x86_64-pc-windows-gnu`
toolchain (target `x86_64-unknown-uefi`), built on Windows.

## 1. Base source and patch

```powershell
git clone https://github.com/Cyridd/cmpunlocker.git
cd cmpunlocker
git checkout 01f0bf6e396969d30d3d5914928b518278e48b2a
git apply <path-to-this-repo>\efi\cmpunlocker-30hx-display.patch
```

The patch adapts the 40HX/TU106 EFI to CMP 30HX/TU116 for the **NOFLR display**
path:

- accepts PCI ID `10de:2189` alongside `10de:1f0b`; TU116 FWSEC/Booter assets,
  6 GiB WprMetadata (`FRAMEBUFFER_BYTES = 0x1_8000_0000`);
- **small Booter staging WPR window**: `metadata::IMAGE_BYTES` is reduced from
  the real GSP image size `0x1bfadc8` to `0x200000` (2 MiB). The Booter staging
  WPR window then sits at `[FB-6MiB, FB-1MiB)` instead of
  `[FB-32MiB, FB-1MiB)`, clear of the Windows driver's ACR code landing. This
  is the fix for the NOFLR `Code 43` (see `../docs/FINDINGS.md`);
- a 5-write TU116 V67 payload is staged unchanged (no 40HX gate-template
  rewrite). `make_payload.py` builds it (display stage):
  - `DEBUGCTRL_PLM = 0xffffffff`, `FLOORSWEEP_PLM = 0xffffffff`
  - `SEC2 RESET_PLM (0x8403c4) = 0xff`
  - `WPR2_HI = 0`, `WPR2_LO = 0x1ffffe00`
  - write-only `0xD27` PRI cleanup -> `0x1CDD` mailbox0 publish -> `0x7EC6` exit
    (0xCBD skipped to fit the 5th write frame under the 64 KiB DMEM top);
- **EFI Gen3 stage (default ON, `\EFI\40HX\GEN3.CFG`)**: `make_payload.py --gen3`
  builds a 4-write payload (DEBUGCTRL_PLM, FLOORSWEEP_PLM, XVE_B_PLM,
  XP3G_PLM0; full D27 tail; SHA-256 `56e5addb…`, 64,000 bytes) that is also
  embedded (`assets::GEN3`). The same EFI binary is installed twice:
  `\EFI\30HX\BOOTX64.EFI` (stage 1) and `\EFI\30HX\DISPLAY.EFI` (stage 2).
  With `CMP40HX_EFI_GEN3_V1=1`, `BOOTX64.EFI` selects the 4-gate payload, runs
  the upstream Gen3 policy/TLS host stage (XVE/XP3G/XP_PL policy, GPU +
  root-port `LnkCtl2.TLS=3`), then triggers a root-port-only Link Control
  retrain (preserving the other LnkCtl bits, fresh edge, up to 3 attempts x
  1.5 s) and waits until **both** GPU and root port report speed Gen3 with
  Link Training=0 (`CMPUNLOCKER-FUSE: RESULT ... retrain=true/false`). It no
  longer requires DLLLA (LnkSta bit 13) because some firmware leaves it clear
  in EFI. Tested on 2027-01-02: both stages still logged `retrain=false` with
  `gpu_lsta=1101 port_lsta=5101` (link still Gen1 at EFI handoff), so on the
  H81 test box the EFI cannot train the link before the Windows driver/RM; the
  Windows task remains the actual trainer (Gen3 x16 after the task ran). It
  skips the display stage and the host handoff cleanup, then runs
  `flr::post_boot_flr`
  (`CMPUNLOCKER-FLR: POST_GEN3 Ok`), and chains to `\EFI\30HX\DISPLAY.EFI`
  (log `CMPUNLOCKER-GEN3STAGE: READY Full`, **not** `HANDOFF_READY`).
  `restore_gates` keeps the XVE_B_PLM / XP3G_PLM0 policy gates open across
  that FLR (DEBUGCTRL/FLOORSWEEP are closed).
  `DISPLAY.EFI` is recognised by its own load path and always runs the display
  stage (5-write payload, NOFLR display unlock, no FLR) and then Windows
  (`HANDOFF_READY`). With `GEN3.CFG=1`, the display stage's own Booter run
  resets the volatile Gen3 policy, so after its display unlock stage and
  while the XVE_B/XP3G gates left open by stage 1 are still open, it re-applies
  the Gen3 policy/TLS host stage (skipped if those gates are closed) before
  closing them and handing off; the 5-write cleanup payload (RESET_PLM + WPR2
  down + SEC2 reset) is still used in stage 2. `GEN3.CFG=0` or a missing file
  makes `BOOTX64.EFI` run the display stage directly (old single-EFI
  behaviour). The reference build (upstream `01f0bf6e` + this patch, including the
  30HX HDA audio step / debug logging) is 662,528 bytes, SHA-256
  `752afcf4d1fa61d2d5a5a94a849808ea9009677bbfc0cb95444dfd8ac4096401` (two
  64 KiB payloads embedded; a self-signed ESP copy adds the certificate blob
  and changes the hash).
- `app/src/fuse.rs::handoff_cleanup()` logs `HANDOFF_CLEANUP PRE/RESET/POST`
  and performs host SEC2 falcon reset + 64 KiB DMEM zeroing (possible because
  the payload opened `RESET_PLM`) and restores `MMU_LOCK`/canaries;
- `core/src/fuse/display.rs` keeps the TU116 `display::run_tu116` stage (clear
  display fuse shadows, wake PDISP, DispPLL/SW_SYS_CAP/UPHY/HPD/AUX/J5);
- the post-fuse PCIe FLR is disabled (`unlock.rs`, `flr.rs` kept for
  reference/logging) because the clean NOFLR handoff is the point;
  `core/src/fuse.rs` skips the Gen3 policy/TLS host stage (only the two
  display/fuse PLM gates are opened; Gen2-capable stock LCAP `0x00453d02` is
  kept, TLS untouched);
- **multi-VBIOS FWSEC**: `prepare_assets.py` checks `fwsec_40hx_prod.bin` only
  for the 0x9df0-byte size (the tested 90.16.58.00.21 blob hash is kept as a
  reference constant); the FWSEC is still extracted from the user's own 30HX
  VBIOS by `efi/extract_fwsec.py`;
- **silent boot by default**: `unlock.rs` disables the UEFI console text at
  entry (the full log still goes to the ESP log file). Add `--console` to the
  boot entry's load options if you want the text output for debugging;
- **optional TPC/SM core unlock (开核)**: policy file `\EFI\40HX\TPC.CFG`
  (`CMP30HX_TPC_UNLOCK_V1=1\n` = unlock non-defective, non-CP-disabled TPCs,
  24 SM on the 30HX; `=0\n` = skip the unlock and keep the stock fuse
  configuration; missing file = enabled, i.e. the EFI's own fallback). Load
  options `--tpc-unlock` / `--no-tpc-unlock` override the file. The installer
  always writes this file explicitly and its default is **OFF** (`=0`); pass
  `-TpcUnlock` / `--tpc` (or tick the GUI box) to opt in. The EFI logs
  `CMPUNLOCKER-TPC: POLICY file=... requested=...` and the usual
  `FUSE_SHADOWS ... tpc_unlk=N sms=M` line. Everything else (display unlock,
  video engines, Gen3 handling) is unchanged.
- **video engine fuse shadows**: the FULL fuse stage also clears
  `OPT_NVDEC_DISABLE` (0x21378), `OPT_NVENC_DISABLE` (0x21414) and
  `OPT_VIDEO_21274` (mirrors retail GTX 1660 SUPER: OPT 0/0, STATUS 6/2) on
  every run; there is no separate policy file for this.
- **optional HDA audio (experimental, default OFF)**: policy file `\EFI\40HX\AUDIO.CFG` (`CMP40HX_AUDIO_V1=1`). Uses upstream `01f0bf6e`'s merged HDA step (single write `0x8A15C=0x4000000F`, then assign the hidden function-1 BAR0 in a 1 MiB slot below the root-port non-prefetch window). The 30HX patch extends the HDA id check to TU116 `10DE:1AEB` (next to 40HX `10DE:10F9`), ignores the exposed hidden fn2/fn3 (xHCI / Type-C) during the resource preflight, and uses a direct parent-bridge lookup (the generic full-bus scan returned `Skipped` on H81). It runs only in the final display stage (not the Gen3 stage) and appends diagnostics to `\EFI\40HX\HDAEXP.TXT`. Verified on ASUS 30HX + MSI H81-E33: `EXPOSED_AND_ASSIGNED`, Windows HDA `10DE:1AEB` OK and endpoint `P2710R-PRO (NVIDIA High Definition Audio)` appears; actual audible playback and other motherboards are not confirmed.
- **optional Secure Boot self-sign (installer side, default OFF)**:
  `install_display.ps1 -SignEfi` signs the ESP copy with a LocalMachine\My
  code-signing cert `CN=CMP30HX-EFI-SelfSign` and exports
  `C:\ProgramData\cmp-display\CMP30HX-SB.cer` (append it to BIOS Authorized
  Signatures (db) yourself). The signed EFI differs in size/hash from the
  unsigned build (adds the certificate blob; the EFI source itself is unchanged).
- **optional 8 GiB ReBAR (default OFF)**: policy file `\EFI\40HX\REBAR.CFG`
  (`CMP40HX_REBAR_V1=1\n` enables, `=0\n` disables; missing/invalid = off) or
  load option `--experimental-rebar` (overridden by `norebar`). When enabled the
  existing upstream ReBAR stage runs after the fuse stage and before handoff
  (best-effort; logs `CMPUNLOCKER-REBAR: POLICY ...`, `BEGIN`, or `SKIPPED ...`
  / `FAILED ...`). The TU116 patch does not modify that ReBAR code; 8 GiB
  placement needs BIOS Above 4G Decoding and a free 8 GiB-aligned 64-bit MMIO
  span. Not verified to activate on the test board (H81M-E33; BAR1 stayed
  64 MiB with REBAR.CFG=0, and the 8 GiB path was not boot-tested here).

## 2. Prepare the binary inputs in `windows/tools/unlock40x/`

Upstream already contains `gsp_rm_boot_dbg.bin`, `bl_gsp_tu102.bin`, and
`fwsec_sb.h` matching the pinned hashes; replace the three files below.

### V67 payload (ours)

```powershell
python make_payload.py -o cmpunlocker\windows\tools\unlock40x\v67_payload.bin
```

Output: 64,000 bytes, SHA-256
`46d7e34c6a2ff5f496b6454a0fdc9118231e5860efe6784965d2da25674be267`.
`prepare_assets.py` refuses any other payload.

### TU116 FWSEC: from your own CMP 30HX VBIOS

Dump the VBIOS (e.g. `nvflash --save backup.rom`), then:

```powershell
python extract_fwsec.py backup.rom out
Copy-Item out\fwsec_50hx_prod.bin cmpunlocker\windows\tools\unlock40x\fwsec_40hx_prod.bin
```

On VBIOS `90.16.58.00.21` this FWSEC is 40,432 bytes, SHA-256
`f63a4c7bc41b197962b92855d871a1a1723ef37410582e5579504ed1df00727b`.

### TU116 Booter: from nv-uefi-unlocker

1. Download `nv-uefi-unlocker-v2.3.0-rc5.zip` from
   <https://github.com/physicsdolphin/nv-uefi-unlocker/releases/tag/v2.3.0-rc5>
   and run its `make-usbroot.ps1 -Family 16` to obtain
   `booter_load_tu11x.bin` (58,968 B).
2. Run:

```powershell
python extract_booter_from_btl1.py <path>\booter_load_tu11x.bin cmpunlocker\windows\tools\unlock40x
```

This writes `booter_ucode_prod.bin` (58,880 B, SHA-256
`be0e00ca9379023438ad6466d9d9f38b2c97f694d54d154553e46479edc96af0`). The
`prepare_assets.py` in the patch applies the 16-byte `SIG_PROD`
(`b0884011fcd42d94a9817d5974f20c21`) at offset `0x8600`.

## 3. Build

```powershell
cd cmpunlocker\windows\efi-rust
$env:PYTHON = "python"
rustup toolchain install stable-x86_64-pc-windows-gnu --profile minimal --target x86_64-unknown-uefi
cargo +stable-x86_64-pc-windows-gnu fetch --locked --target x86_64-unknown-uefi
cargo +stable-x86_64-pc-windows-gnu build --locked --offline --release --target x86_64-unknown-uefi `
  -p cmp40-efi --features unlock --bin cmp40-unlock-full
```

Output: `target\x86_64-unknown-uefi\release\cmp40-unlock-full.efi` (reference
build: 662,528 bytes, SHA-256
`752afcf4d1fa61d2d5a5a94a849808ea9009677bbfc0cb95444dfd8ac4096401`;
the v1.0.7 single-stage build was 545,792 bytes / `F3132B44...`; the PE header
timestamp/build-id bytes differ slightly between rebuilds, so the hash may
differ while the code is identical).

Patch: `efi/cmpunlocker-30hx-display.patch` (88,322 bytes, sha256
`52d05be8ec3495a8462a4dfe83fe78e4bb5aa1841cc8f7fd1d60e3c7924b126e`) applied on
a clean `01f0bf6e` checkout via `git apply`, with the three binary inputs from
section 2 and the build above. The earlier non-optional build was 544,256 bytes
(`15E8AC36…`); the current patch adds the `\EFI\40HX\TPC.CFG` core-unlock
policy and accepts `fwsec_40hx_prod.bin` by size (0x9df0) instead of a single
pinned SHA-256, so a different 30HX VBIOS may supply its own TU116 FWSEC.
`make_payload.py` reproduces the pinned payload `46d7e34c…` and
`vbios/build_30hx_display_vbios.py` produces `585ecb87…` by default (full
TU116 tables: display tables + DP `before_lt` + PROG/P-State, matching a retail
ASUS GTX 1660 Super; tested stable in a short 2560×1440@179 Hz run) from the
90.16.58.00.21 stock Option ROM. `--display-only` produces the conservative
`8e958d28…` (display tables only). The builder is structure-driven and also
accepts other 30HX VBIOS with the same layout (not individually tested); do
not mix the retail GTX 1660 Ti P-State[6] (7-byte difference) — it caused
Code 43 on the 30HX.

## 4. Expected log sequence (ESP `\EFI\40HX\LOGS\L*.LOG`)

Default (`GEN3.CFG=1`) produces two logs per boot:

Stage 1 (Gen3, `BOOTX64.EFI`):
1. `CMPUNLOCKER: BEGIN Full; FLR=gen3-stage(post-flr)`
2. `CMPUNLOCKER-FUSE: FULL=true GEN3STAGE=true`
3. `FUSE_PAYLOAD custom_tu116_four_gate=true gates=4` + `TRANSACTION Ready`
4. `FUSE_SHADOWS ... tpc_unlk=N sms=M` + `FUSE_GATE ... XVE_B_PLM ... XP3G_PLM0 ... status=Unchanged`
5. `CMPUNLOCKER-FUSE: RESULT Ok(()) LCAP=00453d03 ... gpu_tls=true port_tls=true retrain=<true|false>`
6. `CMPUNLOCKER-FLR: POST_GEN3 Ok (gen3 stage)`
7. `CMPUNLOCKER-GEN3STAGE: READY Full (chaining to DISPLAY.EFI)` (no `HANDOFF_READY`)

Stage 2 (display, `DISPLAY.EFI`):

1. `CMPUNLOCKER: BEGIN Full; FLR=off(plmclean-test)`
2. `CMPUNLOCKER-FUSE: FULL=true` + `TRANSACTION Ready`
3. `FUSE_GATE ... XVE_B_PLM before=ffffffff ...` (left open by stage 1)
4. `FUSE_DISPLAY ran=true ...` + `CMPUNLOCKER-FUSE: RESULT Ok(()) LCAP=00453d03 ... gpu_tls=true port_tls=true retrain=<true|false>` (Gen3 policy/TLS re-applied)
5. `FUSE_DISPLAY_V2 READY devid=2189 sms=24 swap=false`
6. `HANDOFF_CLEANUP PRE/RESET/POST ...` (5-write cleanup)
7. `CMPUNLOCKER: HANDOFF_READY Full` -> chainloads Windows Boot Manager.

With `GEN3.CFG=0` (old single-EFI behaviour) only the display-stage log is written
(`CMPUNLOCKER-FUSE: RESULT ... gpu_tls=false port_tls=false`). In both modes
Windows starts in the same boot with the GPU OK (see `../scripts/README.md` for
the boot persistence task).

Then Windows starts in the same boot with the GPU OK (see
`../scripts/README.md` for the boot persistence task).
