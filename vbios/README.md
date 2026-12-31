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
| **output override (327,168 B)** | `8e958d2811f50475cd7367ae88bfbb011adee645e18ecb42e442a58f49be27ee` | `de1ef5e71312a9bd8136e238652e3418c206a742733330ad10bf2e57e9e3a040` |

The output hash is reported and checked against the known samples, but not
pinned to one card: another 30HX VBIOS gets the same edits and its own output
hash. If an anchor is missing the script stops with an explicit message instead
of writing a broken image.

## What it patches (display tables only)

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
- sum8 checksum blocks of every modified ROM segment (segments discovered
  from the PCIR images and the 0x200-aligned `VN` section headers).

## Deliberately NOT patched

- **DP before_lt SOR_PLL script, PROG clock entries and P-State[0/3/6]
  records are left at their stock values.** Earlier builds (output
  `585ecb87…`) also rewrote these display-clock entries; on the test 30HX
  that appeared to make 2560x1440 at 120/144 Hz flicker (periodic black
  flashes, no TDR), while reverting them gave no flicker at 60/75/100/144 Hz
  (8 bpc) in short testing. This is a single-card A/B observation: the
  individual entries were not isolated and it may not have been rigorously
  tested.
- The clock-curve entries at `0x75B5` / `0x75D6` (HUBCLK / DISPCLK) stay stock
  too: changing them made `nvlddmkm 621.72` reject the adapter with Code 43.
- The stock Option ROM's other (non-display) contents are unchanged.

## Notes / limitations

- Verified on hardware (end-to-end display output): ASUS CMP 30HX (RainCandy,
  `10de:2189`) with 90.16.58.00.21, driver 621.72, DP output (J1) on a P2710R-PRO:
  2560x1440 at 60/75/100/144 Hz worked (short-term, single card/monitor; 144 Hz
  is close to the limit and may flicker over long runs); 165/180 Hz flickered,
  likely because they consume ~92%/98% of the DP 1.2 HBR2 effective bandwidth
  (17.28 Gbps), i.e. above the practical link margin of this monitor/cable.
- DVI/J5 TMDS tables are patched too but were not physically tested.
- The override is installed as a `REG_BINARY` value named `vbios` under the
  GPU class key (`HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\<NNNN>`).
- This is not an ASUS or NVIDIA product; use at your own risk.
