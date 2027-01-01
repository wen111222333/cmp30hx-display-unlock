# Software display VBIOS override (CMP 30HX, TU116 — ASUS / Colorful and other brands)

The stock CMP 30HX mining Option ROM has its display tables gutted (DCB /
connector count 0, placeholder display tables), so Windows exposes no usable
display outputs. This script patches **your own** stock VBIOS dump into a
327,168-byte Option ROM image that you load through the NVIDIA driver's
`vbios` registry override. **Nothing is flashed to SPI; no fuses are touched.**

The patcher is **structure-driven**: it parses the BIT token table and locates
the tables by signatures/anchors, so a different 30HX VBIOS with the same
TU116 table layout (e.g. ASUS `90.16.58.00.2E`, Colorful 30HX and other brands)
is expected to be adapted automatically. Two samples are verified byte-for-byte:
ASUS `90.16.58.00.21` (reference, hardware-tested) and **Colorful 30HX
`90.16.58.00.27`** (full 1,047,040 B GPU-Z dump) - the Colorful sample hits the
same anchors, gets the same 77 edits with no warnings, and its output hash
matches the override built on the Colorful card itself; DP output on that card
has not been confirmed yet (no monitor/EDID was attached). Other brands are
**not individually tested yet**. Tolerant fallbacks cover non-reference GPIO HPD
skeleton bytes and non-zero placeholder BIT pointers (with warnings); when an
anchor is missing, run `--diagnose` (read-only) and send the output with the
`.rom` to add an adapter.

## Usage

```powershell
python build_30hx_display_vbios.py 30hx-stock-90.16.58.00.21.rom
# or pass the 327,168-byte Option ROM copy, a 1 MiB raw flash-window dump,
# or an already-patched override
python build_30hx_display_vbios.py stock-option-rom.bin -o out.rom
# validate only (patch in memory, no file written)
python build_30hx_display_vbios.py some-30hx.rom --check
# read-only structural diagnosis (anchors / GPIO / PADCTL / build result) for other brands
python build_30hx_display_vbios.py colorful-30hx.rom --diagnose
# conservative fallback: display tables only (ASUS 90.16.58.00.21 reference output 8e958d28...)
python build_30hx_display_vbios.py 30hx-stock-90.16.58.00.21.rom --display-only -o display-only.rom
# default: full TU116 override (display tables + DP before_lt + PROG/P-State, matches retail GTX 1660 Super;
# ASUS 90.16.58.00.21 reference output 585ecb87...)
python build_30hx_display_vbios.py 30hx-stock-90.16.58.00.21.rom -o full.rom
# legacy flags --with-40hx-clocks / --with-40hx-dp-script are still accepted (parts are ON by default);
# --no-40hx-clocks / --no-40hx-dp-script omit individual parts
```

### Other brands (Colorful 30HX, etc.)

- The installer captures the card's own VBIOS automatically (`VbiosGrab` in
  Windows, UEFI dumper fallback) and runs this script on it; no ASUS ROM is
  needed. Nothing is flashed.
- **Colorful 30HX (TU116, `10de:2189`, VBIOS `90.16.58.00.27`) is verified on
  its stock dump**: same anchors (`bit=0x1b0`, TMDS `0x5225`, DISPLAY `0x4f29`,
  DP `0x680d`, DCB `0x53a2`, Connector `0x55bb`), 77 edits, 0 warnings, and the
  output matches the override built on the card. That machine had no monitor /
  EDID attached when the dump was taken (`Display Attached=No`), so DP output
  on Colorful still needs to be confirmed with a display.
- Other 30HX VBIOS versions use the same structure-driven anchors
  (DCB/Connector placeholder, TMDS/DISPLAY adjacency, DP magic, GPIO HPD sniff,
  PADCTL pattern, PCIR/`VN` checksum segments). If the installer stops with
  `needs a dedicated adapter`, run
  `python vbios\build_30hx_display_vbios.py <stock.rom> --diagnose`
  and send the output (plus the `.rom` if possible) — a small adapter can then
  be added.

Reference SHA-256 values for the two verified samples (no stock ROM is shipped
in this repo; hashes only):

| object | ASUS `90.16.58.00.21` | Colorful `90.16.58.00.27` |
|---|---|---|
| stock full VBIOS dump (1,047,040 B) | `ce9975efa96faf21db4b6f4efb5f2211267b933658424918f7d74b6730bdf000` | `76ae2115b36e72596f913100fe614049c9dd1bd13ed069f7fa9f1f62caf9f9be` |
| stock Option ROM copy (327,168 B) | `107fab88d5c6f51a345bf0fe9ce7b3941631b43ed4ef80b7a7c5ba3e4b3a6d46` | `082e0ae1a95fc706467e09d0d00f37c0aac58c469a3e2e5ba90e19cf22893ff6` |
| **output override (327,168 B, default full TU116)** | `585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd` | full output adapted to the same layout (hash not pinned; Colorful dump not shipped) |
| output override (display-only `--display-only`) | `8e958d2811f50475cd7367ae88bfbb011adee645e18ecb42e442a58f49be27ee` | `de1ef5e71312a9bd8136e238652e3418c206a742733330ad10bf2e57e9e3a040` |

