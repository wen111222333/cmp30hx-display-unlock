# Third-party notices / 第三方来源

This is an experimental community project, not an NVIDIA or ASUS product.
It builds on work released by others; their licenses remain in force.

## Cyridd/cmpunlocker (MIT)

- <https://github.com/Cyridd/cmpunlocker> — base for
  `efi/cmpunlocker-30hx-display.patch` (upstream commit
  `dcdf63d9bce3000fe796f1b6d14155a44da5049d`).
- The patch is a modified/derived work (TU116 adaptation, NOFLR handoff,
  small staging WPR, 5-write payload support, display stage); the original MIT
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

## Calibration data

- `vbios/build_30hx_display_vbios.py` embeds small display calibration
  constants (DP LEVELS table, PROG clock values, P-State[0/3/6] records)
  derived from a retail ASUS GTX 1660 SUPER TU116 VBIOS (90.16.42.00.60) and
  the 40HX display-unlock research. No ROM image is included.
