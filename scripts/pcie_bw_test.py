#!/usr/bin/env python3
"""PCIe link-speed sanity check through the CUDA driver API (nvcuda.dll).

Measures pinned host<->device memcpy throughput for a 256 MiB buffer and does
a pattern round-trip integrity check.  Use it to tell which PCIe generation is
actually active after Windows has loaded the NVIDIA driver:

    PCIe 1.x x16 : ~3.2 GB/s practical ceiling (~3.4-3.9 GB/s theoretical)
    PCIe 2.x x16 : ~6.4 GB/s practical ceiling (~6.5-7.0 GB/s theoretical)
    PCIe 3.x x16 : ~12-13 GB/s practical

On the ASUS CMP 30HX test setup the display-unlock EFI + registry profile
(RMPcieLinkSpeed=5) yields Gen3 x16 (about 12.1 GB/s H2D / 12.5 GB/s D2H with
driver 621.72), even though the EFI log's pre-driver LCAP reads 0x00453d02 and
`nvidia-smi -q` prints a misleading `PCIe Generation Current: 1`.

Requires 64-bit Python with ctypes and an installed NVIDIA driver.  No extra
Python packages are needed.
"""
import argparse
import ctypes
import sys
import time

MIB = 1024 * 1024


def load_cuda():
    for path in (r"C:\Windows\System32\nvcuda.dll", "nvcuda.dll"):
        try:
            return ctypes.WinDLL(path)
        except OSError:
            continue
    raise SystemExit("nvcuda.dll not found; is the NVIDIA driver installed?")


def check(rc, what):
    if rc != 0:
        raise SystemExit(f"{what} failed: CUresult={rc}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--size-mib", type=int, default=256, help="buffer size in MiB (default 256)")
    ap.add_argument("--reps", type=int, default=20, help="timed copies per direction (default 20)")
    args = ap.parse_args()

    size = args.size_mib * MIB
    cu = load_cuda()
    check(cu.cuInit(0), "cuInit")
    count = ctypes.c_int(0)
    check(cu.cuDeviceGetCount(ctypes.byref(count)), "cuDeviceGetCount")
    if count.value == 0:
        raise SystemExit("no CUDA device visible")
    dev = ctypes.c_int(0)
    check(cu.cuDeviceGet(ctypes.byref(dev), 0), "cuDeviceGet")
    name = ctypes.create_string_buffer(128)
    cu.cuDeviceGetName(name, 128, dev)
    print(f"CUDA device 0: {name.value.decode(errors='replace')} (count={count.value})")

    ctx = ctypes.c_void_p()
    check(cu.cuCtxCreate_v2(ctypes.byref(ctx), 0, dev), "cuCtxCreate")
    dptr = ctypes.c_uint64(0)
    check(cu.cuMemAlloc_v2(ctypes.byref(dptr), ctypes.c_size_t(size)), "cuMemAlloc")
    hptr = ctypes.c_void_p()
    # 1 = CU_MEMHOSTALLOC_PORTABLE (pinned host memory)
    check(cu.cuMemHostAlloc(ctypes.byref(hptr), ctypes.c_size_t(size), 1), "cuMemHostAlloc")
    try:
        host = (ctypes.c_ubyte * size).from_address(hptr.value)
        for i in range(0, size, 4096):
            host[i] = (i // 4096) & 0xFF
        host[size - 1] = 0xAB

        check(cu.cuMemcpyHtoD_v2(dptr, hptr, ctypes.c_size_t(size)), "H2D")
        ctypes.memset(hptr, 0, size)
        check(cu.cuMemcpyDtoH_v2(hptr, dptr, ctypes.c_size_t(size)), "D2H")
        check(cu.cuCtxSynchronize(), "cuCtxSynchronize")
        ok = all(host[i] == ((i // 4096) & 0xFF) for i in range(0, size, 4096)) and host[size - 1] == 0xAB
        print(f"integrity: round-trip {args.size_mib} MiB pattern {'PASS' if ok else 'FAIL'}")

        for label, fn, call_args in (
            ("H2D", cu.cuMemcpyHtoD_v2, (dptr, hptr, ctypes.c_size_t(size))),
            ("D2H", cu.cuMemcpyDtoH_v2, (hptr, dptr, ctypes.c_size_t(size))),
        ):
            fn(*call_args)
            check(cu.cuCtxSynchronize(), "cuCtxSynchronize")
            t0 = time.perf_counter()
            for _ in range(args.reps):
                fn(*call_args)
            check(cu.cuCtxSynchronize(), "cuCtxSynchronize")
            dt = time.perf_counter() - t0
            gbps = size * args.reps / dt / 1e9
            gbits = gbps * 8
            print(f"{label}: {gbps:.2f} GB/s ({gbits:.1f} Gbit/s) over {args.reps}x{args.size_mib} MiB in {dt:.2f}s")
        if not ok:
            raise SystemExit(1)
    finally:
        cu.cuMemFreeHost(hptr)
        cu.cuMemFree_v2(dptr)
        cu.cuCtxDestroy_v2(ctx)
    return 0


if __name__ == "__main__":
    sys.exit(main())
