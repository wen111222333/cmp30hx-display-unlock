#!/usr/bin/env python3
"""Build the software-only display VBIOS override for ASUS CMP 30HX (TU116).

Input : your own stock ASUS CMP 30HX VBIOS dump (VBIOS 90.16.58.00.21,
        1,047,040-byte full dump, its 327,168-byte Option ROM copy, or the
        1 MiB raw flash-window dump written by CMP30HX VBIOSDUMP.EFI).
Output: 327,168-byte Option ROM override for the Windows driver `vbios`
        registry value.  Nothing here is written to SPI flash.

Verified output SHA-256:
    585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd

The patch restores the display tables that the mining VBIOS gutted:
  * BIT token display-table pointers (TMDS / DISPLAY / DP)
  * GPIO v4.1 HPD entries for GPIO14/17/18/27
  * DCB 4.1 and Connector tables (J1 native DP + J5 HDMI/TMDS)
  * TMDS (BIT 'U') SOR_PLL / PADCTL / IED and DP (BIT 'd') scripts / LEVELS
  * PROG clock entries and P-State[0/3/6] records
  * the three zero-sum block checksums this ROM layout actually uses
    ([0,0xF200) -> 0xF1FF, [0x20200,0x2B800) -> 0x2B7FF,
     [0x2B800,0x4E000) -> 0x4DFFF)

The two clock-curve entries at 0x75B5/0x75D6 are intentionally left stock:
changing them made nvlddmkm 621.72 reject the adapter (Code 43) on the test
30HX even with the PState/PROG patches; the stock curves + patched PState work.
"""
import argparse
import hashlib
import struct
import sys
from pathlib import Path

ROM_OFF = 0x28600
ROM_LEN = 0x4FE00
FULL_DUMP_LEN = 0xFFA00
STOCK_ROM_SHA = "107fab88d5c6f51a345bf0fe9ce7b3941631b43ed4ef80b7a7c5ba3e4b3a6d46"
STOCK_FULL_SHA = "ce9975efa96faf21db4b6f4efb5f2211267b933658424918f7d74b6730bdf000"
FINAL_SHA = "585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd"

# Calibration constants taken from a retail ASUS GTX 1660 SUPER TU116 VBIOS
# (90.16.42.00.60) for the tables the mining VBIOS gutted.
DP_LEVELS = bytes.fromhex(
    "1501021b0b032116042b29061e0103230e042d1e062801043013063501061400021909031f13042924061d0003"
    "220c042919062600042d10063300060b00020f0603130e041818040e0002120703160f041200031609041700040f"
    "0022170a331e0f44271266170033210944270e661f0144270866270066"
)
PROG_VALUES = [
    bytes.fromhex("129300"), bytes.fromhex("124401"), bytes.fromhex("129501"),
    bytes.fromhex("121c02"), bytes.fromhex("128802"), bytes.fromhex("122a03"),
    bytes.fromhex("020100"), bytes.fromhex("020200"), bytes.fromhex("020300"),
    bytes.fromhex("020300"), bytes.fromhex("020300"),
]
PSTATE_RECORDS = {
    0: bytes.fromhex(
        "07000000ff85022c41a10058021c029600950195416500760249829d00930093c024002b021c4292001c02"
        "1c02870038042a030e010100014000001c021cc28a00"
    ),
    3: bytes.fromhex(
        "0c080302ff85022c010d0257035783f60189138953e204570357c310021c029581ca002b021c82e7011c02"
        "1c02870038042a834c01030003c00000c1021c825101"
    ),
    6: bytes.fromhex(
        "0f0c0402ff85022c010d0257035783f601591b595bd606570357c310021c029581ca002b021c82e7011c02"
        "1c02870038042a834c01030003c00000c1021c825101"
    ),
}


def load_stock_rom(path: Path) -> bytes:
    data = path.read_bytes()
    if len(data) == FULL_DUMP_LEN:
        if hashlib.sha256(data).hexdigest() != STOCK_FULL_SHA:
            raise SystemExit("full VBIOS dump SHA-256 is not the pinned 90.16.58.00.21 dump")
        rom = data[ROM_OFF:ROM_OFF + ROM_LEN]
        if rom != data[0xA1600:0xA1600 + ROM_LEN]:
            raise SystemExit("the two Option ROM copies in the dump differ")
    elif len(data) == ROM_LEN:
        rom = data
    elif len(data) > ROM_LEN and hashlib.sha256(data[:ROM_LEN]).hexdigest() == STOCK_ROM_SHA:
        # Raw dump straight from the GPU flash window (CMP30HX VBIOSDUMP.EFI
        # writes 1 MiB starting with the 0x55AA Option ROM at offset 0).
        rom = data[:ROM_LEN]
    else:
        raise SystemExit(f"expected {FULL_DUMP_LEN}, {ROM_LEN} or a raw flash-window dump >= {ROM_LEN} bytes, got {len(data)}")
    if hashlib.sha256(rom).hexdigest() != STOCK_ROM_SHA:
        raise SystemExit("stock Option ROM SHA-256 is not the pinned ASUS CMP 30HX 90.16.58.00.21 ROM")
    return rom


