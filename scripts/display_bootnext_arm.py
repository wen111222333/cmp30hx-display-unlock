#!/usr/bin/env python3
r"""Re-arm (or clear) the one-shot UEFI BootNext entry for the CMP 30HX display EFI.

The MSI H81M-E33 V6.8 firmware rewrites BootOrder after a BootNext boot, so
the display EFI slot (description "CMP30HX NOFLR Display", \EFI\30HX\BOOTX64.EFI)
is kept OUT of BootOrder and scheduled as a one-shot BootNext each boot by the
SYSTEM startup task.  The firmware consumes BootNext once; the task re-arms it.

Usage:
    python display_bootnext_arm.py             # arm next boot (used by task)
    python display_bootnext_arm.py --uninstall # clear BootNext and drop our slots
"""
import argparse
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import uefi_boot_helper as h  # noqa: E402

DESC = "CMP30HX NOFLR Display"
EFI_PATH = r"\EFI\30HX\BOOTX64.EFI"
# Other one-shot slots created during development that also point at
# \EFI\30HX\BOOTX64.EFI; treated as ours and removed from BootOrder.
LEGACY_PREFIXES = ("CMP30HX NOFLR", "P6-", "CMP30HX Gen2 Display Test")


def our_slots():
    ours = set()
    for i in range(16):
        raw = h.read_var(f"Boot{i:04X}")
        if raw is None:
            continue
        try:
            _, desc, _ = h.parse_load_option(raw)
        except Exception:
            continue
        if desc == DESC or any(desc.startswith(p) or desc == p for p in LEGACY_PREFIXES):
            ours.add(i)
    return ours


def read_order():
    raw = h.read_var("BootOrder")
    return list(struct.unpack(f"<{len(raw) // 2}H", raw)) if raw else []


def arm():
    order = read_order()
    ours = our_slots()
    slot = None
    for i in sorted(ours):
        raw = h.read_var(f"Boot{i:04X}")
        try:
            _, desc, _ = h.parse_load_option(raw)
        except Exception:
            continue
        if desc == DESC:
            slot = i
            break
    if slot is None:
        free = [c for c in range(16) if h.read_var(f"Boot{c:04X}") is None]
        if not free:
            raise RuntimeError("no free BootXXXX slot")
        slot = free[0]
        node = h.find_esp_hd_node()
        h.write_var(f"Boot{slot:04X}", h.build_load_option(node, DESC, EFI_PATH))
        ours.add(slot)
        action = "created"
    else:
        action = "reused"

    new_order = [x for x in order if x not in ours]
    if new_order != order:
        h.write_var("BootOrder", struct.pack(f"<{len(new_order)}H", *new_order))

    h.write_var("BootNext", struct.pack("<H", slot))
    bn = h.read_var("BootNext")
    if bn is None or len(bn) != 2 or struct.unpack("<H", bn)[0] != slot:
        raise RuntimeError("BootNext readback failed")
    order2 = read_order()
    if any(x in order2 for x in ours):
        raise RuntimeError("one-shot slot still in BootOrder after cleanup")
    print("ARMED BootNext=Boot%04X (%s, %s); BootOrder=%s"
          % (slot, action, DESC, "/".join("Boot%04X" % x for x in order2)))


def uninstall():
    order = read_order()
    ours = our_slots()
    bn = h.read_var("BootNext")
    if bn and len(bn) == 2:
        cur = struct.unpack("<H", bn)[0]
        if cur in ours:
            h.write_var("BootNext", b"")
    new_order = [x for x in order if x not in ours]
    if new_order != order:
        h.write_var("BootOrder", struct.pack(f"<{len(new_order)}H", *new_order))
    print("CLEARED BootNext/our slots; BootOrder=%s"
          % "/".join("Boot%04X" % x for x in new_order))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--uninstall", action="store_true")
    args = ap.parse_args()
    h.enable_sysenv_priv()
    if args.uninstall:
        uninstall()
    else:
        arm()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
