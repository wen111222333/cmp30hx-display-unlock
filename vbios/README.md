# Software display VBIOS override (CMP 30HX, TU116)

The stock CMP 30HX mining Option ROM has its display tables gutted (DCB /
connector count 0, placeholder display tables), so Windows exposes no usable
display outputs. This script patches **your own** stock VBIOS dump into a
327,168-byte Option ROM image that you load through the NVIDIA driver's
`vbios` registry override. **Nothing is flashed to SPI; no fuses are touched.**

The patcher is **structure-driven**: it parses the BIT token table and locates
the tables by signatures/anchors, so a different 30HX VBIOS with the same
TU116 table layout (e.g. `90.16.58.00.2E`) is expected to be adapted
automatically (not individually tested); the 90.16.58.00.21 reference dump is
tested byte-for-byte.

## Usage

```powershell
python build_30hx_display_vbios.py 30hx-stock-90.16.58.00.21.rom
# or pass the 327,168-byte Option ROM copy, a 1 MiB raw flash-window dump,
# or an already-patched override
python build_30hx_display_vbios.py stock-option-rom.bin -o out.rom
# validate only (patch in memory, no file written)
python build_30hx_display_vbios.py some-30hx.rom --check
```

Reference SHA-256 values for VBIOS `90.16.58.00.21`:

| object | SHA-256 |
|---|---|
| stock full VBIOS dump (1,047,040 B) | `ce9975efa96faf21db4b6f4efb5f2211267b933658424918f7d74b6730bdf000` |
| stock Option ROM copy (327,168 B) | `107fab88d5c6f51a345bf0fe9ce7b3941631b43ed4ef80b7a7c5ba3e4b3a6d46` |
| **output override (327,168 B)** | `8e958d2811f50475cd7367ae88bfbb011adee645e18ecb42e442a58f49be27ee` |

The output hash is reported but not pinned: another 30HX VBIOS is expected to
get the same edits and its own output hash. If an anchor is missing the script stops with
an explicit message instead of writing a broken image.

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

- Verified on hardware: ASUS CMP 30HX (RainCandy, `10de:2189`) with
  90.16.58.00.21, driver 621.72, DP output (J1) on a P2710R-PRO:
  2560x1440 at 60/75/100/144 Hz worked (short-term, single card/monitor; 144 Hz
  is close to the limit and may flicker over long runs); 165/180 Hz flickered,
  likely because they consume ~92%/98% of the DP 1.2 HBR2 effective bandwidth
  (17.28 Gbps), i.e. above the practical link margin of this monitor/cable.
- DVI/J5 TMDS tables are patched too but were not physically tested.
- The override is installed as a `REG_BINARY` value named `vbios` under the
  GPU class key (`HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\<NNNN>`).
- This is not an ASUS or NVIDIA product; use at your own risk.
