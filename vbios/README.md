# Software display VBIOS override (ASUS CMP 30HX, 90.16.58.00.21)

The stock CMP 30HX Option ROM has its display tables gutted (DCB/connector
count 0, placeholder display/clock scripts), so Windows exposes no usable
display outputs. This script patches **your own** stock VBIOS dump into a
327,168-byte Option ROM image that you load through the NVIDIA driver's
`vbios` registry override. **Nothing is flashed to SPI; no fuses are touched.**

## Usage

```powershell
python build_30hx_display_vbios.py 30hx-stock-90.16.58.00.21.rom
# or pass the 327,168-byte Option ROM copy extracted at 0x28600
python build_30hx_display_vbios.py stock-option-rom.bin -o out.rom
```

Pinned SHA-256 values:

| object | SHA-256 |
|---|---|
| stock full VBIOS dump (1,047,040 B) | `ce9975efa96faf21db4b6f4efb5f2211267b933658424918f7d74b6730bdf000` |
| stock Option ROM copy (327,168 B) | `107fab88d5c6f51a345bf0fe9ce7b3941631b43ed4ef80b7a7c5ba3e4b3a6d46` |
| **output override (327,168 B)** | `585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd` |

The script refuses mismatched input/output hashes.

## What it patches

- `BIT` token data pointers for the TMDS (`0x54`), DISPLAY (`0x55`), and DP
  (`0x64`) tables (to the existing tables at `0x5225`, `0x4F29`, `0x680D`);
- GPIO v4.1 HPD entries for GPIO14/17/18/27;
- DCB 4.1 count + four entries (DP on IFP_D / TMDS on IFP_C / DP on IFP_E /
  TMDS on IFP_A) and Connector count + four entries;
- TMDS `BIT 'U'` SOR_PLL / PADCTL calibration (21 byte patches) and 25 ENT
  PADCTL TX_PU entries `0x30/0x40/0x50 -> 0x20`;
- DP `BIT 'd'` header[11] `0x19 -> 0x28`, calibrated 120-byte `LEVELS` table,
  CNT/SOR_PLL0/4 before_lt scripts;
- PROG clock entries (11 entries) and full P-State[0/3/6] 65-byte records,
  using calibration constants taken from a retail ASUS GTX 1660 SUPER TU116
  VBIOS (90.16.42.00.60);
- the **real** checksum blocks of this ROM layout:
  - `[0x00000, 0x0F200)` (Option ROM `PCIR.ImageLength = 0x79`) -> byte `0xF1FF`
  - `[0x20200, 0x2B800)` (PROG / clock table block) -> byte `0x2B7FF`
  - `[0x2B800, 0x4E000)` (P-State block) -> byte `0x4DFFF`

## Deliberately NOT patched

The two clock-curve entries at `0x75B5` (HUBCLK) and `0x75D6` (DISPCLK) are
left at their stock values. Replacing them with either the GTX 1660 SUPER
values or the 40HX V19-style values made `nvlddmkm 621.72` reject the adapter
with Code 43 on the test 30HX, even with the PState/PROG patches in place.
With stock curves + patched PState/PROG the driver initialises and drives the
DP output. See `../docs/FINDINGS.md`.

## Notes / limitations

- The stock Option ROM's other (non-display) contents are unchanged.
- The override is installed as a `REG_BINARY` value named `vbios` under the
  GPU class key (`HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\<NNNN>`).
- DP (J1) was verified on hardware (P2710R-PRO 2560x1440@120 Hz). The DVI/J5
  TMDS tables are patched too but were not physically tested.
- This is not an ASUS or NVIDIA product; use at your own risk.
