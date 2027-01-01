#!/usr/bin/env python3
"""Build the software-only display VBIOS override for CMP 30HX (TU116, ASUS / Colorful and other brands).

Input : your own stock CMP 30HX VBIOS dump (VBIOS 90.16.58.00.21 or another
        30HX image with the same TU116 Option-ROM layout):
          * the 1,047,040-byte full dump saved by GPU-Z / nvflash (IFR + two
            Option ROM copies),
          * its 327,168-byte Option ROM copy,
          * the 1 MiB raw flash-window dump written by CMP30HX VBIOSDUMP.EFI /
            VbiosGrab.exe (starts with 0x55AA),
          * or an already-patched override ROM from this script (idempotent).
Output: 327,168-byte Option ROM override for the Windows driver `vbios`
        registry value.  Nothing here is written to SPI flash.

The patcher is structure-driven rather than hash-pinned: it parses the BIT
token table (TMDS / DISPLAY / DP pointers), locates the TMDS, DISPLAY, DP,
GPIO, DCB, Connector and PADCTL tables by their signatures/anchors, verifies
the expected skeleton bytes at every edit site
(old bytes or already-patched bytes), applies the display-table fixes and
recomputes every sum8 checksum block (segment boundaries found from the PCIR
images and the 0x200-aligned "VN"/"NV" section headers).  The stock Option ROM
from VBIOS 90.16.58.00.21 (ASUS) is the reference layout and its pinned
default (full TU116) output is
585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd; the
display-tables-only fallback (`--display-only`) output is
8e958d2811f50475cd7367ae88bfbb011adee645e18ecb42e442a58f49be27ee.  A second
verified sample is Colorful 30HX VBIOS 90.16.58.00.27 (full 1,047,040 B GPU-Z
dump, Option ROM 082e0ae1...): the display-tables-only run hits the same
anchors, gets the same 77 edits with no warnings and builds
de1ef5e71312a9bd8136e238652e3418c206a742733330ad10bf2e57e9e3a040; the full
default builds the same TU116 edits on that layout (hash not pinned because
the Colorful dump is not shipped).  That verifies the VBIOS patch on Colorful,
not DP output yet (no monitor/EDID was attached on that machine).  A different
30HX VBIOS with the same layout gets the same edits and its own output hash.
If an anchor is missing the script stops with an explicit message instead of
writing a broken image; run with --diagnose to print every anchor candidate
(send the diagnose output or the .rom to add an adapter for a new layout).

The patch restores the tables that the mining VBIOS gutted:
  * BIT token display-table pointers (TMDS / DISPLAY / DP)
  * GPIO v4.1 HPD entries for GPIO14/17/18/27
  * DCB 4.1 and Connector tables (J1 native DP + J5 HDMI/TMDS)
  * TMDS (BIT 'U') SOR_PLL / PADCTL / IED calibration and the DP (BIT 'd')
    header[11] + 120-byte LEVELS table
  * ENT PADCTL TX_PU entries
  * DP before_lt SOR_PLL script (3 patches) — default ON, `--no-40hx-dp-script`
  * PROG clock entries + P-State[0/3/6] records — default ON, `--no-40hx-clocks`
  * sum8 checksum blocks of every ROM segment

The default full output 585ecb87... matches a retail ASUS GTX 1660 Super
(90.16.42.00.60) DP/clock/P-State tables and was stable in a short
2560x1440@179 Hz test on the test 30HX.  `--display-only` (or omitting the
optional parts) produces the conservative 8e958d28... override.  The legacy
positive flags `--with-40hx-clocks` / `--with-40hx-dp-script` are still
accepted for compatibility (the parts are enabled by default).
Do NOT use the retail GTX 1660 Ti P-State[6] record: it differs in 7 bytes
and causes Code 43 on the 30HX.  Single-card short-term observations.
"""
import argparse
import hashlib
import re
import struct
import sys
from pathlib import Path

ROM_LEN = 0x4FE00
FULL_DUMP_LEN = 0xFFA00
STOCK_ROM_SHA = "107fab88d5c6f51a345bf0fe9ce7b3941631b43ed4ef80b7a7c5ba3e4b3a6d46"
STOCK_FULL_SHA = "ce9975efa96faf21db4b6f4efb5f2211267b933658424918f7d74b6730bdf000"
DISPLAY_ONLY_OUTPUT_SHA = "8e958d2811f50475cd7367ae88bfbb011adee645e18ecb42e442a58f49be27ee"
TESTED_OUTPUT_SHA = "585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd"
FINAL_SHA = TESTED_OUTPUT_SHA
# Verified second sample: Colorful CMP 30HX, VBIOS 90.16.58.00.27, full
# 1,047,040-byte GPU-Z dump.  No ROM is shipped in the repo - hashes only.
COLORFUL_FULL_SHA = "76ae2115b36e72596f913100fe614049c9dd1bd13ed069f7fa9f1f62caf9f9be"
COLORFUL_STOCK_ROM_SHA = "082e0ae1a95fc706467e09d0d00f37c0aac58c469a3e2e5ba90e19cf22893ff6"
COLORFUL_OUTPUT_SHA = "de1ef5e71312a9bd8136e238652e3418c206a742733330ad10bf2e57e9e3a040"
# stock Option ROM sha256 -> (label, verified output sha256)
KNOWN_STOCK_ROMS = {
    STOCK_ROM_SHA: ("ASUS 90.16.58.00.21 reference (hardware-tested, full TU116)", TESTED_OUTPUT_SHA),
    COLORFUL_STOCK_ROM_SHA: ("Colorful 90.16.58.00.27 display-only sample (DP output not yet confirmed)", COLORFUL_OUTPUT_SHA),
}
KNOWN_FULL_DUMPS = {
    STOCK_FULL_SHA: "ASUS 90.16.58.00.21 full dump",
    COLORFUL_FULL_SHA: "Colorful 90.16.58.00.27 full dump",
}


def describe_stock_rom(sha: str) -> str:
    hit = KNOWN_STOCK_ROMS.get(sha)
    if hit:
        return "verified sample: " + hit[0]
    return "non-reference VBIOS (same layout is adapted automatically)"


def describe_output(sha: str) -> str:
    for label, out in KNOWN_STOCK_ROMS.values():
        if sha == out:
            return "matches the verified %s override (%s...)" % (label.split(" (")[0], out[:8])
    return "adapted to this card's VBIOS (not one of the verified sample outputs)"