def put(raw: bytearray, off: int, old_hex: str, new_hex: str, label: str) -> None:
    old = bytes.fromhex(old_hex)
    new = bytes.fromhex(new_hex)
    if len(old) != len(new):
        raise SystemExit(f"[{label}] size mismatch")
    got = bytes(raw[off:off + len(old)])
    if got != old:
        raise SystemExit(f"[{label}] @{off:#x}: got {got.hex()} want {old.hex()}")
    raw[off:off + len(new)] = new


def build(stock_rom: bytes) -> bytearray:
    r = bytearray(stock_rom)

    # 1. BIT token pointers to the existing (gutted) display tables.
    put(r, 0x3CC, "0000", struct.pack("<H", 0x5225).hex(), "TMDS ptr")
    put(r, 0x3CE, "0000020000", "294f000200", "DISPLAY ptr")
    put(r, 0x3E1, "0000", struct.pack("<H", 0x680D).hex(), "DP ptr")

    # 2. GPIO v4.1 HPD entries.
    for off, old, new, lab in [
        (0x4BF8, "0eff0041ef00", "0e070041bf01", "GPIO14"),
        (0x4C0A, "11ff0044ef00", "11520044bf01", "GPIO17"),
        (0x4C10, "12ff0045bf01", "125e0045bf01", "GPIO18"),
        (0x4C46, "1bff0043ef00", "1b510043bf01", "GPIO27"),
    ]:
        put(r, off, old, new, lab)

    # 3. DCB 4.1 count + entries (J1 DP on IFP_D, J5 TMDS on IFP_A, ...).
    put(r, 0x53A2, "00", "10", "DCB count")
    dcb_entries = [
        (0x02800F66, 0x04600020),  # [0] native DP on IFP_D
        (0x02011F52, 0x00020010),  # [1] HDMI TMDS on IFP_C
        (0x04822F76, 0x04600010),  # [2] native DP on IFP_E
        (0x01033F32, 0x00020010),  # [3] J5 TMDS on IFP_A
    ]
    if bytes(r[0x53C3:0x53C3 + 16 * 8]) != bytes.fromhex("0e00000000000000") * 16:
        raise SystemExit("unexpected stock DCB placeholder")
    for i in range(16):
        w0, w1 = dcb_entries[i] if i < 4 else (0x0000000F, 0)
        r[0x53C3 + i * 8:0x53C3 + i * 8 + 8] = struct.pack("<II", w0, w1)

    # 4. Connector table count + entries.
    put(r, 0x55BB, "00", "10", "Connector count")
    for i, cw in enumerate([0x00020046, 0x00010161, 0x01000246, 0x00001361]):
        r[0x55BE + i * 4:0x55BE + i * 4 + 4] = struct.pack("<I", cw)

    # 5. TMDS table calibration fixes.
    tmds = 0x5225
    rel_patches = [
        (0x09F, 0x00, 0x05), (0x0A0, 0x01, 0x05), (0x0B1, 0x00, 0x58), (0x0B8, 0x01, 0x00),
        (0x0D2, 0x00, 0x05), (0x0D3, 0x01, 0x05), (0x0E4, 0x00, 0x48), (0x0EB, 0x01, 0x00),
        (0x105, 0x00, 0x05), (0x106, 0x01, 0x05), (0x117, 0x00, 0x38), (0x11E, 0x01, 0x00),
        (0x137, 0x00, 0x03), (0x138, 0x00, 0x05), (0x139, 0x01, 0x03), (0x14A, 0x00, 0x38),
        (0x151, 0x01, 0x00), (0x165, 0xFC, 0x0C), (0x166, 0xFF, 0xF0), (0x169, 0x01, 0x42),
        (0x16A, 0x00, 0x04),
    ]
    for rel, old, new in rel_patches:
        if r[tmds + rel] != old:
            raise SystemExit(f"TMDS patch {rel:#x}: got {r[tmds + rel]:#x} want {old:#x}")
        r[tmds + rel] = new

    # 6. DP table: header[11] and calibrated 120-byte LEVELS table.
    put(r, 0x6818, "19", "28", "DP_INFO hdr11")
    if r[0x6828:0x6828 + 120] == DP_LEVELS:
        raise SystemExit("DP LEVELS already equal the target table")
    r[0x6828:0x6828 + 120] = DP_LEVELS

    # 7. DP before_lt SOR_PLL script.
    put(r, 0x5D30, "6e38c16140fcffffff01000000", "6e38c161400cf0ffff42040000", "DP_PLL_CTL")
    put(r, 0x5D3D, "7a0cc0614010030001", "7a0cc0614010030505", "DP_SOR_PLL0")
    put(r, 0x5D4F, "7ab8c1614000050000", "7ab8c1614000050038", "DP_SOR_PLL4")

    # 8. ENT PADCTL TX_PU entries 0x30/0x40/0x50 -> 0x20 (25 sites in the DP scripts).
    cnt = 0
    pat = bytes.fromhex("6e30c16160ff0fffff00")
    pos = 0
    while True:
        i = r.find(pat, pos)
        if i < 0:
            break
        hi = r[i + len(pat)]
        if hi in (0x30, 0x40, 0x50) and r[i + len(pat) + 1:i + len(pat) + 3] == b"\x00\x00":
            r[i + len(pat)] = 0x20
            cnt += 1
        pos = i + 1
    if cnt != 25:
        raise SystemExit(f"ENT PADCTL TX_PU patch count {cnt} != 25")

    # 9. PROG clock entries.
    for n in range(11):
        off = 0x208B6 + n * 0x1C
        if r[off:off + 3] not in (
            bytes.fromhex("1f9300"), bytes.fromhex("1f4401"), bytes.fromhex("1f9501"),
            bytes.fromhex("1f1c02"), bytes.fromhex("1f8802"), bytes.fromhex("1f2a03"),
            bytes.fromhex("020100"),
        ):
            raise SystemExit(f"unexpected stock PROG[{n}] bytes {r[off:off + 3].hex()}")
        r[off:off + 3] = PROG_VALUES[n]

    # 10. Clock-curve entries at 0x75B5 / 0x75D6 are left stock (see module docstring).

    # 11. P-State[0/3/6]: full 65-byte reference records.
    for idx, record in PSTATE_RECORDS.items():
        ps = 0x2B95F + idx * 65
        if r[ps] != {0: 0x07, 3: 0x0C, 6: 0x0F}[idx]:
            raise SystemExit(f"unexpected stock PState[{idx}] header")
        r[ps:ps + 65] = record

    # Checksums: the three zero-sum blocks of this 30HX Option ROM that we modify.
    for a, e in ((0x0, 0xF200), (0x20200, 0x2B800), (0x2B800, 0x4E000)):
        r[e - 1] = (256 - (sum(r[a:e - 1]) & 0xFF)) & 0xFF
        if sum(r[a:e]) & 0xFF != 0:
            raise SystemExit(f"checksum block {a:#x}:{e:#x} failed")

    digest = hashlib.sha256(r).hexdigest()
    if digest != FINAL_SHA:
        raise SystemExit(f"output SHA-256 {digest} != pinned {FINAL_SHA}")
    return r


