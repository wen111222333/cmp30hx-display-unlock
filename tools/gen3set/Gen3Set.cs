// CMP 30HX Gen3 link setter (Windows RM escape tool, no kernel driver).
//
// Talks to nvlddmkm through \\.\NvAdminDevice (the same RM escape path the
// 40HX tools use) and issues NV2080_CTRL_CMD_BUS_SET_PCIE_SPEED for the
// CMP 30HX (10de:2189).  Intended to run at boot as SYSTEM (scheduled task
// CMP30HX-Gen3Speed) with "--gen 3 --wait 30": it waits for the NVIDIA driver
// to become ready, then asks RM to train the link at PCIe Gen3 (8.0 GT/s).
//
// Build (Windows built-in .NET Framework C# compiler, no SDK needed):
//   C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /optimize+ ^
//       /out:C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe Gen3Set.cs
//
// Usage:
//   CMP30HX-Gen3Set.exe --gen 3 --wait 120    (boot task; exit 0 = Gen3 active)
//   CMP30HX-Gen3Set.exe --status              (print link info, no change)
//
// Robustness:
//  * retries until `--wait` seconds have elapsed (driver/RM not ready yet on a
//    slow boot, GPU not yet attached, ...); the retry interval is adaptive:
//    200 ms for the first 20 s (catch the driver as soon as it appears),
//    500 ms up to 45 s, then 1 s for slow boots;
//  * if the link came up at Gen2 and the first SET(3) does not reach Gen3,
//    bounces through Gen1 (SET(1)) and asks for Gen3 again; if that still
//    fails the original Gen2 speed is restored;
//  * if RM itself reports max=Gen2 / cap=Gen2 (PCIe 2.0 slot, old chipset/CPU
//    or a Gen2-only riser) it fails fast with an explicit message instead of
//    retrying for the whole wait window.
//
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

static class Gen3Set
{
    const uint IOCTL_ENUM = 0x08DE0004;
    const uint IOCTL_ESCAPE = 0x08DE0008;

    const int NVL_HDR = 0x30;
    const int NVADMIN_HDR = 0x0C;
    const int RM_ALLOC_INLINE_HDR = 24;
    const int RM_CONTROL_INLINE_HDR = 20;
    const int RM_ALLOC21_BYTES = 32;
    const int RM_CONTROL54_BYTES = 32;
    const int RM_FREE_BYTES = 16;

    const uint ESC_ALLOC_NVOS21 = 0x05000003;
    const uint ESC_FREE = 0x0500000C;
    const uint ESC_CONTROL = 0x05000024;
    const uint ESC_ALLOC_INLINE = 0x0500002A;
    const uint ESC_CONTROL_INLINE = 0x0500002B;

    const uint NV01_ROOT_CLIENT = 0x00000041;
    const uint NV01_DEVICE_0 = 0x00000080;
    const uint NV20_SUBDEVICE_0 = 0x00002080;

    const uint CMD_GET_ATTACHED_IDS = 0x00000201;
    const uint CMD_GET_ID_INFO = 0x00000202;
    const uint CMD_ATTACH_IDS = 0x00000215;
    const uint CMD_GPU_GET_PCI_INFO = 0x0000021B;
    const uint CMD_BUS_GET_PCI_INFO = 0x20801801;
    const uint CMD_BUS_SET_PCIE_SPEED = 0x20801805;
    const uint CMD_BUS_GET_INFO_V2 = 0x20801823;