def describe_full_dump(sha: str) -> str:
    hit = KNOWN_FULL_DUMPS.get(sha)
    return (" (" + hit + ")") if hit else ""
PCI_VENDOR_NVIDIA = 0x10DE
PCI_DEVICE_CMP30HX = 0x2189

# Calibrated 120-byte DisplayPort voltage-swing / pre-emphasis LEVELS table
# (TU116; also the TU106 reference table used by the 40HX unlock).
DP_LEVELS = bytes.fromhex(
    "1501021b0b032116042b29061e0103230e042d1e062801043013063501061400021909031f13042924061d0003"
    "220c042919062600042d10063300060b00020f0603130e041818040e0002120703160f041200031609041700040f"
    "0022170a331e0f44271266170033210944270e661f0144270866270066"
)
# Stock CMP 30HX gutted DP_INFO LEVELS placeholder (120 bytes at DP_table + 0x1B).
STOCK_DP_PLACEHOLDER = bytes.fromhex(
    "140022190a331e14442b28661e0033250f442f21662800443214663c0066"
    "140022190a331e14442b28661e0033250f442f21662800443214663c0066"
    "140022190a331e14442b28661e0033250f442f21662800443214663c0066"
    "0f00221609331d0e44271266170033210944270e661f0044270966270066"
)
# TMDS table (BIT 'U') calibration patches, relative to the TMDS table start.
TMDS_REL_PATCHES = [
    (0x09F, 0x00, 0x05), (0x0A0, 0x01, 0x05), (0x0B1, 0x00, 0x58), (0x0B8, 0x01, 0x00),
    (0x0D2, 0x00, 0x05), (0x0D3, 0x01, 0x05), (0x0E4, 0x00, 0x48), (0x0EB, 0x01, 0x00),
    (0x105, 0x00, 0x05), (0x106, 0x01, 0x05), (0x117, 0x00, 0x38), (0x11E, 0x01, 0x00),
    (0x137, 0x00, 0x03), (0x138, 0x00, 0x05), (0x139, 0x01, 0x03), (0x14A, 0x00, 0x38),
    (0x151, 0x01, 0x00), (0x165, 0xFC, 0x0C), (0x166, 0xFF, 0xF0), (0x169, 0x01, 0x42),
    (0x16A, 0x00, 0x04),
]
TMDS_TABLE_MAGIC = bytes.fromhex("200d04")
DISPLAY_TABLE_MAGIC = bytes.fromhex("220502")
DISPLAY_TABLE_SIZE = 0x2FC  # DISPLAY table sits right before the TMDS table
DP_TABLE_MAGIC = bytes.fromhex("420d02")
DP_LEVELS_REL = 0x1B
DP_HDR11_REL = 0x0B
# --- Optional experimental 40HX-style patches (default OFF, only with flags) ---
# DP (BIT 'd') before_lt SOR_PLL script patches, offsets relative to DP table.
DP_SCRIPT_PATCHES = [
    (-0xADD, "6e38c16140fcffffff01000000", "6e38c161400cf0ffff42040000", "DP_PLL_CTL"),
    (-0xAD0, "7a0cc0614010030001", "7a0cc0614010030505", "DP_SOR_PLL0"),
    (-0xABE, "7ab8c1614000050000", "7ab8c1614000050038", "DP_SOR_PLL4"),
]
# Target PROG clock entries (3 bytes each, 11 entries, stride 0x1C).
PROG_VALUES = [
    bytes.fromhex("129300"), bytes.fromhex("124401"), bytes.fromhex("129501"),
    bytes.fromhex("121c02"), bytes.fromhex("128802"), bytes.fromhex("122a03"),
    bytes.fromhex("020100"), bytes.fromhex("020200"), bytes.fromhex("020300"),
    bytes.fromhex("020300"), bytes.fromhex("020300"),
]
PROG_ENTRY_COUNT = 11
PROG_ENTRY_STRIDE = 0x1C
PROG_ENTRY_TAIL = bytes.fromhex("ff000000000000000000ff0000ff0000ff0000ff0000ffffff")
# P-State table: NPDE section header followed by 65-byte P-State records.
PSTATE_HEADER_MAGIC = b"NPDE\x01\x01\x14\x00"
PSTATE_RECORDS_OFFSET = 0x1F
PSTATE_RECORD_SIZE = 65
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
# ENT PADCTL TX_PU entries: "6e30c16160ff0fffff00" + hi(30/40/50) + 00 00 -> hi=0x20.
PADCTL_PATTERN = bytes.fromhex("6e30c16160ff0fffff00")
PADCTL_OLD_HI = (0x30, 0x40, 0x50)

# GPIO v4.1 HPD entries (found by their stock 6-byte values).
GPIO_HPD_PATCHES = [
    ("0eff0041ef00", "0e070041bf01", "GPIO14"),
    ("11ff0044ef00", "11520044bf01", "GPIO17"),
    ("12ff0045bf01", "125e0045bf01", "GPIO18"),
    ("1bff0043ef00", "1b510043bf01", "GPIO27"),
]

# DCB 4.1 header / 16-entry placeholder and Connector table.
DCB_HEADER_MINUS_ENTRIES = 0x21
DCB_PLACEHOLDER = bytes.fromhex("0e00000000000000") * 16
DCB_ENTRIES = [
    (0x02800F66, 0x04600020),  # [0] native DP on IFP_D (J1)
    (0x02011F52, 0x00020010),  # [1] HDMI TMDS on IFP_C
    (0x04822F76, 0x04600010),  # [2] native DP on IFP_E
    (0x01033F32, 0x00020010),  # [3] J5 TMDS on IFP_A
]
CONNECTOR_DELTA = 0x1FB  # Connector entries start here after the DCB entries
CONNECTOR_HEADER_DELTA = 3
CONNECTOR_PLACEHOLDER = bytes.fromhex("ff000000") * 16
CONNECTORS = [0x00020046, 0x00010161, 0x01000246, 0x00001361]
TABLE_COUNT = 0x10

def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


# ---------------------------------------------------------------------------
# Input normalisation: find the 327,168-byte CMP 30HX Option ROM inside the
# input (full dump, raw flash-window dump, Option ROM copy or patched ROM).
# ---------------------------------------------------------------------------
def _pcir_of(cand: bytes):
    if len(cand) < 0x20 or cand[0:2] != b"\x55\xaa":
        return None
    pcir = struct.unpack_from("<H", cand, 0x18)[0]
    if pcir + 0x16 > len(cand) or cand[pcir:pcir + 4] != b"PCIR":
        return None
    vid, did = struct.unpack_from("<HH", cand, pcir + 4)
    img_len_bytes = struct.unpack_from("<H", cand, pcir + 0x10)[0] * 512
    code_type = cand[pcir + 0x14]
    return vid, did, img_len_bytes, code_type, pcir


