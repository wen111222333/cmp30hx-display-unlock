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
git checkout dcdf63d9bce3000fe796f1b6d14155a44da5049d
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
  rewrite). `make_payload.py` builds it:
  - `DEBUGCTRL_PLM = 0xffffffff`, `FLOORSWEEP_PLM = 0xffffffff`
  - `SEC2 RESET_PLM (0x8403c4) = 0xff`
  - `WPR2_HI = 0`, `WPR2_LO = 0x1ffffe00`
  - write-only `0xD27` PRI cleanup -> `0x1CDD` mailbox0 publish -> `0x7EC6` exit
    (0xCBD skipped to fit the 5th write frame under the 64 KiB DMEM top);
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

Output: `target\x86_64-unknown-uefi\release\cmp40-unlock-full.efi` (tested
build: 545,792 bytes, SHA-256
`F3132B44F8EB1B9431870FCFE8F8E04CDDE00BF53CCF3F1F91F5C76E775925D3`;
the PE header timestamp/build-id bytes differ slightly between rebuilds, so
the hash may differ while the code is identical).

Patch: `efi/cmpunlocker-30hx-display.patch` (67,142 bytes, sha256
`E309A9DB0090C2BB1242790C4F0C59AE284760127C9DD76C331184889E969FF3`) applied on
a clean `dcdf63d` checkout via `git apply`, with the three binary inputs from
section 2 and the build above. The earlier non-optional build was 544,256 bytes
(`15E8AC36…`); the current patch adds the `\EFI\40HX\TPC.CFG` core-unlock
policy and accepts `fwsec_40hx_prod.bin` by size (0x9df0) instead of a single
pinned SHA-256, so a different 30HX VBIOS may supply its own TU116 FWSEC.
`make_payload.py` reproduces the pinned payload `46d7e34c…` and
`vbios/build_30hx_display_vbios.py` produces `8e958d28…` (display tables
only) from the 90.16.58.00.21 stock Option ROM; earlier builds also patched
the DP before_lt script / PROG / P-State clock entries (`585ecb87…`), which
appeared to make 120/144 Hz flicker (single-card A/B, not isolated, possibly
not rigorously tested). The builder is structure-driven and also accepts
other 30HX VBIOS with the same layout (not individually tested).

## 4. Expected log sequence (ESP `\EFI\40HX\LOGS\L*.LOG`)

1. `CMPUNLOCKER: BEGIN Full; FLR=off(plmclean-test)`
2. `CMPUNLOCKER: TRANSACTION Ready ...` (FWSEC + TU116 Booter + payload)
3. `HANDOFF_CLEANUP PRE ... SEC2_EXCI=00900100 SEC2_MBOX1=00000001 SEC2_RPLM=000000ff`
4. `HANDOFF_CLEANUP RESET ... exci=00000000 mbox0=00000000 mbox1=00000000 bootvec=00000000`
5. `HANDOFF_CLEANUP POST ... WPR2=1ffffe00/00000000 SEC2_EXCI=00000000 ...`
6. `FUSE_DISPLAY_V2 READY devid=2189 sms=24 swap=false`
7. `CMPUNLOCKER-FUSE: RESULT Ok(()) LCAP=00453d02 ... gpu_tls=false port_tls=false`
8. `CMPUNLOCKER: HANDOFF_READY Full` -> chainloads Windows Boot Manager.

Then Windows starts in the same boot with the GPU OK (see
`../scripts/README.md` for the boot persistence task).
