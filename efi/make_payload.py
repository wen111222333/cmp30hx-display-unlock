#!/usr/bin/env python3
"""Build the CMP 30HX (TU116) V67 payloads (64,000 bytes each).

--display (default): the 5-write TU116 four-d27 "short terminal" payload used
by the NOFLR display EFI.  Write chain (in order):
    0x000210E0 = 0xFFFFFFFF   DEBUGCTRL_PLM open
    0x000210DC = 0xFFFFFFFF   FLOORSWEEP_PLM open
    0x008403C4 = 0x000000FF   SEC2 RESET_PLM open (lets the host reset SEC2)
    0x001FA828 = 0x00000000   WPR2_HI down
    0x001FA824 = 0x1FFFFE00   WPR2_LO down

--gen3: the 4-write TU116 four-d27 payload used by the EFI Gen3 stage (same
layout as the standard TU11x four-plm payload).  Write chain:
    0x000210E0 = 0xFFFFFFFF   DEBUGCTRL_PLM open
    0x000210DC = 0xFFFFFFFF   FLOORSWEEP_PLM open
    0x00088AB4 = 0xFFFFFFFF   XVE_B_PLM open (Gen3 XVE/XP policy)
    0x0008E1B0 = 0xFFFFFFFF   XP3G_PLM0 open (XP3G Gen3 policy)
followed by the full stock D27 tail (0xCBD -> 0x1CDD -> 0x7EC6).

The standard TU116 four-d27 grammar only holds 4 write frames.  For the
5th write the terminal frame moves to DMEM 0xFFB0, so the stock D27 tail
(0xCBD -> 0x1CDD -> 0x7EC6 with slots up to T+0x54 = 0x10004) would run
past the 64 KiB DMEM top. 0xCBD only does `mov r10, r0`, which 0xD27 already
did (`mov r10, r0` before its epilogue), so the terminal is shortened to
0xD27 -> 0x1CDD -> 0x7EC6 with slots at T+0x2C / T+0x38 / T+0x3C. 0x1CDD
is then entered with sp = 0xFFEC, exactly the stack address it used in the
field-proven 4-write four-d27 payload.

Layout matches falcgen's synth_four_tu11x_terminal() for the entry/carrier
frames (fill 0x4A7, entry frame at DMEM 0xFF38, carrier frames 0xFF50+0x18k,
terminal frame at 0xFF50+0x18*(n-1)), with the short D27 terminal above.

Verified output SHA-256:
    46d7e34c6a2ff5f496b6454a0fdc9118231e5860efe6784965d2da25674be267
"""
import argparse
import hashlib
import struct
import sys
from pathlib import Path

SIZE = 0xFA00
FILL = 0x4A7
TARGET_SHA256 = "46d7e34c6a2ff5f496b6454a0fdc9118231e5860efe6784965d2da25674be267"
TARGET_SHA256_GEN3 = "56e5addb843e5562db9fa7b6dade7b2badea08b4d03822bccabcd09c26ced9d8"

DISPLAY_WRITES = [
    (0x000210E0, 0xFFFFFFFF),  # DEBUGCTRL_PLM
    (0x000210DC, 0xFFFFFFFF),  # FLOORSWEEP_PLM
    (0x008403C4, 0x000000FF),  # SEC2 RESET_PLM
    (0x001FA828, 0x00000000),  # WPR2_HI down
    (0x001FA824, 0x1FFFFE00),  # WPR2_LO down
]
GEN3_WRITES = [
    (0x000210E0, 0xFFFFFFFF),  # DEBUGCTRL_PLM
    (0x000210DC, 0xFFFFFFFF),  # FLOORSWEEP_PLM
    (0x00088AB4, 0xFFFFFFFF),  # XVE_B_PLM
    (0x0008E1B0, 0xFFFFFFFF),  # XP3G_PLM0
]


def build(writes, full_d27=False):
    n = len(writes)
    if full_d27:
        if not 1 <= n <= 4:
            raise SystemExit("the full-D27 grammar handles 1..4 writes (4 = max before DMEM top)")
    elif not 1 <= n <= 5:
        raise SystemExit("the short-D27 grammar handles 1..5 writes (5 = max before DMEM top)")
    p = bytearray(struct.pack("<I", FILL) * (SIZE // 4))

    def put(off, value):
        if off + 4 > SIZE:
            raise SystemExit(f"write {off:#x} exceeds payload size")
        p[off:off + 4] = struct.pack("<I", value & 0xFFFFFFFF)

    put(0x1100, 7)  # f100 restore word

    # Entry frame (field-proven $r3 dispatch pop): r3=canary ptr, r1=V1, r0=A1, pc=write body
    put(0xF938, 0x6140)
    put(0xF940, writes[0][1])
    put(0xF944, writes[0][0])
    put(0xF94C, 0x10B9)

    # Carrier frames for writes 2..N, stride 0x18, each returns to the write body
    for k in range(1, n):
        base = 0xF950 + 0x18 * (k - 1)
        put(base, 0x6140)
        put(base + 8, writes[k][1])
        put(base + 0xC, writes[k][0])
        put(base + 0x14, 0x10B9)

    # Terminal frame: D27 service-release operands
    s = 0xF950 + 0x18 * (n - 1)
    put(s, 0x8E18)      # r3 = first service id
    put(s + 4, 0xC2)    # r2 = second service value
    put(s + 8, 0)       # r1 = second-id << 6 term
    put(s + 0xC, 0)     # r0 (D27 overwrites; dead)
    put(s + 0x14, 0xD27)

    if full_d27:
        # Full stock D27 tail: 0xCBD -> 0x1CDD -> 0x7EC6 (fits with 4 writes;
        # the terminal frame sits at 0xF998 and the tail ends at 0xF9F0).
        put(s + 0x2C, 0)         # D27 epilogue r0 pop
        put(s + 0x38, 0xCBD)     # D27 epilogue pc -> stock tail
        put(s + 0x50, 0x1CDD)    # 0xCBD epilogue -> publisher
        put(s + 0x54, 0x7EC6)    # 0x1CDD return pc -> exit
    else:
        # Short D27 terminal (0xCBD skipped): D27 epilogue r0 pop = 0 -> r10 = 0,
        # then 0x1CDD publishes mailbox0 = 0 and returns through 0x7EC6 (exit).
        put(s + 0x2C, 0)         # D27 epilogue r0 pop
        put(s + 0x38, 0x1CDD)    # D27 epilogue pc -> publisher
        put(s + 0x3C, 0x7EC6)    # 0x1CDD return pc -> exit
    return bytes(p)


def main() -> int:
    here = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-o", "--output", type=Path, default=None)
    ap.add_argument("--gen3", action="store_true", help="build the 4-gate EFI Gen3-stage payload instead of the display payload")
    args = ap.parse_args()
    if args.gen3:
        payload = build(GEN3_WRITES, full_d27=True)
        target = TARGET_SHA256_GEN3
        if args.output is None:
            args.output = here / "v67_gen3.bin"
    else:
        payload = build(DISPLAY_WRITES)
        target = TARGET_SHA256
        if args.output is None:
            args.output = here / "v67_payload.bin"
    digest = hashlib.sha256(payload).hexdigest()
    if digest != target:
        raise SystemExit(f"payload SHA-256 {digest} != pinned {target}")
    args.output.write_bytes(payload)
    print(f"wrote {args.output} ({len(payload)} bytes), SHA-256={digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