def _looks_like_cmp30hx_rom(cand: bytes) -> bool:
    pcir = _pcir_of(cand)
    if pcir is None:
        return False
    vid, did, _img_len, _code_type, _pcir_off = pcir
    if (vid, did) != (PCI_VENDOR_NVIDIA, PCI_DEVICE_CMP30HX):
        return False
    if cand.find(b"\xff\xb8BIT\x00") < 0:
        return False
    try:
        toks = parse_bit_tokens(cand)
    except SystemExit:
        return False
    return all(t in toks for t in (0x54, 0x55, 0x64))


def extract_option_rom(data: bytes, label: str = "input") -> bytes:
    """Return the 327,168-byte CMP 30HX Option ROM from any known dump layout."""
    if len(data) < ROM_LEN:
        raise SystemExit(f"{label}: file is too small ({len(data)} bytes); expected a CMP 30HX VBIOS dump")
    checked_pci = set()
    # Option ROM images start at 512-byte boundaries (offset 0 for an Option
    # ROM / raw flash-window dump; 0x28600 or 0xA1600 in a GPU-Z full dump).
    for off in range(0, len(data) - ROM_LEN + 1, 512):
        if data[off:off + 2] != b"\x55\xaa":
            continue
        pcir = _pcir_of(data[off:off + ROM_LEN])
        if pcir is None:
            continue
        vid, did = pcir[0], pcir[1]
        if (vid, did) != (PCI_VENDOR_NVIDIA, PCI_DEVICE_CMP30HX):
            key = (vid, did)
            if key not in checked_pci:
                checked_pci.add(key)
                print(f"  ignoring image at 0x{off:x}: PCI {vid:04x}:{did:04x} is not CMP 30HX (10de:2189)")
            continue
        cand = data[off:off + ROM_LEN]
        if _looks_like_cmp30hx_rom(cand):
            return cand
    raise SystemExit(
        f"{label}: no CMP 30HX (10de:2189) 0x55AA Option ROM with a BIT table (TMDS/DISPLAY/DP tokens) "
        f"was found in this {len(data)}-byte file - is it really a CMP 30HX VBIOS dump?"
    )


def load_stock_rom(path: Path) -> bytes:
    """Backward-compatible helper: normalise a dump file to the Option ROM."""
    return extract_option_rom(path.read_bytes(), str(path))


# ---------------------------------------------------------------------------
# Structure anchors
# ---------------------------------------------------------------------------
def parse_bit_tokens(rom: bytes):
    bit = rom.find(b"\xff\xb8BIT\x00")
    if bit < 0:
        raise SystemExit("BIT header (0xB8FF 'BIT') not found - unsupported VBIOS layout")
    # header: id(2) 'BIT\0'(4) vmaj(1) vmin(1) hsz(1) tsz(1) count(1) checksum(1)
    hsz, tsz, n = rom[bit + 8], rom[bit + 9], rom[bit + 10]
    if tsz != 6 or hsz < 10 or n == 0 or bit + hsz + n * tsz > len(rom):
        raise SystemExit(f"unexpected BIT header at 0x{bit:x} (hsz={hsz} tsz={tsz} n={n})")
    toks = {}
    for i in range(n):
        tid, ver, size, ptr = struct.unpack_from("<BBHH", rom, bit + hsz + i * tsz)
        toks[tid] = (ver, size, ptr)
    return toks


def find_all(hay: bytes, needle: bytes):
    out = []
    pos = 0
    while True:
        i = hay.find(needle, pos)
        if i < 0:
            return out
        out.append(i)
        pos = i + 1


def find_tmds_table(rom: bytes):
    """Return (tmds_offset, strict).  strict=False means the TMDS table was
    found through its magic + DISPLAY-table adjacency, so the relative patch
    bytes are unknown placeholders and get overwritten unconditionally."""
    magic = find_all(rom, TMDS_TABLE_MAGIC)
    strict = []
    for c in magic:
        if c + 0x200 >= len(rom):
            continue
        ok = True
        for rel, old, new in TMDS_REL_PATCHES:
            if c + rel >= len(rom) or rom[c + rel] not in (old, new):
                ok = False
                break
        if ok:
            strict.append(c)
    if len(strict) == 1:
        return strict[0], True
    if len(strict) > 1:
        raise SystemExit(f"ambiguous TMDS table candidates: {[hex(c) for c in strict]}")
    # Relaxed anchor: TMDS table magic followed by the DISPLAY table (which sits
    # exactly DISPLAY_TABLE_SIZE bytes before the TMDS table in TU116 ROMs).
    relaxed = [c for c in magic
               if c - DISPLAY_TABLE_SIZE >= 0
               and rom[c - DISPLAY_TABLE_SIZE:c - DISPLAY_TABLE_SIZE + 3] == DISPLAY_TABLE_MAGIC]
    if len(relaxed) == 1:
        return relaxed[0], False
    if len(relaxed) > 1:
        raise SystemExit(f"ambiguous TMDS/DISPLAY table candidates: {[hex(c) for c in relaxed]}")
    raise SystemExit(
        "TMDS table not found (no 20 0d 04 candidate, and none right after a 22 05 02 DISPLAY table) - "
        "this 30HX VBIOS has a different layout and needs a dedicated adapter"
    )


def find_display_table(rom: bytes, tmds_off: int) -> int:
    d = tmds_off - DISPLAY_TABLE_SIZE
    if d >= 0 and rom[d:d + 3] == DISPLAY_TABLE_MAGIC:
        return d
    cands = [c for c in find_all(rom, DISPLAY_TABLE_MAGIC) if c + DISPLAY_TABLE_SIZE == tmds_off]
    if len(cands) == 1:
        return cands[0]
    raise SystemExit("DISPLAY table not found right before the TMDS table - unsupported VBIOS layout")


