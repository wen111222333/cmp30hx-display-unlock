#!/usr/bin/env python3
"""Extract the TU116 Booter image from nv-uefi-unlocker's booter_load_tu11x.bin.

The file starts with a BTL1 container:
  magic(u32) version(u32) header14(u32*14) image_len(u32) sig_len(u32)
  image[image_len] sig[sig_len]
For TU116 the fields are: image_len=0xe600, PATCH_LOC=0x8600, sig_len=0x10.
This script writes the raw image to booter_ucode_prod.bin as expected by the
patched cmpunlocker tree. The cmpunlocker loader applies the 16-byte SIG_PROD
patch at 0x8600 itself (constant in app/prepare_assets.py).

Usage:
  python extract_booter_from_btl1.py booter_load_tu11x.bin windows/tools/unlock40x
"""
import hashlib
import struct
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    src = Path(sys.argv[1])
    outdir = Path(sys.argv[2])
    b = src.read_bytes()
    magic, version = struct.unpack_from("<II", b, 0)
    hdr = struct.unpack_from("<14I", b, 8)
    img_len, sig_len = struct.unpack_from("<II", b, 64)
    if magic != 0x314C5442 or version != 1:
        raise SystemExit("not a BTL1 v1 bundle")
    if img_len != 0xE600 or hdr[9] != 0x8600 or hdr[13] != 0x10 or sig_len != 0x10:
        raise SystemExit(
            "unexpected TU116 BTL1 fields: image_len=%#x patch=%#x sig=%#x/%#x"
            % (img_len, hdr[9], hdr[13], sig_len)
        )
    if 72 + img_len + sig_len != len(b):
        raise SystemExit("BTL1 length mismatch")
    image = b[72:72 + img_len]
    sig = b[72 + img_len:72 + img_len + sig_len]
    outdir.mkdir(parents=True, exist_ok=True)
    (outdir / "booter_ucode_prod.bin").write_bytes(image)
    (outdir / "booter_ucode_tu116_sig16.bin").write_bytes(sig)
    print("wrote %s (%d B, sha256 %s)" % (
        outdir / "booter_ucode_prod.bin", len(image), hashlib.sha256(image).hexdigest()))
    print("SIG_PROD16=%s PATCH_LOC=%#x" % (sig.hex(), hdr[9]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