def main() -> int:
    here = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("input", nargs="?", type=Path,
                    help="stock 30HX VBIOS dump (full 1,047,040 B or 327,168 B Option ROM)")
    ap.add_argument("-o", "--output", type=Path, default=here / "30hx-display-override-final.rom")
    ap.add_argument("--save-stock", type=Path, default=None,
                    help="also save the validated stock Option ROM (327,168 B) here, e.g. "
                         "C:\\ProgramData\\cmp-display\\vbios.rom, so later installs need neither "
                         "the original dump file nor a VBIOS capture reboot")
    args = ap.parse_args()
    src = args.input
    if src is None:
        for cand in (here / "30hx-stock-90.16.58.00.21.rom", Path.cwd() / "30hx-stock-90.16.58.00.21.rom"):
            if cand.exists():
                src = cand
                break
    if src is None:
        ap.error("stock VBIOS input not given and 30hx-stock-90.16.58.00.21.rom not found")
    stock = load_stock_rom(src)
    if args.save_stock is not None:
        args.save_stock.parent.mkdir(parents=True, exist_ok=True)
        args.save_stock.write_bytes(stock)
        print(f"saved stock Option ROM {args.save_stock} ({len(stock)} bytes), "
              f"SHA-256={hashlib.sha256(stock).hexdigest()}")
    rom = build(stock)
    args.output.write_bytes(rom)
    print(f"wrote {args.output} ({len(rom)} bytes), SHA-256={hashlib.sha256(rom).hexdigest()}")
    print("Never flash this image to SPI; it is only for the Windows `vbios` registry value.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