def find_dp_table(rom: bytes):
    """Return (dp_offset, mode) with mode 'placeholder' (stock gutted ROM),
    'done' (already calibrated) or 'magic' (unknown placeholder skeleton)."""
    holders = find_all(rom, STOCK_DP_PLACEHOLDER)
    mode = "placeholder"
    if len(holders) == 1:
        dp = holders[0] - DP_LEVELS_REL
    elif len(holders) == 0:
        done = find_all(rom, DP_LEVELS)
        if len(done) == 1:
            dp = done[0] - DP_LEVELS_REL
            mode = "done"
        elif len(done) > 1:
            raise SystemExit(f"ambiguous calibrated DP LEVELS hits: {[hex(h) for h in done]}")
        else:
            # Different gutted skeleton: DP table magic + header[11] (0x19 stock
            # / 0x28 calibrated) with room for the 120-byte LEVELS table at +0x1B.
            magic = [c for c in find_all(rom, DP_TABLE_MAGIC)
                     if c >= 0x20 and c + DP_LEVELS_REL + len(DP_LEVELS) <= len(rom)]
            cands = [c for c in magic if rom[c + DP_HDR11_REL] in (0x19, 0x28)]
            if len(cands) == 1:
                dp = cands[0]
                mode = "magic"
            elif len(cands) == 0 and len(magic) == 1:
                dp = magic[0]
                mode = "magic"
            else:
                raise SystemExit(
                    "DP table not found (no stock/calibrated DP LEVELS table; 42 0d 02 candidates: "
                    + ", ".join(hex(c) for c in magic) + ") - this 30HX VBIOS has a different layout and needs a "
                    "dedicated adapter (run with --diagnose and send the output)"
                )
    else:
        raise SystemExit(f"ambiguous DP LEVELS placeholder hits: {[hex(h) for h in holders]}")
    if dp < 0 or rom[dp:dp + 3] != DP_TABLE_MAGIC:
        raise SystemExit(f"DP table signature 42 0d 02 missing at 0x{dp:x} - unsupported VBIOS layout")
    return dp, mode


def find_prog_entries(rom: bytes) -> int:
    """Return the offset of PROG entry 0 (11 entries of 0x1C bytes)."""
    tail = PROG_ENTRY_TAIL
    raw_hits = set(find_all(rom, tail))
    starts = []
    for x in sorted(raw_hits):
        if (x - PROG_ENTRY_STRIDE) in raw_hits:
            continue  # not the first entry of a run
        if all((x + k * PROG_ENTRY_STRIDE) in raw_hits for k in range(1, PROG_ENTRY_COUNT)):
            starts.append(x - 3)
    if len(starts) == 1:
        return starts[0]
    if not starts:
        raise SystemExit(
            "PROG clock table not found (no run of 11 entries with the expected 0x1C stride/tail) - "
            "unsupported VBIOS layout"
        )
    raise SystemExit(f"ambiguous PROG table candidates: {[hex(s) for s in starts]}")


def find_pstate_records(rom: bytes) -> int:
    """Return the offset of P-State record 0 (NPDE section header + 0x1F)."""
    cands = []
    for h in find_all(rom, PSTATE_HEADER_MAGIC):
        rec = h + PSTATE_RECORDS_OFFSET
        if rec + 8 * PSTATE_RECORD_SIZE > len(rom):
            continue
        if (rom[rec] == 0x07 and rom[rec + 1 * PSTATE_RECORD_SIZE] == 0xFF
                and rom[rec + 3 * PSTATE_RECORD_SIZE] == 0x0C
                and rom[rec + 6 * PSTATE_RECORD_SIZE] == 0x0F):
            cands.append(rec)
    if len(cands) == 1:
        return cands[0]
    anchor = bytes.fromhex("ff85022c")
    hits = [i - 4 for i in find_all(rom, anchor)]
    hits = [s for s in hits if 0 <= s and s + 7 * PSTATE_RECORD_SIZE <= len(rom)
            and rom[s] == 0x07 and rom[s + 3 * PSTATE_RECORD_SIZE] == 0x0C
            and rom[s + 6 * PSTATE_RECORD_SIZE] == 0x0F
            and rom[s + 4:s + 8] == anchor
            and rom[s + 3 * PSTATE_RECORD_SIZE + 4:s + 3 * PSTATE_RECORD_SIZE + 8] == anchor
            and rom[s + 6 * PSTATE_RECORD_SIZE + 4:s + 6 * PSTATE_RECORD_SIZE + 8] == anchor]
    if len(hits) == 1:
        return hits[0]
    if not hits and not cands:
        raise SystemExit(
            "P-State table not found (no NPDE section with 65-byte P-State records) - "
            "this 30HX VBIOS has a different layout and needs a dedicated adapter"
        )
    raise SystemExit(f"ambiguous P-State table candidates: {[hex(c) for c in cands + hits]}")


