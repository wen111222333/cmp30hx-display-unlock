#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CMP 30HX GPU self-check / FP32 benchmark (Windows, no extra packages).

Uses the CUDA driver API through ctypes (nvcuda.dll) to run a small PTX FP32
FMA kernel (no nvcc / SDK needed), measures sustained FP32 GFLOPS, and prints
a short environment readout:

  - GPU name, SM count, clocks / power / temperature sample while loaded
  - nvcuvid.dll / nvEncodeAPI64.dll presence (NVDEC / NVENC userspace; the
    repo's EFI clears the NVDEC/NVENC/VIDEO disable fuse shadows)
  - BAR1 size from nvidia-smi (an 8 GiB ReBAR BAR1 shows up here when the
    optional REBAR.CFG=1 was effective; without it this card shows a small BAR1)

Usage:
    python bench_gpu.py [seconds]        # default 3 seconds
Exit code: 0 = benchmark ran, 1 = CUDA unavailable / failed.
"""
import ctypes
import os
import re
import subprocess
import sys
import time

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace", line_buffering=True)
except Exception:
    pass

PTX = r"""
.version 7.0
.target sm_75
.address_size 64

.visible .entry fp32_fma_bench(
    .param .u64 out_ptr,
    .param .u32 iters
)
{
    .reg .u64 %rd<5>;
    .reg .u32 %r<9>;
    .reg .f32 %f<10>;
    .reg .pred %p<2>;
    ld.param.u64 %rd1, [out_ptr];
    ld.param.u32 %r1, [iters];
    mov.u32 %r2, %tid.x;
    mov.u32 %r3, %ctaid.x;
    mov.u32 %r4, %ntid.x;
    mad.lo.u32 %r5, %r3, %r4, %r2;
    cvt.rn.f32.u32 %f0, %r5;
    mov.f32 %f1, 0f3F800001;
    mov.f32 %f2, 0f3F7FFFFE;
    mov.f32 %f3, %f0;
    mov.f32 %f4, %f0;
    mov.f32 %f5, %f0;
    mov.f32 %f6, %f0;
    mov.u32 %r6, 0;
$L1:
    fma.rn.f32 %f3, %f3, %f2, %f1;
    fma.rn.f32 %f4, %f4, %f1, %f2;
    fma.rn.f32 %f5, %f5, %f2, %f1;
    fma.rn.f32 %f6, %f6, %f1, %f2;
    fma.rn.f32 %f3, %f3, %f1, %f2;
    fma.rn.f32 %f4, %f4, %f2, %f1;
    fma.rn.f32 %f5, %f5, %f1, %f2;
    fma.rn.f32 %f6, %f6, %f2, %f1;
    add.u32 %r6, %r6, 1;
    setp.lt.u32 %p1, %r6, %r1;
    @%p1 bra $L1;
    add.f32 %f7, %f3, %f4;
    add.f32 %f8, %f5, %f6;
    add.f32 %f7, %f7, %f8;
    mul.wide.u32 %rd2, %r5, 4;
    add.u64 %rd3, %rd1, %rd2;
    st.global.f32 [%rd3], %f7;
    ret;
}
"""

FMAS_PER_ITER = 8
FLOPS_PER_FMA = 2


def run(cmd, timeout=15):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return (p.stdout or "") + (p.stderr or "")
    except Exception:
        return ""


def smi_query():
    smi = os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "nvidia-smi.exe")
    if not os.path.exists(smi):
        return ""
    return run([smi, "--query-gpu=name,clocks.current.sm,clocks.max.sm,pstate,power.draw,power.limit,"
                       "temperature.gpu,utilization.gpu", "--format=csv,noheader"]).strip().splitlines()


def bar1_mib():
    smi = os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "nvidia-smi.exe")
    if not os.path.exists(smi):
        return None
    out = run([smi, "-q", "-d", "MEMORY"])
    m = re.search(r"BAR1 Memory Usage\s*\r?\n\s*Total\s*:\s*(\d+)\s*MiB", out)
    return int(m.group(1)) if m else None


def dll_present(name):
    root = os.environ.get("SystemRoot", r"C:\Windows")
    for cand in (os.path.join(root, "System32", name),
                 os.path.join(root, "SysWOW64", name)):
        if os.path.exists(cand):
            return True
    return False


def main():
    target = 3.0
    if len(sys.argv) > 1:
        try:
            target = max(0.5, float(sys.argv[1]))
        except ValueError:
            pass

    try:
        cu = ctypes.WinDLL("nvcuda.dll")
    except Exception as e:
        print("CUDA driver nvcuda.dll not available:", e)
        return 1

    def chk(name, res):
        if res != 0:
            raise RuntimeError("%s failed: %d" % (name, res))

    mod = None
    ctx = None
    try:
        chk("cuInit", cu.cuInit(0))
        dev = ctypes.c_int(0)
        chk("cuDeviceGet", cu.cuDeviceGet(ctypes.byref(dev), 0))
        name_buf = ctypes.create_string_buffer(128)
        cu.cuDeviceGetName(name_buf, 128, dev)
        gpu_name = name_buf.value.decode("ascii", "replace")
        sm_count = ctypes.c_int(0)
        try:
            # CU_DEVICE_ATTRIBUTE_MULTIPROCESSOR_COUNT = 16
            if cu.cuDeviceGetAttribute(ctypes.byref(sm_count), 16, dev) != 0:
                sm_count.value = 0
        except Exception:
            sm_count.value = 0
        ctx = ctypes.c_void_p()
        chk("cuCtxCreate_v2", cu.cuCtxCreate_v2(ctypes.byref(ctx), 0, dev))
        mod = ctypes.c_void_p()
        ptx_buf = ctypes.create_string_buffer(PTX.encode("ascii"))
        chk("cuModuleLoadData", cu.cuModuleLoadData(ctypes.byref(mod), ctypes.cast(ptx_buf, ctypes.c_void_p)))
        fn = ctypes.c_void_p()
        chk("cuModuleGetFunction", cu.cuModuleGetFunction(ctypes.byref(fn), mod, b"fp32_fma_bench"))

        sms = sm_count.value if sm_count.value > 0 else 24
        grid = sms * 8
        block = 256
        threads = grid * block
        dptr = ctypes.c_uint64(0)
        chk("cuMemAlloc_v2", cu.cuMemAlloc_v2(ctypes.byref(dptr), ctypes.c_size_t(threads * 4)))

        def launch(iters):
            it = ctypes.c_uint32(iters)
            out_arg = ctypes.c_uint64(dptr.value)
            params = (ctypes.c_void_p * 2)()
            params[0] = ctypes.cast(ctypes.byref(out_arg), ctypes.c_void_p)
            params[1] = ctypes.cast(ctypes.byref(it), ctypes.c_void_p)
            res = cu.cuLaunchKernel(fn, grid, 1, 1, block, 1, 1, 0, None, params, None)
            if res != 0:
                raise RuntimeError("cuLaunchKernel failed: %d" % res)

        # Warm-up + estimate one launch duration.
        base_iters = 200000
        t0 = time.perf_counter()
        launch(base_iters)
        chk("cuCtxSynchronize", cu.cuCtxSynchronize())
        t_base = max(time.perf_counter() - t0, 1e-4)
        per_launch_target = max(0.35, min(0.8, target / 4.0))
        scale = per_launch_target / t_base
        iters = int(base_iters * scale)
        iters = max(100000, min(iters, 60000000))
        # measure chosen duration
        t0 = time.perf_counter()
        launch(iters)
        chk("cuCtxSynchronize", cu.cuCtxSynchronize())
        t_one = max(time.perf_counter() - t0, 1e-4)
        if t_one > 0:
            # adjust once more towards ~0.5s per launch
            adj = int(iters * min(4.0, max(0.4, 0.5 / t_one)))
            iters = max(100000, min(adj, 60000000))

        flops_per_launch = threads * iters * FMAS_PER_ITER * FLOPS_PER_FMA
        launches = 0
        total_t = 0.0
        clock_line = ""
        deadline = time.perf_counter() + target
        while launches < 3 or time.perf_counter() < deadline:
            t0 = time.perf_counter()
            launch(iters)
            if launches == 1:
                # sample nvidia-smi while the kernel is still running
                lines = smi_query()
                if lines:
                    clock_line = lines[0]
            chk("cuCtxSynchronize", cu.cuCtxSynchronize())
            total_t += time.perf_counter() - t0
            launches += 1
            if launches > 1000:
                break
        gflops = (flops_per_launch * launches) / max(total_t, 1e-6) / 1e9

        print("CMP 30HX GPU self-check / FP32 benchmark")
        print("Device              : %s" % gpu_name)
        print("SM count            : %d" % (sm_count.value if sm_count.value > 0 else sms))
        print("FP32 throughput     : %.1f GFLOPS (%.2f TFLOPS) | %d launches, %.2f s" % (gflops, gflops / 1000.0, launches, total_t))
        if clock_line:
            print("During load (sample): %s" % clock_line)
        media = []
        for dll, label in (("nvcuvid.dll", "NVDEC"), ("nvEncodeAPI64.dll", "NVENC")):
            media.append("%s %s=%s" % (label, dll, "found" if dll_present(dll) else "missing"))
        print("Media userspace     : %s  (EFI clears NVDEC/NVENC/VIDEO disable fuse shadows)" % " | ".join(media))
        b1 = bar1_mib()
        if b1 is None:
            print("BAR1                : (nvidia-smi BAR1 reading not available)")
        elif b1 >= 1024:
            print("BAR1                : %d MiB total  -> ReBAR active (8 GiB BAR1)" % b1)
        else:
            print("BAR1                : %d MiB total  -> ReBAR not active (REBAR.CFG off, or skipped by EFI/BIOS)" % b1)
        return 0
    except Exception as e:
        print("GPU benchmark failed:", e)
        return 1
    finally:
        try:
            if mod is not None:
                cu.cuModuleUnload(mod)
        except Exception:
            pass
        try:
            if ctx is not None:
                cu.cuCtxDestroy_v2(ctx)
        except Exception:
            pass


if __name__ == "__main__":
    sys.exit(main())