    const uint TARGET_DEVID = 0x218910DE; // 10de:2189 CMP 30HX
    const uint INVALID_GPU = 0xFFFFFFFF;
    const uint ATTACH_ALL_IDS = 0x0000FFFF;

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sa, uint disp, uint flags, IntPtr templ);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(IntPtr h, uint code, byte[] inBuf, uint inSize, byte[] outBuf, uint outSize, out uint returned, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);

    static readonly IntPtr INVALID_HANDLE = new IntPtr(-1);

    static string logPath = @"C:\ProgramData\cmp-display\gen3-set.log";
    static bool quiet = false;

    static void Log(string msg)
    {
        string line = "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] " + msg;
        if (!quiet) Console.WriteLine(line);
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(logPath));
            File.AppendAllText(logPath, line + "\r\n");
        }
        catch { }
    }

    static uint U32(byte[] b, int off) { return BitConverter.ToUInt32(b, off); }
    static void Put32(byte[] b, int off, uint v) { BitConverter.GetBytes(v).CopyTo(b, off); }
    static void Put64(byte[] b, int off, ulong v) { BitConverter.GetBytes(v).CopyTo(b, off); }

    class RmLink
    {
        public uint MaxSpeed, MaxWidth, CurSpeed, CurWidth, CapGen, CurrGen, GpuGen;
        public bool SpeedChangesDisabled;
        public override string ToString()
        {
            return string.Format("cur=Gen{0} x{1} max=Gen{2} x{3} cap=Gen{4} curGen={5} gpuGen={6} speedChangesDisabled={7}",
                CurSpeed, CurWidth, MaxSpeed, MaxWidth, CapGen, CurrGen, GpuGen, SpeedChangesDisabled);
        }
    }

    class Session : IDisposable
    {
        public IntPtr handle;
        public uint adapterId;
        public uint hClient;
        public bool usePtrEsc;

        public bool Escape(byte[] nvl)
        {
            byte[] wrapped = new byte[NVADMIN_HDR + nvl.Length];
            Put32(wrapped, 0, adapterId);
            Put32(wrapped, 4, 0);
            Put32(wrapped, 8, (uint)nvl.Length);
            Buffer.BlockCopy(nvl, 0, wrapped, NVADMIN_HDR, nvl.Length);
            uint returned;
            bool ok = DeviceIoControl(handle, IOCTL_ESCAPE, wrapped, (uint)wrapped.Length, wrapped, (uint)wrapped.Length, out returned, IntPtr.Zero);
            if (!ok) return false;
            Buffer.BlockCopy(wrapped, NVADMIN_HDR, nvl, 0, nvl.Length);
            return true;
        }

        static byte[] NewNvl(uint escapeId, int payloadBytes)
        {
            byte[] buf = new byte[NVL_HDR + payloadBytes];
            Put32(buf, 0x00, 0x4E564441); // "NVDA"
            Put32(buf, 0x04, 0x00010002); // v1.2
            Put32(buf, 0x08, (uint)buf.Length);
            Put32(buf, 0x0C, 0x4E562A2A); // "NV**"
            Put32(buf, 0x10, escapeId);
            return buf;
        }

        static int EscResult(byte[] buf) { return (int)U32(buf, 0x2C); }

        public uint Alloc(uint hRoot, uint hParent, uint hNew, uint cls, byte[] par, out uint status)
        {
            status = 0;
            if (!usePtrEsc)
            {
                byte[] pkt = NewNvl(ESC_ALLOC_INLINE, RM_ALLOC_INLINE_HDR + par.Length);
                int p = NVL_HDR;
                Put32(pkt, p + 0x00, hRoot);
                Put32(pkt, p + 0x04, hParent);
                Put32(pkt, p + 0x08, hNew);
                Put32(pkt, p + 0x0C, cls);
                Put32(pkt, p + 0x10, (uint)par.Length);
                Put32(pkt, p + 0x14, 0);
                Buffer.BlockCopy(par, 0, pkt, p + RM_ALLOC_INLINE_HDR, par.Length);
                if (!Escape(pkt)) { status = 0xFFFFFFFF; return 0; }
                if (EscResult(pkt) < 1) { status = 0xFFFFFFFE; return 0; }
                uint outHandle = U32(pkt, p + 0x08);
                status = U32(pkt, p + 0x14);
                Buffer.BlockCopy(pkt, p + RM_ALLOC_INLINE_HDR, par, 0, par.Length);
                if (outHandle == 0 && cls == NV01_ROOT_CLIENT && par.Length >= 4) outHandle = U32(par, 0);
                return outHandle;
            }
            {
                GCHandle pin = GCHandle.Alloc(par, GCHandleType.Pinned);
                try
                {
                    ulong ptr = (ulong)pin.AddrOfPinnedObject().ToInt64();
                    byte[] pkt = NewNvl(ESC_ALLOC_NVOS21, RM_ALLOC21_BYTES);
                    int p = NVL_HDR;
                    Put32(pkt, p + 0x00, hRoot);
                    Put32(pkt, p + 0x04, hParent);
                    Put32(pkt, p + 0x08, hNew);
                    Put32(pkt, p + 0x0C, cls);
                    Put64(pkt, p + 0x10, ptr);
                    Put32(pkt, p + 0x18, 0);
                    Put32(pkt, p + 0x1C, 0);
                    if (!Escape(pkt)) { status = 0xFFFFFFFF; return 0; }
                    if (EscResult(pkt) < 1) { status = 0xFFFFFFFE; return 0; }
                    uint outHandle = U32(pkt, p + 0x08);
                    status = U32(pkt, p + 0x18);
                    if (outHandle == 0 && cls == NV01_ROOT_CLIENT && par.Length >= 4) outHandle = U32(par, 0);
                    return outHandle;
                }
                finally { pin.Free(); }
            }
        }

        public bool Control(uint hObject, uint cmd, byte[] par, out uint status)
        {
            status = 0;
            if (!usePtrEsc)
            {
                byte[] pkt = NewNvl(ESC_CONTROL_INLINE, RM_CONTROL_INLINE_HDR + par.Length);
                int p = NVL_HDR;
                Put32(pkt, p + 0x00, hClient);
                Put32(pkt, p + 0x04, hObject);
                Put32(pkt, p + 0x08, cmd);
                Put32(pkt, p + 0x0C, (uint)par.Length);
                Put32(pkt, p + 0x10, 0);
                Buffer.BlockCopy(par, 0, pkt, p + RM_CONTROL_INLINE_HDR, par.Length);
                if (!Escape(pkt)) { status = 0xFFFFFFFF; return false; }
                if (EscResult(pkt) < 1) { status = 0xFFFFFFFE; return false; }
                status = U32(pkt, p + 0x10);
                Buffer.BlockCopy(pkt, p + RM_CONTROL_INLINE_HDR, par, 0, par.Length);
                return true;
            }
            {
                GCHandle pin = GCHandle.Alloc(par, GCHandleType.Pinned);
                try
                {
                    ulong ptr = (ulong)pin.AddrOfPinnedObject().ToInt64();
                    byte[] pkt = NewNvl(ESC_CONTROL, RM_CONTROL54_BYTES);
                    int p = NVL_HDR;
                    Put32(pkt, p + 0x00, hClient);
                    Put32(pkt, p + 0x04, hObject);
                    Put32(pkt, p + 0x08, cmd);
                    Put32(pkt, p + 0x0C, 0);
                    Put64(pkt, p + 0x10, ptr);
                    Put32(pkt, p + 0x18, (uint)par.Length);
                    Put32(pkt, p + 0x1C, 0);
                    if (!Escape(pkt)) { status = 0xFFFFFFFF; return false; }
                    if (EscResult(pkt) < 1) { status = 0xFFFFFFFE; return false; }
                    status = U32(pkt, p + 0x1C);
                    return true;
                }
                finally { pin.Free(); }
            }
        }

        public void Free(uint hParent, uint hObject)
        {
            if (hClient == 0 || hObject == 0) return;
            byte[] pkt = NewNvl(ESC_FREE, RM_FREE_BYTES);
            int p = NVL_HDR;
            Put32(pkt, p + 0x00, hClient);
            Put32(pkt, p + 0x04, hParent);
            Put32(pkt, p + 0x08, hObject);
            Put32(pkt, p + 0x0C, 0);
            Escape(pkt);
        }

        public void Dispose()
        {
            if (hClient != 0)
            {
                byte[] zero = new byte[4];
                bool saved = usePtrEsc;
                // free the root client object itself
                byte[] pkt = NewNvl(ESC_FREE, RM_FREE_BYTES);
                int p = NVL_HDR;
                Put32(pkt, p + 0x00, hClient);
                Put32(pkt, p + 0x04, hClient);
                Put32(pkt, p + 0x08, hClient);
                Put32(pkt, p + 0x0C, 0);
                Escape(pkt);
                usePtrEsc = saved;
                hClient = 0;
            }
            if (handle != IntPtr.Zero && handle != INVALID_HANDLE) CloseHandle(handle);
            handle = IntPtr.Zero;
        }
    }

    static List<uint> EnumAdapters(IntPtr h)
    {
        List<uint> ids = new List<uint>();
        foreach (uint mode in new uint[] { 1, 2 }) // WDDM, TCC
        {
            byte[] buf = new byte[0x88];
            Put32(buf, 0, mode);
            uint returned;
            if (!DeviceIoControl(h, IOCTL_ENUM, buf, (uint)buf.Length, buf, (uint)buf.Length, out returned, IntPtr.Zero)) continue;
            uint count = U32(buf, 4);
            if (count > 32) count = 32;
            for (uint i = 0; i < count; i++)
            {
                uint id = U32(buf, (int)(8 + i * 4));
                if (id != 0 && !ids.Contains(id)) ids.Add(id);
            }
        }
        return ids;
    }

    static Session OpenSession(IntPtr h, uint adapterId)
    {
        Session s = new Session();
        s.handle = h;
        s.adapterId = adapterId;
        byte[] rootParams = new byte[4];
        uint st;
        uint hClient = s.Alloc(0, 0, 0, NV01_ROOT_CLIENT, rootParams, out st);
        if ((hClient == 0 || st != 0) && !s.usePtrEsc)
        {
            s.usePtrEsc = true;
            rootParams = new byte[4];
            hClient = s.Alloc(0, 0, 0, NV01_ROOT_CLIENT, rootParams, out st);
        }
        if (hClient == 0 || st != 0)
        {
            Log(string.Format("adapter 0x{0:x}: NV01_ROOT_CLIENT alloc failed (status=0x{1:x})", adapterId, st));
            return null;
        }
        s.hClient = hClient;
        return s;
    }

    static RmLink ParseLink(byte[] buf)
    {
        RmLink l = new RmLink();
        uint caps = U32(buf, 8);
        uint sta = U32(buf, 16);
        uint gen = U32(buf, 24);
        l.MaxSpeed = caps & 0xF;
        l.MaxWidth = (caps >> 4) & 0x3F;
        l.CurSpeed = (sta >> 16) & 0xF;
        l.CurWidth = (sta >> 20) & 0x3F;
        l.CapGen = ((gen >> 12) & 0xF) + 1;
        l.CurrGen = ((gen >> 16) & 0xF) + 1;
        l.GpuGen = ((gen >> 20) & 0xF) + 1;
        l.SpeedChangesDisabled = (gen & (1u << 24)) != 0;
        return l;
    }

    static bool QueryLink(Session s, uint hSub, out RmLink link)
    {
        link = null;
        byte[] buf = new byte[4 + 0x34 * 8];
        Put32(buf, 0, 3);
        Put32(buf, 4, 0x03);   // PCIE_GPU_LINK_CAPS
        Put32(buf, 12, 0x07);  // PCIE_GPU_LINK_CTRL_STATUS
        Put32(buf, 20, 0x2D);  // PCIE_GEN_INFO
        uint st;
        if (!s.Control(hSub, CMD_BUS_GET_INFO_V2, buf, out st) || st != 0) return false;
        link = ParseLink(buf);
        return true;
    }

    // Target match: Gen3 target accepts Gen3..Gen6 (4.0+ also satisfies it);
    // Gen2 target requires exactly Gen2 (2.5 GT/s), so "--gen 2" can also
    // step a link that is currently Gen3 down to Gen2.
    static bool AtTarget(uint targetGen, uint curSpeed)
    {
        if (curSpeed < 1 || curSpeed > 6) return false;
        if (targetGen == 2) return curSpeed == 2;
        return curSpeed >= targetGen;
    }

    // One attempt across all adapters.  Returns: 1 = target Gen reached,
    // 0 = retry later (driver not ready / no GPU), -1 = hard failure,
    // 2 = read-only status reported.
    static int TryOnce(uint targetGen, bool readOnly, out string detail)
    {
        detail = "";
        IntPtr h = CreateFileW(@"\\.\NvAdminDevice", 0x80000000u | 0x40000000u, 1u | 2u, IntPtr.Zero, 3u, 0, IntPtr.Zero);
        if (h == INVALID_HANDLE || h == IntPtr.Zero)
        {
            detail = "NvAdminDevice not available (driver not ready)";
            return 0;
        }
        try
        {
            List<uint> adapters = EnumAdapters(h);
            if (adapters.Count == 0)
            {
                detail = "no NVIDIA adapter reported by NvAdminDevice";
                return 0;
            }
            bool sawGpu = false;
            foreach (uint adapterId in adapters)
            {
                Session s = OpenSession(h, adapterId);
                if (s == null) continue;
                try
                {
                    byte[] idsBuf = new byte[128];
                    uint st;
                    s.Control(s.hClient, CMD_GET_ATTACHED_IDS, idsBuf, out st);
                    List<uint> gpuIds = new List<uint>();
                    for (int i = 0; i < 32 && (i + 1) * 4 <= idsBuf.Length; i++)
                    {
                        uint id = U32(idsBuf, i * 4);
                        if (id == INVALID_GPU || id == 0) break;
                        gpuIds.Add(id);
                    }
                    if (st != 0 || gpuIds.Count == 0)
                    {
                        byte[] att = new byte[132];
                        Put32(att, 0, ATTACH_ALL_IDS);
                        Put32(att, 4, INVALID_GPU);
                        s.Control(s.hClient, CMD_ATTACH_IDS, att, out st);
                        idsBuf = new byte[128];
                        s.Control(s.hClient, CMD_GET_ATTACHED_IDS, idsBuf, out st);
                        gpuIds.Clear();
                        for (int i = 0; i < 32 && (i + 1) * 4 <= idsBuf.Length; i++)
                        {
                            uint id = U32(idsBuf, i * 4);
                            if (id == INVALID_GPU || id == 0) break;
                            gpuIds.Add(id);
                        }
                    }
                    for (int idx = 0; idx < gpuIds.Count; idx++)
                    {
                        uint gpuId = gpuIds[idx];
                        byte[] idBuf = new byte[40];
                        Put32(idBuf, 0, gpuId);
                        if (!s.Control(s.hClient, CMD_GET_ID_INFO, idBuf, out st) || st != 0) continue;
                        uint devInst = U32(idBuf, 8);
                        uint subInst = U32(idBuf, 12);
                        uint hDev = (uint)(0x10000001 + idx);
                        uint hSub = (uint)(0x20000001 + idx);
                        byte[] devPar = new byte[56];
                        Put32(devPar, 0, devInst);
                        Put32(devPar, 4, s.hClient);
                        uint allocSt;
                        uint gotDev = s.Alloc(s.hClient, s.hClient, hDev, NV01_DEVICE_0, devPar, out allocSt);
                        if (gotDev == 0 || allocSt != 0) continue;
                        byte[] subPar = new byte[4];
                        Put32(subPar, 0, subInst);
                        uint gotSub = s.Alloc(s.hClient, hDev, hSub, NV20_SUBDEVICE_0, subPar, out allocSt);
                        if (gotSub == 0 || allocSt != 0)
                        {
                            s.Free(s.hClient, hDev);
                            continue;
                        }
                        try
                        {
                            byte[] pciBuf = new byte[16];
                            if (!s.Control(hSub, CMD_BUS_GET_PCI_INFO, pciBuf, out st) || st != 0) continue;
                            uint devId = U32(pciBuf, 0);
                            if (devId != TARGET_DEVID) continue;
                            sawGpu = true;

                            RmLink link;
                            if (!QueryLink(s, hSub, out link))
                            {
                                detail = "link query failed";
                                continue;
                            }
                            detail = link.ToString();
                            if (readOnly)
                            {
                                if (link.CurSpeed >= 3 && link.CurSpeed <= 6) return 1;
                                return 2;
                            }
                            // Gen3 target: any trained speed >= Gen3 counts as reached.
                            // Gen2 target: only Gen2 itself counts (so an explicit
                            // --gen 2 also downgrades a link that is currently Gen3).
                            if (AtTarget(targetGen, link.CurSpeed))
                            {
                                detail = "already at target: " + link.ToString();
                                return 1;
                            }
                            if (link.SpeedChangesDisabled)
                            {
                                detail = "speedChangesDisabled=true: " + link.ToString();
                                return -1;
                            }
                            // Hardware / slot limit: RM itself says this link tops out
                            // below Gen3 (e.g. a PCIe 2.0 chipset slot, old CPU or a
                            // Gen2 mining riser).  No amount of retrying can help.
                            if (link.MaxSpeed >= 1 && link.MaxSpeed < targetGen && link.CapGen < targetGen)
                            {
                                detail = string.Format(
                                    "RM reports max=Gen{0} / cap=Gen{1} on this boot: RM currently sees the link as Gen{0}-only (possible causes: slot/chipset/riser limit, BIOS PCIe speed setting, OR the EFI Gen3 stage did not run - old single-stage EFI / GEN3.CFG=0 / missing DISPLAY.EFI; check the EFI log for FLR=gen3-stage / POST_GEN3 / gpu_tls=true before blaming the slot), so Gen{2} cannot be requested: {3}",
                                    link.MaxSpeed, link.CapGen, targetGen, link.ToString());
                                return -1;
                            }
                            byte[] setBuf = new byte[4];
                            Put32(setBuf, 0, targetGen);
                            uint setSt;
                            string stage = "";
                            if (targetGen == 3 && link.CurSpeed == 1)
                            {
                                // Step through Gen2 first (same order as the proven
                                // 40HX Gen3 helper); direct Gen1->Gen3 requests are
                                // more likely to be answered with transient 0x56.
                                byte[] midBuf = new byte[4];
                                Put32(midBuf, 0, 2);
                                uint midSt;
                                s.Control(hSub, CMD_BUS_SET_PCIE_SPEED, midBuf, out midSt);
                                Thread.Sleep(150);
                                stage = string.Format(" [stage Gen2 status=0x{0:x}]", midSt);
                            }
                            s.Control(hSub, CMD_BUS_SET_PCIE_SPEED, setBuf, out setSt);
                            Thread.Sleep(200);
                            RmLink after;
                            bool okQ = QueryLink(s, hSub, out after);
                            string bounce = "";
                            bool reached = okQ && AtTarget(targetGen, after.CurSpeed);
                            if (!reached && targetGen == 3 && (link.CurSpeed == 2 || (okQ && after != null && after.CurSpeed == 2)))
                            {
                                // Link is at Gen2 (before or after the staged request);
                                // RM can reject Gen3 with 0x40 or leave it at Gen2.
                                // Bounce through Gen1 first, then ask for Gen3 again.
                                byte[] b1 = new byte[4];
                                Put32(b1, 0, 1);
                                uint st1;
                                s.Control(hSub, CMD_BUS_SET_PCIE_SPEED, b1, out st1);
                                Thread.Sleep(300);
                                s.Control(hSub, CMD_BUS_SET_PCIE_SPEED, setBuf, out setSt);
                                Thread.Sleep(250);
                                okQ = QueryLink(s, hSub, out after);
                                reached = okQ && AtTarget(targetGen, after.CurSpeed);
                                bounce = string.Format(" [bounce Gen1: SET(1) status=0x{0:x}, SET(3) status=0x{1:x}]", st1, setSt);
                                if (!reached)
                                {
                                    // Do not leave the link slower than we found it.
                                    byte[] b2 = new byte[4];
                                    Put32(b2, 0, 2);
                                    uint st2;
                                    s.Control(hSub, CMD_BUS_SET_PCIE_SPEED, b2, out st2);
                                    Thread.Sleep(150);
                                    okQ = QueryLink(s, hSub, out after);
                                    bounce += string.Format(" [restore Gen2 status=0x{0:x}]", st2);
                                }
                            }
                            detail = string.Format("SET_PCIE_SPEED({0}) status=0x{1:x}{2}; before [{3}] after [{4}]{5}",
                                targetGen, setSt, stage, link.ToString(), okQ ? after.ToString() : "query failed", bounce);
                            if (reached)
                                return 1;
                            if (setSt == 0 && okQ && AtTarget(targetGen, after.CurSpeed))
                                return 1;
                            return 0; // retry later
                        }
                        finally
                        {
                            s.Free(hDev, hSub);
                            s.Free(s.hClient, hDev);
                        }
                    }
                    if (!sawGpu) detail = "CMP 30HX (10de:2189) not found in RM yet";
                }
                finally
                {
                    s.Dispose();
                }
            }
            return 0;
        }
        finally
        {
            CloseHandle(h);
        }
    }

    static int Main(string[] args)
    {
        uint targetGen = 3;
        int waitSec = 30;
        bool statusOnly = false;
        bool fallbackGen2 = false;
        for (int i = 0; i < args.Length; i++)
        {
            string a = args[i];
            if (a == "--gen" && i + 1 < args.Length) uint.TryParse(args[++i], out targetGen);
            else if (a == "--fallback-gen2") fallbackGen2 = true;
            else if (a == "--wait" && i + 1 < args.Length) int.TryParse(args[++i], out waitSec);
            else if (a == "--quiet") quiet = true;
            else if (a == "--status") statusOnly = true;
            else if (a == "--log" && i + 1 < args.Length) logPath = args[++i];
        }
        if (targetGen < 2) targetGen = 2;
        if (targetGen > 3) targetGen = 3;
        if (waitSec < 0) waitSec = 0;

        DateTime deadline = DateTime.UtcNow.AddSeconds(waitSec);
        DateTime phaseStart = DateTime.UtcNow;
        int attempt = 0;
        string detail;
        string lastDetail = null;
        int failsAtTarget = 0;
        while (true)
        {
            attempt++;
            int r = TryOnce(targetGen, statusOnly, out detail);
            if (r == 1)
            {
                Log(string.Format("{0}Gen{1} active (attempt {2}): {3}", statusOnly ? "STATUS: " : "OK ", targetGen, attempt, detail));
                return 0;
            }
            if (r < 0)
            {
                // Gen3 is not possible on this slot/chipset/riser: fall back to Gen2
                // (about 6 GB/s) when --fallback-gen2 was requested.
                if (fallbackGen2 && !statusOnly && targetGen == 3)
                {
                    Log(string.Format("Gen3 not possible ({0}); falling back to Gen2", detail));
                    targetGen = 2;
                    deadline = DateTime.UtcNow.AddSeconds(Math.Min(waitSec, 15));
                    phaseStart = DateTime.UtcNow;
                    attempt = 0;
                    lastDetail = null;
                    failsAtTarget = 0;
                    continue;
                }
                Log(string.Format("FAILED: {0}", detail));
                return 1;
            }
            if (statusOnly)
            {
                Log(string.Format("STATUS: not Gen{0} yet: {1}", targetGen, detail));
                return 2;
            }
            if (DateTime.UtcNow >= deadline)
            {
                if (fallbackGen2 && targetGen == 3 && failsAtTarget == 0)
                {
                    // Gen3 did not train in time (e.g. this slot/riser only reaches Gen2
                    // but RM did not report a hard cap): try Gen2 before giving up.
                    Log(string.Format("Gen3 not reached in time ({0}); falling back to Gen2", detail));
                    targetGen = 2;
                    failsAtTarget = 1;
                    deadline = DateTime.UtcNow.AddSeconds(Math.Min(waitSec, 15));
                    phaseStart = DateTime.UtcNow;
                    attempt = 0;
                    lastDetail = null;
                    continue;
                }
                Log(string.Format("FAILED: Gen{0} not reached after {1}s ({2} attempts): {3}", targetGen, waitSec, attempt, detail));
                return 1;
            }
            if (attempt == 1 || detail != lastDetail || attempt % 10 == 0)
                Log(string.Format("waiting for Gen{0} (attempt {1}): {2}", targetGen, attempt, detail));
            lastDetail = detail;
            double elapsed = (DateTime.UtcNow - phaseStart).TotalSeconds;
            int retryMs = elapsed < 20 ? 200 : (elapsed < 45 ? 500 : 1000);
            Thread.Sleep(retryMs);
        }
    }
}