def find_dcb_and_connector(rom: bytes):
    """Return (dcb_hdr, dcb_entries, conn_hdr, conn_entries, already_patched)."""
    holders = find_all(rom, DCB_PLACEHOLDER)
    already = False
    if len(holders) == 1:
        dcb_entries = holders[0]
    elif len(holders) > 1:
        raise SystemExit(f"ambiguous DCB placeholder hits: {[hex(h) for h in holders]}")
    else:
        first = struct.pack("<II", *DCB_ENTRIES[0])
        done = find_all(rom, first)
        if len(done) == 1:
            dcb_entries = done[0]
            already = True
        elif len(done) > 1:
            raise SystemExit(f"ambiguous patched DCB candidates: {[hex(h) for h in done]}")
        else:
            # Different gutted skeleton: locate the DCB table through the
            # Connector placeholder (16 x ff000000 at dcb_entries + 0x1FB) and
            # require the 16 DCB entries to be one uniform 8-byte placeholder.
            conns = find_all(rom, CONNECTOR_PLACEHOLDER)
            if len(conns) == 1 and conns[0] - CONNECTOR_DELTA >= DCB_HEADER_MINUS_ENTRIES:
                cand = conns[0] - CONNECTOR_DELTA
                entries = [bytes(rom[cand + i * 8:cand + i * 8 + 8]) for i in range(16)]
                if all(e == entries[0] for e in entries):
                    dcb_entries = cand
                else:
                    raise SystemExit(
                        "DCB table not found (Connector placeholder found but the 16 DCB entries are not a "
                        "uniform placeholder) - this 30HX VBIOS has a different layout and needs a dedicated adapter"
                    )
            else:
                raise SystemExit(
                    "DCB table not found (no 16x DCB placeholder, no patched DCB and no Connector-placeholder "
                    "anchor) - this 30HX VBIOS has a different layout and needs a dedicated adapter"
                )
    dcb_hdr = dcb_entries - DCB_HEADER_MINUS_ENTRIES
    if dcb_hdr < 0 or dcb_entries + len(DCB_PLACEHOLDER) > len(rom):
        raise SystemExit("DCB table anchor is out of range - unsupported VBIOS layout")
    if not already:
        if rom[dcb_hdr] != 0:
            raise SystemExit(f"DCB header at 0x{dcb_hdr:x}: expected count byte 0x00, got 0x{rom[dcb_hdr]:02x}")
    else:
        if rom[dcb_hdr] != TABLE_COUNT:
            raise SystemExit(f"DCB header at 0x{dcb_hdr:x}: expected count byte 0x10, got 0x{rom[dcb_hdr]:02x}")
        for i in range(16):
            w0, w1 = DCB_ENTRIES[i] if i < len(DCB_ENTRIES) else (0x0000000F, 0)
            if rom[dcb_entries + i * 8:dcb_entries + i * 8 + 8] != struct.pack("<II", w0, w1):
                raise SystemExit(f"DCB entry {i} at 0x{dcb_entries + i * 8:x} is not the expected patched value")

    conn_entries = dcb_entries + CONNECTOR_DELTA
    conn_hdr = conn_entries - CONNECTOR_HEADER_DELTA
    if conn_hdr < 0 or conn_entries + len(CONNECTOR_PLACEHOLDER) > len(rom):
        raise SystemExit("Connector table anchor is out of range - unsupported VBIOS layout")
    conn_holder = rom[conn_entries:conn_entries + len(CONNECTOR_PLACEHOLDER)] == CONNECTOR_PLACEHOLDER
    conn_done = struct.pack("<I", CONNECTORS[0]) == rom[conn_entries:conn_entries + 4]
    if not (conn_holder or conn_done):
        raise SystemExit(
            f"Connector table at 0x{conn_entries:x} matches neither the 16x ff000000 placeholder nor a patched table "
            "- unsupported VBIOS layout"
        )
    return dcb_hdr, dcb_entries, conn_hdr, conn_entries, already


def checksum_segments(rom: bytes):
    """Find sum8 checksum segments: PCI images + 0x200-aligned 'VN' sections."""
    starts = {0, ROM_LEN}
    # Option ROM images (0x55AA + PCIR 10de:2189) at 512-byte boundaries.
    for off in range(0, ROM_LEN - 0x20, 512):
        if rom[off:off + 2] != b"\x55\xaa":
            continue
        pcir = _pcir_of(rom[off:off + ROM_LEN])
        if pcir is None:
            continue
        vid, did, img_len_bytes, _ct, _p = pcir
        if (vid, did) == (PCI_VENDOR_NVIDIA, PCI_DEVICE_CMP30HX) and img_len_bytes > 0:
            starts.add(off)
            starts.add(min(ROM_LEN, off + img_len_bytes))
    # NVIDIA FPGA/VRAM/... sections start with 0x4E56 ("VN") at 0x200 alignment.
    for off in range(0, ROM_LEN - 2, 512):
        if rom[off:off + 2] == b"\x56\x4e":
            starts.add(off)
    pts = sorted(starts)
    return [(a, b) for a, b in zip(pts, pts[1:]) if b > a]


def fix_checksums(raw: bytearray, touched, report: dict):
    blocks = checksum_segments(raw)
    initial = {blk: sum(raw[blk[0]:blk[1]]) & 0xFF for blk in blocks}
    fixed = 0
    for a, b in blocks:
        changed = any(a <= off < b for off in touched)
        if not changed:
            if initial[(a, b)] != 0:
                report["warnings"].append(
                    f"segment [0x{a:x},0x{b:x}) sum8=0x{initial[(a, b)]:02x} before edits (not touched)"
                )
            continue
        s = sum(raw[a:b - 1]) & 0xFF
        raw[b - 1] = (256 - s) & 0xFF
        if sum(raw[a:b]) & 0xFF != 0:
            raise SystemExit(f"checksum fix failed for segment [0x{a:x},0x{b:x})")
        fixed += 1
        report["segments"].append((a, b))
    report["checksums_fixed"] = fixed


