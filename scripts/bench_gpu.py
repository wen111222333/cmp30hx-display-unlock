#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CMP 30HX GPU self-check / FP32 benchmark / stress test (Windows, no extra packages).

Uses the CUDA driver API through ctypes (nvcuda.dll) to run a small PTX FP32
FMA kernel (no nvcc / SDK needed).

  python bench_gpu.py [seconds]          # short FP32 benchmark (default 3 s)
  python bench_gpu.py --stress 60        # sustained load for 60 s: min/max/avg
                                         #   SM clock, power, temperature, util,
                                         #   throttle reasons + PASS/WARN/FAIL
  python bench_gpu.py --stress 60 --json # machine-readable JSON only
  python bench_gpu.py --json             # short benchmark as JSON

The normal benchmark also prints: GPU name, SM count, clocks / power / temperature
sample while loaded, nvcuvid.dll / nvEncodeAPI64.dll presence (NVDEC / NVENC
userspace; the repo's EFI clears the disable fuse shadows) and BAR1 size (an
8 GiB ReBAR BAR1 shows up here when optional REBAR.CFG=1 was effective).

Exit codes: 0 = ok (stress PASS or WARN), 1 = CUDA unavailable / failed or stress FAIL.
"""
import ctypes
import json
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

STRESS_QUERY = ("clocks.current.sm,clocks.max.sm,power.draw,power.limit,temperature.gpu,utilization.gpu,"
                "clocks_event_reasons.active,clocks_event_reasons.sw_power_cap,"
                "clocks_event_reasons.hw_thermal_slowdown,clocks_event_reasons.sw_thermal_slowdown,"
                "clocks_event_reasons.hw_power_brake_slowdown")


def smi_path():
    return os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "nvidia-smi.exe")


def run(cmd, timeout=15):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return (p.stdout or "") + (p.stderr or "")
    except Exception:
        return ""


def smi_query():
    smi = smi_path()
    if not os.path.exists(smi):
        return ""
    return run([smi, "--query-gpu=name,clocks.current.sm,clocks.max.sm,pstate,power.draw,power.limit,"
                       "temperature.gpu,utilization.gpu", "--format=csv,noheader"]).strip().splitlines()


def _num(text, default=None):
    m = re.search(r"-?\d+(?:\.\d+)?", str(text))
    return float(m.group(0)) if m else default


def smi_stress_sample():
    """One CSV line while loaded -> dict, or None."""
    smi = smi_path()
    if not os.path.exists(smi):
        return None
    out = run([smi, "--query-gpu=" + STRESS_QUERY, "--format=csv,noheader"], timeout=10).strip().splitlines()
    if not out:
        return None
    p = [x.strip() for x in out[0].split(",")]
    if len(p) < 11:
        return None

    def idx(marker):
        for i, v in enumerate(p):
            if marker in v:
                return i
        return None

    def pick(i, marker, default=None):
        if i is None:
            return default
        return _num(p[i], default)

    i_act = idx("0x")
    # when the active mask is "0x0..." (no "0x" text) p[6] is still the 7th column
    act = p[6] if len(p) > 6 else ""
    reasons = {
        "sw_power_cap": (p[7] if len(p) > 7 else ""),
        "hw_thermal_slowdown": (p[8] if len(p) > 8 else ""),
        "sw_thermal_slowdown": (p[9] if len(p) > 9 else ""),
        "hw_power_brake_slowdown": (p[10] if len(p) > 10 else ""),
    }
    return {
        "sm_mhz": pick(0, "MHz"),
        "max_sm_mhz": pick(1, "MHz"),
        "power_w": pick(2, "W"),
        "power_limit_w": pick(3, "W"),
        "temp_c": pick(4, None),
        "util_pct": pick(5, "%"),
        "active_mask": act,
        "reasons": reasons,
    }


def bar1_mib():
    smi = smi_path()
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


def parse_args(argv):
    opts = {"seconds": 3.0, "stress": None, "json": False, "interval": 0.5}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            opts["json"] = True
        elif a == "--stress":
            try:
                opts["stress"] = max(2.0, float(argv[i + 1]))
                i += 1
            except Exception:
                raise SystemExit("--stress needs seconds, e.g. --stress 60")
        elif a == "--interval":
            try:
                opts["interval"] = max(0.2, float(argv[i + 1]))
                i += 1
            except Exception:
                raise SystemExit("--interval needs seconds, e.g. --interval 0.5")
        elif a in ("-h", "--help"):
            print(__doc__)
            raise SystemExit(0)
        else:
            try:
                opts["seconds"] = max(0.5, float(a))
            except ValueError:
                pass
        i += 1
    return opts


def main():
    opts = parse_args(sys.argv[1:])
    target = opts["seconds"]
    stress = opts["stress"]
    as_json = opts["json"]
    interval = opts["interval"]

    def emit_json(obj):
        print(json.dumps(obj, ensure_ascii=False, indent=2))

    try:
        cu = ctypes.WinDLL("nvcuda.dll")
    except Exception as e:
        if as_json:
            emit_json({"ok": False, "error": "nvcuda.dll not available: %s" % e})
        else:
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
        launch_target = 0.45 if stress else max(0.35, min(0.8, target / 4.0))
        scale = launch_target / t_base
        iters = int(base_iters * scale)
        iters = max(100000, min(iters, 60000000))
        t0 = time.perf_counter()
        launch(iters)
        chk("cuCtxSynchronize", cu.cuCtxSynchronize())
        t_one = max(time.perf_counter() - t0, 1e-4)
        if t_one > 0:
            adj = int(iters * min(4.0, max(0.4, launch_target / t_one)))
            iters = max(100000, min(adj, 60000000))

        flops_per_launch = threads * iters * FMAS_PER_ITER * FLOPS_PER_FMA

        media = {}
        for dll, label in (("nvcuvid.dll", "NVDEC"), ("nvEncodeAPI64.dll", "NVENC")):
            media[label] = dll_present(dll)
        media_line = " | ".join("%s %s=%s" % (label, dll, "found" if media[label] else "missing")
                                for dll, label in (("nvcuvid.dll", "NVDEC"), ("nvEncodeAPI64.dll", "NVENC")))
        b1 = bar1_mib()

        if stress is not None:
            samples = []
            launches = 0
            t_start = time.perf_counter()
            deadline = t_start + stress
            last_sample = 0.0
            errors = []
            while time.perf_counter() < deadline:
                try:
                    launch(iters)
                    if time.perf_counter() - last_sample >= interval:
                        s = smi_stress_sample()
                        if s:
                            samples.append(s)
                        last_sample = time.perf_counter()
                    chk("cuCtxSynchronize", cu.cuCtxSynchronize())
                    launches += 1
                except Exception as e:
                    errors.append(str(e))
                    break
            elapsed = time.perf_counter() - t_start
            if not samples:
                if as_json:
                    emit_json({"ok": False, "device": gpu_name, "stress": {"seconds": stress, "verdict": "FAIL", "errors": errors}})
                else:
                    print("CMP 30HX GPU stress test: no nvidia-smi samples collected -> FAIL")
                return 1

            def agg(key):
                vals = [s[key] for s in samples if s.get(key) is not None]
                if not vals:
                    return None
                return {"min": round(min(vals), 1), "avg": round(sum(vals) / len(vals), 1), "max": round(max(vals), 1)}

            clock = agg("sm_mhz")
            power = agg("power_w")
            temp = agg("temp_c")
            util = agg("util_pct")
            limit = next((s.get("power_limit_w") for s in samples if s.get("power_limit_w") is not None), None)
            max_sm = next((s.get("max_sm_mhz") for s in samples if s.get("max_sm_mhz") is not None), None)
            active_reasons = {}
            for s in samples:
                for k, v in s.get("reasons", {}).items():
                    if v and v.strip().lower() != "not active":
                        active_reasons[k] = active_reasons.get(k, 0) + 1
            reason_active = [k for k, n in active_reasons.items() if n > 0]
            avg_clk = clock["avg"] if clock else 0.0
            max_t = temp["max"] if temp else 0.0
            hot = any(k in active_reasons for k in ("hw_thermal_slowdown", "sw_thermal_slowdown", "hw_power_brake_slowdown"))

            if len(samples) < 2 or avg_clk < 600 or (temp and temp["max"] >= 95) or any("failed" in e.lower() for e in errors):
                verdict = "FAIL"
            elif (avg_clk < 1500) or hot or (temp and temp["max"] >= 85) or errors:
                verdict = "WARN"
            else:
                verdict = "PASS"

            result = {
                "ok": verdict != "FAIL",
                "device": gpu_name,
                "sm_count": sm_count.value if sm_count.value > 0 else sms,
                "stress": {
                    "seconds": round(elapsed, 1),
                    "launches": launches,
                    "samples": len(samples),
                    "sm_mhz": clock, "max_sm_mhz": max_sm,
                    "power_w": power, "power_limit_w": limit,
                    "temp_c": temp, "util_pct": util,
                    "throttle_active": reason_active,
                    "throttle_counts": active_reasons,
                    "verdict": verdict,
                    "errors": errors,
                },
                "media": media,
                "bar1_mib": b1,
            }
            if as_json:
                emit_json(result)
            else:
                print("CMP 30HX GPU stress test")
                print("Device              : %s" % gpu_name)
                print("SM count            : %d" % result["sm_count"])
                print("Duration            : %.1f s, %d samples, %d launches" % (elapsed, len(samples), launches))
                if clock:
                    print("SM clock (MHz)      : min %.0f / avg %.0f / max %.0f  (max table %s)" % (
                        clock["min"], clock["avg"], clock["max"],
                        ("%.0f" % max_sm) if max_sm else "?"))
                if power:
                    print("Power (W)           : min %.1f / avg %.1f / max %.1f  (limit %s)" % (
                        power["min"], power["avg"], power["max"],
                        ("%.1f" % limit) if limit else "?"))
                if temp:
                    print("Temperature (C)     : min %.0f / avg %.0f / max %.0f" % (temp["min"], temp["avg"], temp["max"]))
                if util:
                    print("Utilization (%%)     : min %.0f / avg %.0f / max %.0f" % (util["min"], util["avg"], util["max"]))
                if reason_active:
                    print("Throttle reasons    : " + ", ".join("%s (x%d)" % (k, active_reasons[k]) for k in reason_active))
                else:
                    print("Throttle reasons    : (none active)")
                print("Media userspace     : %s" % media_line)
                if b1 is not None:
                    print("BAR1                : %d MiB total%s" % (b1, "  -> ReBAR active" if b1 >= 1024 else "  -> ReBAR not active"))
                if errors:
                    print("Errors              : " + "; ".join(errors))
                print("Verdict             : %s" % verdict)
            return 0 if verdict != "FAIL" else 1

        # ---------------- short benchmark ----------------
        launches = 0
        total_t = 0.0
        sample_line = ""
        deadline = time.perf_counter() + target
        while launches < 3 or time.perf_counter() < deadline:
            t0 = time.perf_counter()
            launch(iters)
            if launches == 1:
                lines = smi_query()
                if lines:
                    sample_line = lines[0]
            chk("cuCtxSynchronize", cu.cuCtxSynchronize())
            total_t += time.perf_counter() - t0
            launches += 1
            if launches > 1000:
                break
        gflops = (flops_per_launch * launches) / max(total_t, 1e-6) / 1e9
        result = {
            "ok": True,
            "device": gpu_name,
            "sm_count": sm_count.value if sm_count.value > 0 else sms,
            "gflops": round(gflops, 1),
            "tflops": round(gflops / 1000.0, 2),
            "launches": launches,
            "seconds": round(total_t, 2),
            "sample": sample_line,
            "media": media,
            "bar1_mib": b1,
        }
        if as_json:
            emit_json(result)
        else:
            print("CMP 30HX GPU self-check / FP32 benchmark")
            print("Device              : %s" % gpu_name)
            print("SM count            : %d" % result["sm_count"])
            print("FP32 throughput     : %.1f GFLOPS (%.2f TFLOPS) | %d launches, %.2f s" % (
                gflops, gflops / 1000.0, launches, total_t))
            if sample_line:
                print("During load (sample): %s" % sample_line)
            print("Media userspace     : %s  (EFI clears NVDEC/NVENC/VIDEO disable fuse shadows)" % media_line)
            if b1 is None:
                print("BAR1                : (nvidia-smi BAR1 reading not available)")
            elif b1 >= 1024:
                print("BAR1                : %d MiB total  -> ReBAR active (8 GiB BAR1)" % b1)
            else:
                print("BAR1                : %d MiB total  -> ReBAR not active (REBAR.CFG off, or skipped by EFI/BIOS)" % b1)
        return 0
    except Exception as e:
        if as_json:
            emit_json({"ok": False, "error": str(e)})
        else:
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
