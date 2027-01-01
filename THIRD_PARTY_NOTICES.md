# Third-party notices / 第三方来源

This is an experimental community project, not an NVIDIA or ASUS product.
It builds on work released by others; their licenses remain in force.

## Cyridd/cmpunlocker (MIT)

- <https://github.com/Cyridd/cmpunlocker> — base for
  `efi/cmpunlocker-30hx-display.patch` (upstream commit
  `01f0bf6e396969d30d3d5914928b518278e48b2a`, 2027-01-01).
- The patch is a modified/derived work (TU116 adaptation, NOFLR handoff,
  small staging WPR, 5-write payload support, display stage, and 30HX
  adaptations of the upstream opt-in HDA audio step: HDA id `10DE:1AEB`,
  direct parent-bridge lookup, ignore exposed hidden fn2/fn3 during resource
  preflight, diagnostics); the original MIT
  notice is preserved in `licenses/cmpunlocker-MIT.txt`.

## cat3399/cmp40hx-display-unlock (MIT)

- <https://github.com/cat3399/cmp40hx-display-unlock> — display-unlock
  research (fuse-shadow display stage design, registry display profile
  findings such as `RMDisableOptimalPowerForPadlinkPll`,
  `RMI2cValidatedPortMask`, `RMI2cRevalidateDdcPortWAR`), and
  `scripts/uefi_boot_helper.py` (copied).
- License copy: `licenses/cat3399-MIT.txt`.

## physicsdolphin/nv-uefi-unlocker (GPL-2.0)

- <https://github.com/physicsdolphin/nv-uefi-unlocker> — used as an external
  tool/reference: `falcgen` V67 payload grammar (`four-d27`), TU116 booter
  assets (`make-usbroot.ps1 -Family 16`), and the TU116 display sequence
  reference. No nv-uefi-unlocker source code is vendored here; the top-level
  project license is GPL-2.0 to be compatible.
- License copy: `licenses/nv-uefi-unlocker-GPL-2.0.txt` / `LICENSE`.

## chenxluo/tu102-22g-uefi-unlock (MIT)

- <https://github.com/chenxluo/tu102-22g-uefi-unlock> — `efi/extract_fwsec.py`
  (copied) for locating/extracting the FWSEC FALCON app from a VBIOS.
- License copy: `licenses/chenxluo-MIT.txt`.

## Previous project: pw066750-dotcom/cmp30hx-tu116-unlock

- The earlier CMP 30HX TU116 unlock repository supplied the initial TU116 EFI
  adaptation, asset extraction scripts and boot persistence design that this
  work continues.

## tools/gen3set/Gen3Set.cs

- Original code of this repository (the PCIe Gen3 boot task). The RM escape
  wire protocol it implements (`\\.\NvAdminDevice` IOCTLs, NVOS inline
  packets, `NV2080_CTRL_CMD_BUS_SET_PCIE_SPEED`) was informed by the
  `windows/tools/40hxcore` Go implementation in Cyridd/cmpunlocker (MIT, see
  `licenses/cmpunlocker-MIT.txt`). It replaces the boot task of the older
  third-party "CMP30HX Unlocker v1.1" package, which is not redistributed
  here.

## efi/vbiosdump (CMP30HX VBIOSDUMP.EFI)

- Original code of this repository (GPL-2.0): a small Rust UEFI application
  built with the `uefi` crate (uefi-rs, MIT OR Apache-2.0) that captures the
  card's VBIOS from the GPU flash window at BAR0 + `0x300000`.
- The register offset `NV_PROM_DATA(i) = 0x00300000 + i` and the flash-read
  approach follow NVIDIA's open-gpu-kernel-modules
  (`src/nvidia/src/kernel/gpu/vbios/arch/turing/kern_vbios_tu102.c` and
  `src/common/inc/swref/published/turing/tu102/dev_ext_devices.h`, MIT OR
  GPL-2.0). No NVIDIA code or firmware binary is included; only the documented
  register offset is used.

## tools/vbiosgrab/inpoutx64.sys (InpOut32 / InpOutx64, MIT)

- `tools/vbiosgrab/inpoutx64.sys` is the unmodified signed 64-bit driver
  from InpOut32 v1.5.0.1 by Phil Gibbons / Highresolution Enterprises
  (https://www.highrez.co.uk/downloads/inpout32/), distributed under the MIT
  license; the license text is in `licenses/inpout32-MIT.txt`.
- It is used only as a temporary kernel service (`Cmp30hxVbiosGrab`) that maps
  a physical address range so that `tools/vbiosgrab/VbiosGrab.cs` (original
  code of this repository) can read the GPU's flash window. The service is
  stopped and deleted after the read.

## Calibration data

- `vbios/build_30hx_display_vbios.py` embeds small display calibration
  constants (DP LEVELS table, PROG clock values, P-State[0/3/6] records)
  derived from a retail ASUS GTX 1660 SUPER TU116 VBIOS (90.16.42.00.60) and
  the 40HX display-unlock research. No ROM image is included.