# ---------------------------------------------------------------------------
# Patching
# ---------------------------------------------------------------------------
def build(stock_rom: bytes, with_40hx_clocks: bool = True, with_40hx_dp_script: bool = True):
    """Patch a stock 30HX Option ROM; returns (bytearray, report dict)."""
    if len(stock_rom) != ROM_LEN:
        raise SystemExit(f"internal error: Option ROM must be {ROM_LEN} bytes, got {len(stock_rom)}")
    raw = bytearray(stock_rom)
    report = {"patched": 0, "already": 0, "segments": [], "warnings": [], "checksums_fixed": 0}
    touched = []

    def put(off: int, old: bytes, new: bytes, label: str):
        cur = bytes(raw[off:off + len(new)])
        if cur == new:
            report["already"] += 1
            return
        if cur != old:
            raise SystemExit(
                f"[{label}] @0x{off:x}: unexpected bytes {cur.hex()} "
                f"(expected stock {old.hex()} or already-patched {new.hex()}) - "
                "this 30HX VBIOS has a different layout and needs a dedicated adapter"
            )
        raw[off:off + len(new)] = new
        touched.append(off)
        report["patched"] += 1

    def put_any(off: int, new: bytes, label: str):
        if bytes(raw[off:off + len(new)]) == new:
            report["already"] += 1
            return
        raw[off:off + len(new)] = new
        touched.append(off)
        report["patched"] += 1

    def replace_pattern(old: bytes, new: bytes, label: str):
        locs = find_all(raw, old)
        if len(locs) == 1:
            put(locs[0], old, new, label)
            return
        if len(locs) == 0 and find_all(raw, new):
            report["already"] += 1
            return
        if len(locs) > 1:
            raise SystemExit(f"[{label}] stock pattern {old.hex()} found {len(locs)} times - unsupported layout")
        # Tolerant fallback for other brands (e.g. Colorful): same GPIO HPD entry layout,
        # slightly different skeleton bytes (pin unchanged, byte2=0, byte3 = function/port,
        # byte4 low nibble 0xF, byte5 0/1, byte1 0xFF or already the patched value).
        pin = old[0]
        sniff = []
        for i in range(0, len(raw) - 6):
            if (raw[i] == pin and raw[i + 2] == 0x00 and raw[i + 3] == old[3]
                    and (raw[i + 4] & 0x0F) == 0x0F and raw[i + 5] in (0x00, 0x01)
                    and raw[i + 1] in (0xFF, new[1])):
                sniff.append(i)
        if len(sniff) == 1:
            report["warnings"].append(
                f"{label}: exact reference HPD bytes not found; patched a similar GPIO HPD entry at "
                f"0x{sniff[0]:x} ({bytes(raw[sniff[0]:sniff[0] + 6]).hex()} -> {new.hex()})")
            put_any(sniff[0], new, label)
            return
        raise SystemExit(f"[{label}] stock pattern {old.hex()} not found - unsupported VBIOS layout "
                         f"(non-reference VBIOS such as Colorful 30HX may need an adapter; run with --diagnose and send the output)")

    # ---- find all tables first (fail early, nothing written yet) ----
    toks = parse_bit_tokens(raw)
    for tid, name in ((0x54, "TMDS"), (0x55, "DISPLAY"), (0x64, "DP")):
        if tid not in toks:
            raise SystemExit(f"BIT token {name} (0x{tid:02x}) missing - unsupported VBIOS layout")
    p_tmds, p_disp, p_dp = toks[0x54][2], toks[0x55][2], toks[0x64][2]
    for name, p, need in (("TMDS", p_tmds, 2), ("DISPLAY", p_disp, 5), ("DP", p_dp, 2)):
        if p + need > ROM_LEN:
            raise SystemExit(f"BIT token {name} data pointer 0x{p:x} out of range")

    tmds_off, tmds_strict = find_tmds_table(raw)
    disp_off = find_display_table(raw, tmds_off)
    dp_off, dp_mode = find_dp_table(raw)
    dcb_hdr, dcb_entries, conn_hdr, conn_entries, dcb_already = find_dcb_and_connector(raw)
    report["anchors"] = {
        "bit": raw.find(b"\xff\xb8BIT\x00"), "tmds": tmds_off, "display": disp_off, "dp": dp_off,
        "dcb": dcb_hdr, "dcb_entries": dcb_entries, "connector": conn_hdr, "connector_entries": conn_entries,
    }
    report["tmds_anchor"] = "strict" if tmds_strict else "relaxed"
    report["dp_anchor"] = dp_mode
    if not tmds_strict:
        report["warnings"].append("TMDS table matched by magic + DISPLAY adjacency (non-stock placeholder values); "
                                  "relative calibration bytes overwritten")

    # 1. BIT token pointers to the (existing) display tables.  A non-reference
    #    (e.g. Colorful) ROM may keep a non-zero placeholder pointer; if the target
    #    is not a real display table, overwrite it and log a warning.
    def put_ptr(off: int, new: bytes, label: str, name: str, magic: bytes, old: bytes = b"\x00\x00"):
        cur = bytes(raw[off:off + len(new)])
        if cur == new:
            report["already"] += 1
            return
        if cur == old:
            put(off, old, new, label)
            return
        if len(cur) == 2 and len(new) == 2:
            ptr = struct.unpack("<H", cur)[0]
            if ptr == 0 or ptr + 3 > len(raw) or raw[ptr:ptr + 3] != magic:
                report["warnings"].append(f"{label}: unexpected placeholder pointer {cur.hex()} at 0x{off:x} -> 0x{struct.unpack('<H', new)[0]:x}")
                put_any(off, new, label)
                return
        if len(cur) == 5 and len(new) == 5:
            ptr = struct.unpack_from("<H", cur, 0)[0]
            if cur[2:5] == new[2:5] and (ptr == 0 or ptr + 3 > len(raw) or raw[ptr:ptr + 3] != magic):
                report["warnings"].append(f"{label}: unexpected placeholder pointer {cur[0:2].hex()} at 0x{off:x} -> 0x{disp_off:x}")
                put_any(off, new, label)
                return
        raise SystemExit(f"[{label}] @0x{off:x}: unexpected bytes {cur.hex()} (expected stock {old.hex()} or already-patched {new.hex()}) - "
                         f"this 30HX VBIOS has a different layout and needs a dedicated adapter (run with --diagnose)")

    put_ptr(p_tmds, struct.pack("<H", tmds_off), "BIT TMDS ptr", "TMDS", TMDS_TABLE_MAGIC)
    put_ptr(p_disp, struct.pack("<H", disp_off) + bytes.fromhex("000200"), "BIT DISPLAY ptr", "DISPLAY", DISPLAY_TABLE_MAGIC,
            bytes.fromhex("0000020000"))
    put_ptr(p_dp, struct.pack("<H", dp_off), "BIT DP ptr", "DP", DP_TABLE_MAGIC)

    # 2. GPIO v4.1 HPD entries.
    for old_hex, new_hex, label in GPIO_HPD_PATCHES:
        replace_pattern(bytes.fromhex(old_hex), bytes.fromhex(new_hex), label)

    # 3. DCB 4.1 count + entries.
    if not dcb_already:
        put(dcb_hdr, b"\x00", bytes([TABLE_COUNT]), "DCB count")
        for i in range(16):
            w0, w1 = DCB_ENTRIES[i] if i < len(DCB_ENTRIES) else (0x0000000F, 0)
            put_any(dcb_entries + i * 8, struct.pack("<II", w0, w1), "DCB entry")
    else:
        report["already"] += 17

    # 4. Connector table count + entries.
    if raw[conn_hdr] != TABLE_COUNT:
        put(conn_hdr, b"\x00", bytes([TABLE_COUNT]), "Connector count")
    else:
        report["already"] += 1
    for i, cw in enumerate(CONNECTORS):
        off = conn_entries + i * 4
        cur = bytes(raw[off:off + 4])
        new = struct.pack("<I", cw)
        if cur == new:
            report["already"] += 1
        elif cur == CONNECTOR_PLACEHOLDER[0:4]:
            put_any(off, new, "Connector entry")
        else:
            raise SystemExit(
                f"[Connector entry {i}] @0x{off:x}: unexpected bytes {cur.hex()} - unsupported VBIOS layout"
            )
    # remaining 12 connector entries must be placeholders in a stock ROM
    rest_ok = all(bytes(raw[conn_entries + i * 4:conn_entries + i * 4 + 4]) == CONNECTOR_PLACEHOLDER[0:4]
                  or bytes(raw[conn_entries + i * 4:conn_entries + i * 4 + 4]) == struct.pack("<I", 0)
                  for i in range(len(CONNECTORS), 16))
    if not rest_ok and not dcb_already:
        raise SystemExit("unexpected data in Connector entries 4..15 - unsupported VBIOS layout")

    # 5. TMDS table calibration fixes.
    for rel, old, new in TMDS_REL_PATCHES:
        cur = raw[tmds_off + rel]
        if cur == new:
            report["already"] += 1
        elif cur == old or not tmds_strict:
            put_any(tmds_off + rel, bytes([new]), "TMDS patch")
        else:
            raise SystemExit(
                f"[TMDS patch] @0x{tmds_off + rel:x}: unexpected byte 0x{cur:02x} "
                f"(expected 0x{old:02x} or 0x{new:02x}) - unsupported VBIOS layout"
            )

    # 6. DP table: header[11] and calibrated LEVELS table.
    cur = raw[dp_off + DP_HDR11_REL]
    if cur == 0x28:
        report["already"] += 1
    elif cur == 0x19 or dp_mode == "magic":
        put_any(dp_off + DP_HDR11_REL, b"\x28", "DP_INFO hdr11")
    else:
        raise SystemExit(f"[DP_INFO hdr11] @0x{dp_off + DP_HDR11_REL:x}: unexpected byte 0x{cur:02x} - "
                         "unsupported VBIOS layout")
    if dp_mode == "placeholder":
        put(dp_off + DP_LEVELS_REL, STOCK_DP_PLACEHOLDER, DP_LEVELS, "DP LEVELS")
    elif dp_mode == "done":
        report["already"] += 1
    else:
        put_any(dp_off + DP_LEVELS_REL, DP_LEVELS, "DP LEVELS")

    # 7. ENT PADCTL TX_PU entries 0x30/0x40/0x50 -> 0x20.
    padctl = 0
    for i in find_all(raw, PADCTL_PATTERN):
        hi = i + len(PADCTL_PATTERN)
        if hi + 2 >= len(raw) or raw[hi + 1:hi + 3] != b"\x00\x00":
            continue
        if raw[hi] in PADCTL_OLD_HI:
            raw[hi] = 0x20
            touched.append(hi)
            report["patched"] += 1
            padctl += 1
        elif raw[hi] == 0x20:
            report["already"] += 1
            padctl += 1
    if padctl == 0:
        raise SystemExit("no ENT PADCTL TX_PU entries found - unsupported VBIOS layout")
    report["padctl_sites"] = padctl

    # 7b. Optional experimental 40HX-style patches (default OFF).
    if with_40hx_dp_script:
        for rel, old_hex, new_hex, label in DP_SCRIPT_PATCHES:
            off = dp_off + rel
            if off < 0 or off + len(bytes.fromhex(new_hex)) > len(raw):
                raise SystemExit(f"[{label}] DP script offset out of range")
            cur = bytes(raw[off:off + len(bytes.fromhex(new_hex))])
            if cur == bytes.fromhex(new_hex):
                report["already"] += 1
            elif cur == bytes.fromhex(old_hex) or dp_mode == "magic":
                put_any(off, bytes.fromhex(new_hex), label)
            else:
                raise SystemExit(f"[{label}] @0x{off:x}: unexpected bytes {cur.hex()} - unsupported VBIOS layout")
        report["40hx_dp_script"] = True
    if with_40hx_clocks:
        prog_off = find_prog_entries(raw)
        ps_off = find_pstate_records(raw)
        report["anchors"]["prog"] = prog_off
        report["anchors"]["pstate"] = ps_off
        for n in range(PROG_ENTRY_COUNT):
            off = prog_off + n * PROG_ENTRY_STRIDE
            if bytes(raw[off:off + 3]) == PROG_VALUES[n]:
                report["already"] += 1
            else:
                put_any(off, PROG_VALUES[n], "PROG clock")
        for idx, record in PSTATE_RECORDS.items():
            off = ps_off + idx * PSTATE_RECORD_SIZE
            cur = bytes(raw[off:off + PSTATE_RECORD_SIZE])
            if cur == record:
                report["already"] += 1
                continue
            if cur[0] != record[0]:
                raise SystemExit(
                    f"[P-State[{idx}]] @0x{off:x}: unexpected header 0x{cur[0]:02x} - unsupported VBIOS layout"
                )
            put_any(off, record, f"P-State[{idx}]")
        report["40hx_clocks"] = True

    # 8. sum8 checksums for every modified segment.
    fix_checksums(raw, touched, report)

    # Structural post-conditions.
    final = bytes(raw)
    if final[0:2] != b"\x55\xaa":
        raise SystemExit("post-check failed: missing 0x55AA signature")
    fm = parse_bit_tokens(final)
    if struct.unpack_from("<H", final, fm[0x54][2])[0] != tmds_off:
        raise SystemExit("post-check failed: TMDS pointer not written")
    if struct.unpack_from("<H", final, fm[0x55][2])[0] != disp_off:
        raise SystemExit("post-check failed: DISPLAY pointer not written")
    if struct.unpack_from("<H", final, fm[0x64][2])[0] != dp_off:
        raise SystemExit("post-check failed: DP pointer not written")
    if final[dp_off + DP_LEVELS_REL:dp_off + DP_LEVELS_REL + len(DP_LEVELS)] != DP_LEVELS:
        raise SystemExit("post-check failed: DP LEVELS not written")
    if final[dcb_hdr] != TABLE_COUNT or final[conn_hdr] != TABLE_COUNT:
        raise SystemExit("post-check failed: DCB/Connector count not 0x10")
    return raw, report