The output hash is reported and checked against the known samples, but not
pinned to one card: another 30HX VBIOS gets the same edits and its own output
hash. If an anchor is missing the script stops with an explicit message instead
of writing a broken image.

## What it patches

Default full TU116 override (reference output `585ecb87…` for ASUS 90.16.58.00.21):

- `BIT` token data pointers for the TMDS (`0x54`), DISPLAY (`0x55`), and DP
  (`0x64`) tables (anchored to the located tables, e.g. `0x5225`, `0x4F29`,
  `0x680D` on 90.16.58.00.21);
- GPIO v4.1 HPD entries for GPIO14/17/18/27;
- DCB 4.1 count + four entries (DP on IFP_D / TMDS on IFP_C / DP on IFP_E /
  TMDS on IFP_A) and Connector count + four entries;
- TMDS `BIT 'U'` SOR_PLL / PADCTL calibration (21 byte patches) and ENT
  PADCTL TX_PU entries `0x30/0x40/0x50 -> 0x20`;
- DP `BIT 'd'` header[11] `0x19 -> 0x28` and the calibrated 120-byte
  `LEVELS` (drive settings) table;
- the three DP `BIT 'd'` `before_lt` SOR_PLL script patches (`DP_PLL_CTL`
  0x5D30, `SOR_PLL0` 0x5D3D, `SOR_PLL4` 0x5D4F on the reference layout);
- the 11 PROG clock entries and the full P-State[0/3/6] records;
- sum8 checksum blocks of every modified ROM segment (segments discovered
  from the PCIR images and the 0x200-aligned `VN` section headers).

The display-tables-only fallback (`--display-only`, reference output
`8e958d28…` for ASUS 90.16.58.00.21) applies only the first five groups above.
The legacy positive flags `--with-40hx-clocks` / `--with-40hx-dp-script` are
still accepted (both parts are ON by default); `--no-40hx-clocks` /
`--no-40hx-dp-script` omit individual parts.

### Retail TU116 cross-check (2027-01-02)

The 30HX mining Option ROM is gutted in the same places as the 40HX mining
ROM: its DP `before_lt` PLL scripts, `LEVELS` table and PROG/P-State are
placeholders/locked values. Cross-checking retail TU116 cards:

- **ASUS GTX 1660 Super** (TechPowerUp #224712; full dump SHA-256
  `42ff9744…`, Option ROM `58154995…`): DP `before_lt` values, `LEVELS`,
  PADCTL, PROG and **P-State[0/3/6] are all identical to the full override
  `585ecb87…`** (including P-State[6] `…591b595bd606…`).
- **ASUS GTX 1660 Ti** (TechPowerUp #216941; full dump SHA-256 `b60987d8…`,
  Option ROM `407c8d5f…`): DP/clock tables match except **P-State[6] differs
  in 7 bytes** (`…71177157dc05…`). Applying that 1660 Ti record to the 30HX
  caused **Code 43** (device Error, `nvlddmkm` event 14) in testing — do not
  mix 1660 Ti P-State[6] into the 30HX override.

On the test 30HX, `585ecb87…` was stable in a short test at 2560×1440 @
179 Hz (no TDR/display errors; earlier occasional 120/144 Hz black flashes did
not reproduce; single-card short test). `585ecb87…` is now the **default**
build output; `--display-only` keeps `8e958d28…` as a conservative fallback.

## Deliberately NOT patched

- The clock-curve entries at `0x75B5` / `0x75D6` (HUBCLK / DISPCLK) stay stock
  in both modes: changing them made `nvlddmkm 621.72` reject the adapter with
  Code 43.
- The stock Option ROM's other (non-display) contents are unchanged.

## Notes / limitations

- Verified on hardware (end-to-end display output): ASUS CMP 30HX (RainCandy,
  `10de:2189`) with 90.16.58.00.21, driver 621.72, DP output (J1) on a P2710R-PRO:
  2560x1440 at 60/75/100/144 Hz worked with the display-tables-only override
  (short-term, single card/monitor); later testing of the full override
  `585ecb87…` at 2560×1440 @ 179 Hz was also basically flicker-free with no
  TDR in a short session. Earlier display-tables-only tests at 165/180 Hz
  flickered, likely because they approach/exceed the DP 1.2 HBR2 effective
  bandwidth margin (single-card/cable observation).
- DVI/J5 TMDS tables are patched too but were not physically tested.
- The override is installed as a `REG_BINARY` value named `vbios` under the
  GPU class key (`HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\<NNNN>`).
- This is not an ASUS or NVIDIA product; use at your own risk.