def cmd_diagnose(path: Path) -> int:
    """Print structural anchor candidates (read-only) for other-brand 30HX VBIOS."""
    try:
        data = path.read_bytes()
    except OSError as exc:
        print(f"cannot read {path}: {exc}")
        return 1
    print(f"file: {path} ({len(data)} bytes) sha256={sha256_hex(data)}{describe_full_dump(sha256_hex(data))}")
    for m in re.finditer(rb"Version\s+([0-9][0-9A-Za-z._-]{3,})", data):
        print("  version string:", m.group(1).decode("ascii", "replace"))
    try:
        stock = extract_option_rom(data, str(path))
    except SystemExit as exc:
        print("  extract_option_rom FAILED:", exc)
        return 1
    print(f"  Option ROM: {len(stock)} bytes sha256={sha256_hex(stock)} ({describe_stock_rom(sha256_hex(stock))})")
    toks = None
    try:
        toks = parse_bit_tokens(stock)
        print("  BIT tokens: " + ", ".join(f"0x{k:02x}(ver={v},size={s},ptr=0x{p:x})" for k, (v, s, p) in sorted(toks.items())))
        for tid, nm in ((0x54, "TMDS"), (0x55, "DISPLAY"), (0x64, "DP")):
            print(f"  token {nm} (0x{tid:02x}): " + ("present" if tid in toks else "MISSING"))
    except SystemExit as exc:
        print("  BIT parse FAILED:", exc)
    for fn, nm in ((lambda: find_tmds_table(stock), "TMDS table"),
                   (lambda: find_dp_table(stock), "DP table"),
                   (lambda: find_dcb_and_connector(stock), "DCB/Connector")):
        try:
            print(f"  {nm}:", fn())
        except SystemExit as exc:
            print(f"  {nm} FAILED:", exc)
    if toks and all(k in toks for k in (0x54, 0x55, 0x64)):
        print("  BIT token data bytes: tmds=%s disp=%s dp=%s" % (
            stock[toks[0x54][2]:toks[0x54][2] + 6].hex(),
            stock[toks[0x55][2]:toks[0x55][2] + 8].hex(),
            stock[toks[0x64][2]:toks[0x64][2] + 6].hex()))
    print("  TMDS magic hits:", [hex(x) for x in find_all(stock, TMDS_TABLE_MAGIC)])
    print("  DISPLAY magic hits:", [hex(x) for x in find_all(stock, DISPLAY_TABLE_MAGIC)])
    print("  DP magic hits:", [hex(x) for x in find_all(stock, DP_TABLE_MAGIC)])
    print("  PADCTL pattern sites:", len(find_all(stock, PADCTL_PATTERN)))
    for old_hex, new_hex, label in GPIO_HPD_PATCHES:
        print(f"  GPIO {label}: exact_stock={len(find_all(stock, bytes.fromhex(old_hex)))} patched={len(find_all(stock, bytes.fromhex(new_hex)))}")
    print("  checksum segments:", " ".join(f"[0x{a:x},0x{b:x})" for a, b in checksum_segments(stock)))
    try:
        rom, report = build(stock)
        out_sha = sha256_hex(bytes(rom))
        print(f"  build OK: patched={report['patched']} already={report['already']} "
              f"output sha256={out_sha} - {describe_output(out_sha)}")
        for w in report["warnings"]:
            print("  warning:", w)
    except SystemExit as exc:
        print("  build FAILED:", exc)
    print("  (diagnose is read-only; send this output with the VBIOS dump to add support for a new brand/layout)")
    return 0


def main() -> int:
    here = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("input", nargs="?", type=Path,
                    help="stock CMP 30HX VBIOS dump (full dump, 327,168 B Option ROM, raw flash-window dump "
                         "or an already-patched override)")
    ap.add_argument("-o", "--output", type=Path, default=here / "30hx-display-override-final.rom")
    ap.add_argument("--save-stock", type=Path, default=None,
                    help="also save the normalised 327,168-byte stock Option ROM here, e.g. "
                         "C:\\ProgramData\\cmp-display\\vbios.rom, so later installs need neither "
                         "the original dump file nor a VBIOS capture reboot")
    ap.add_argument("--check", action="store_true",
                    help="only check that the input is a supported 30HX VBIOS (patch in memory, do not write)")
    ap.add_argument("--display-only", action="store_true",
                    help="conservative fallback: patch display tables only (8e958d28...), keep stock DP before_lt/PROG/P-State")
    ap.add_argument("--with-40hx-clocks", action="store_true",
                    help="compatibility flag; PROG/P-State restoration is enabled by default")
    ap.add_argument("--with-40hx-dp-script", action="store_true",
                    help="compatibility flag; DP before_lt script restoration is enabled by default")
    ap.add_argument("--no-40hx-clocks", action="store_true",
                    help="omit PROG/P-State restoration (display tables + DP before_lt only)")
    ap.add_argument("--no-40hx-dp-script", action="store_true",
                    help="omit DP before_lt restoration (display tables + PROG/P-State only)")
    ap.add_argument("--diagnose", action="store_true",
                    help="read-only structural report (anchors, GPIO/PADCTL matches, build result/errors) for "
                         "other-brand 30HX VBIOS such as Colorful")
    args = ap.parse_args()
    src = args.input
    if src is None:
        for cand in (here / "30hx-stock-90.16.58.00.21.rom", Path.cwd() / "30hx-stock-90.16.58.00.21.rom"):
            if cand.exists():
                src = cand
                break
    if src is None:
        ap.error("stock VBIOS input not given and 30hx-stock-90.16.58.00.21.rom not found")
    if args.diagnose:
        return cmd_diagnose(src)
    try:
        data = src.read_bytes()
    except OSError as exc:
        raise SystemExit(f"cannot read {src}: {exc}")

    stock = extract_option_rom(data, str(src))
    stock_sha = sha256_hex(stock)
    print(f"input  {src} ({len(data)} bytes): CMP 30HX Option ROM sha256={stock_sha}"
          + f" ({describe_stock_rom(stock_sha)})")
    if args.display_only:
        with_clocks = False
        with_dp_script = False
    else:
        with_clocks = not args.no_40hx_clocks
        with_dp_script = not args.no_40hx_dp_script
    rom, report = build(stock, with_40hx_clocks=with_clocks, with_40hx_dp_script=with_dp_script)
    digest = sha256_hex(bytes(rom))
    already_patched = report["patched"] == 0 and report["already"] > 0
    print("anchors: " + " ".join(f"{k}=0x{v:x}" for k, v in report["anchors"].items()))
    print(f"edits: patched={report['patched']} already={report['already']} "
          f"padctl_sites={report.get('padctl_sites')} checksum_segments_fixed={report['checksums_fixed']}")
    for w in report["warnings"]:
        print("warning: " + w)
    if args.check:
        print(f"CHECK OK: this VBIOS is supported (patched output sha256={digest}"
              + (", idempotent input" if already_patched else "") + ")")
        return 0
    if args.save_stock is not None:
        if already_patched:
            print("input is already a patched override; --save-stock skipped")
        else:
            args.save_stock.parent.mkdir(parents=True, exist_ok=True)
            args.save_stock.write_bytes(stock)
            print(f"saved stock Option ROM {args.save_stock} ({len(stock)} bytes), SHA-256={stock_sha}")
    args.output.write_bytes(bytes(rom))
    print(f"wrote {args.output} ({len(rom)} bytes), SHA-256={digest}")
    print("output " + describe_output(digest))
    print("Never flash this image to SPI; it is only for the Windows `vbios` registry value.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
