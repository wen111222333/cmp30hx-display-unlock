// CMP 30HX VBIOS grabber - Windows-side capture (GPU-Z style, no reboot).
//
// Reads the stock VBIOS straight from the GPU's flash window while Windows is
// running, the same way GPU-Z does it: a small signed kernel driver is loaded
// temporarily as service "Cmp30hxVbiosGrab" (inpoutx64.sys, MIT, placed next
// to this exe; see README.md), the GPU's BAR0 is located from its PnP
// resource list, the flash window at BAR0 + 0x300000 (NV_PROM_DATA(i), the
// window the NVIDIA RM driver uses on Turing) is mapped read-only, 1 MiB is
// copied out, and the service is stopped and deleted again.
//
// The card's PCI ROM BAR (config 0x30) is hardwired to zero and the UEFI
// firmware leaves EFI_PCI_IO_PROTOCOL.RomImage/RomSize empty, so this window
// is the only way to read the VBIOS without a reboot.  Nothing is flashed,
// no fuse/OTP is touched and the GPU registers are only read.
//
// Build (Windows built-in .NET Framework 4 x64 C# compiler, no SDK):
//   C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /optimize+ ^
//       /out:VbiosGrab.exe VbiosGrab.cs
//
// Usage:
//   VbiosGrab.exe [--out C:\ProgramData\cmp-display\vbios.rom]
// Exit code 0 = dump written and starts with 55 AA; non-zero = failed
// (the installer then falls back to the one-shot UEFI dumper boot).
//
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using Microsoft.Win32;

static class VbiosGrab
{
    const uint IOCTL_MAP = unchecked((uint)-1673519076);   // 0x9C40201C
    const uint IOCTL_UNMAP = unchecked((uint)-1673519072); // 0x9C402020
    const uint GENERIC_READ = 0x80000000, GENERIC_WRITE = 0x40000000, OPEN_EXISTING = 3;
    const string SVC = "Cmp30hxVbiosGrab";
    const string DRIVER_NAME = "inpoutx64.sys";
    const string DEVICE_PATH = @"\\.\inpoutx64";
    const int PROM_OFF = 0x300000;   // NV_PROM_DATA(0) inside BAR0
    const int DUMP_SIZE = 0x100000;  // 1 MiB flash window
    const uint SC_MANAGER_ALL = 0xF003F, SERVICE_ALL = 0xF01FF;
    const uint SERVICE_KERNEL_DRIVER = 1, SERVICE_DEMAND_START = 3, SERVICE_ERROR_NORMAL = 1, SERVICE_CONTROL_STOP = 1;
    const uint KEY_READ = 0x20019;
    static readonly IntPtr HKEY_LOCAL_MACHINE = new IntPtr(unchecked((int)0x80000002));
    static readonly IntPtr INVALID = new IntPtr(-1);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sa, uint disp, uint flags, IntPtr templ);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(IntPtr h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int ret, IntPtr ov);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr OpenSCManagerW(string machine, string db, uint access);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateServiceW(IntPtr scm, string name, string display, uint access, uint type, uint start, uint err, string bin, string load, IntPtr tag, string deps, string acct, string pwd);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr OpenServiceW(IntPtr scm, string name, uint access);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool StartServiceW(IntPtr svc, int argc, IntPtr argv);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool ControlService(IntPtr svc, uint cmd, IntPtr status);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool DeleteService(IntPtr svc);
    [DllImport("advapi32.dll")] static extern bool CloseServiceHandle(IntPtr h);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    static extern int RegOpenKeyExW(IntPtr hKey, string sub, uint opt, uint sam, out IntPtr outKey);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
    static extern int RegQueryValueExW(IntPtr hKey, string name, IntPtr res, out uint type, byte[] data, ref uint size);
    [DllImport("advapi32.dll")] static extern int RegCloseKey(IntPtr hKey);

    static string Sha256Hex(byte[] data, int len)
    {
        using (SHA256 sha = SHA256.Create())
        {
            byte[] h = sha.ComputeHash(data, 0, len);
            StringBuilder sb = new StringBuilder();
            foreach (byte b in h) sb.Append(b.ToString("x2"));
            return sb.ToString();
        }
    }

    static byte[] ReadRegValue(string subkey, string valueName)
    {
        IntPtr hk;
        if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, subkey, 0, KEY_READ, out hk) != 0) return null;
        try
        {
            uint type, size = 0;
            if (RegQueryValueExW(hk, valueName, IntPtr.Zero, out type, null, ref size) != 0 || size == 0 || size > 0x100000) return null;
            byte[] buf = new byte[size];
            if (RegQueryValueExW(hk, valueName, IntPtr.Zero, out type, buf, ref size) != 0) return null;
            if (size < buf.Length) Array.Resize(ref buf, (int)size);
            return buf;
        }
        finally { RegCloseKey(hk); }
    }

    static List<ulong[]> ParseResourceList(byte[] v)
    {
        // CM_FULL_RESOURCE_DESCRIPTOR (REG_RESOURCE_LIST): Count(4) at 0,
        // InterfaceType(4) at 4 (5 = PCIBus), BusNumber(4) at 8, then
        // CM_PARTIAL_RESOURCE_LIST: Version(2) Revision(2) at 12, Count(4) at
        // 16, then 16-byte CM_PARTIAL_RESOURCE_DESCRIPTOR entries from 20.
        List<ulong[]> list = new List<ulong[]>();
        if (v == null || v.Length < 24) return list;
        if (BitConverter.ToInt32(v, 4) != 5) return list;
        int n = BitConverter.ToInt32(v, 16);
        int off = 20;
        for (int i = 0; i < n && off + 16 <= v.Length; i++, off += 16)
        {
            byte type = v[off];
            ulong start = BitConverter.ToUInt64(v, off + 4);
            uint len = BitConverter.ToUInt32(v, off + 12);
            // 3 = CmResourceTypeMemory, 7 = MemoryLarge, 0x81 seen on some builds
            if ((type == 3 || type == 7 || type == 0x81) && len >= 0x400000 && start >= 0x100000 && start < 0x100000000UL)
            {
                bool dup = false;
                foreach (ulong[] e in list) if (e[0] == start) dup = true;
                if (!dup) list.Add(new ulong[] { start, len });
            }
        }
        return list;
    }

    static List<ulong[]> GetGpuMemoryRanges()
    {
        // Memory BARs of PCI 10de:2189 from the device's LogConf resource list.
        List<ulong[]> list = new List<ulong[]>();
        using (RegistryKey pci = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Enum\PCI"))
        {
            if (pci == null) return list;
            foreach (string dev in pci.GetSubKeyNames())
            {
                if (dev.IndexOf("VEN_10DE&DEV_2189", StringComparison.OrdinalIgnoreCase) < 0) continue;
                using (RegistryKey dk = pci.OpenSubKey(dev))
                {
                    if (dk == null) continue;
                    foreach (string inst in dk.GetSubKeyNames())
                    {
                        string lc = @"SYSTEM\CurrentControlSet\Enum\PCI\" + dev + "\\" + inst + @"\LogConf";
                        foreach (string val in new string[] { "BootConfig", "ConfigVector", "BasicConfigVector" })
                        {
                            byte[] raw = ReadRegValue(lc, val);
                            foreach (ulong[] e in ParseResourceList(raw))
                            {
                                bool dup = false;
                                foreach (ulong[] x in list) if (x[0] == e[0]) dup = true;
                                if (!dup) list.Add(e);
                            }
                        }
                    }
                }
            }
        }
        return list;
    }

    static bool TryRead(IntPtr dev, ulong phys, byte[] data, out string msg)
    {
        msg = "";
        byte[] buf = new byte[32]; // tagPhys32Struct: handle, size, physAddr, mappedPtr
        BitConverter.GetBytes((long)DUMP_SIZE).CopyTo(buf, 8);
        BitConverter.GetBytes((long)(phys + (ulong)PROM_OFF)).CopyTo(buf, 16);
        int ret;
        if (!DeviceIoControl(dev, IOCTL_MAP, buf, 32, buf, 32, out ret, IntPtr.Zero))
        {
            msg = "DeviceIoControl(MAP) failed err=" + Marshal.GetLastWin32Error();
            return false;
        }
        long lin = BitConverter.ToInt64(buf, 24);
        if (lin == 0) { msg = "mapped pointer is null"; return false; }
        try
        {
            Marshal.Copy(new IntPtr(lin), data, 0, DUMP_SIZE);
        }
        finally
        {
            byte[] ub = new byte[32];
            Buffer.BlockCopy(buf, 0, ub, 0, 32);
            int r2;
            DeviceIoControl(dev, IOCTL_UNMAP, ub, 32, ub, 32, out r2, IntPtr.Zero);
        }
        if (data[0] != 0x55 || data[1] != 0xAA)
        {
            msg = string.Format("no ROM signature at 0x{0:x} (got {1:x2} {2:x2})", phys + (ulong)PROM_OFF, data[0], data[1]);
            return false;
        }
        return true;
    }

    static void StopAndDelete(IntPtr svc)
    {
        IntPtr st = Marshal.AllocHGlobal(128);
        try
        {
            ControlService(svc, SERVICE_CONTROL_STOP, st);
            int state = Marshal.ReadInt32(st, 4); // SERVICE_STATUS.dwCurrentState (1 = STOPPED)
            for (int i = 0; i < 20 && state != 1; i++)
            {
                Thread.Sleep(100);
                ControlService(svc, SERVICE_CONTROL_STOP, st);
                state = Marshal.ReadInt32(st, 4);
            }
            DeleteService(svc);
        }
        finally { Marshal.FreeHGlobal(st); }
    }

    static int Main(string[] args)
    {
        string outPath = @"C:\ProgramData\cmp-display\vbios.rom";
        for (int i = 0; i + 1 < args.Length; i++) if (args[i] == "--out") outPath = args[i + 1];
        string sysPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, DRIVER_NAME);
        Console.WriteLine("VBIOSGRAB start (driver " + sysPath + ")");
        if (!File.Exists(sysPath)) { Console.WriteLine("driver file not found"); return 2; }

        List<ulong[]> ranges = GetGpuMemoryRanges();
        Console.WriteLine("GPU BAR0 candidates: " + ranges.Count);
        foreach (ulong[] r in ranges) Console.WriteLine(string.Format("  0x{0:x} len=0x{1:x}", r[0], r[1]));
        if (ranges.Count == 0) { Console.WriteLine("no GPU BAR0 resource found for 10de:2189"); return 6; }

        IntPtr scm = OpenSCManagerW(null, null, SC_MANAGER_ALL);
        IntPtr svc = IntPtr.Zero;
        IntPtr dev = INVALID;
        try
        {
            if (scm == IntPtr.Zero) { Console.WriteLine("OpenSCManager failed err=" + Marshal.GetLastWin32Error()); return 3; }
            svc = CreateServiceW(scm, SVC, SVC, SERVICE_ALL, SERVICE_KERNEL_DRIVER, SERVICE_DEMAND_START, SERVICE_ERROR_NORMAL, sysPath, null, IntPtr.Zero, null, null, null);
            if (svc == IntPtr.Zero)
            {
                int e = Marshal.GetLastWin32Error();
                if (e == 1073)
                {
                    // Leftover from an interrupted run: remove it and create it fresh.
                    IntPtr old = OpenServiceW(scm, SVC, SERVICE_ALL);
                    if (old != IntPtr.Zero)
                    {
                        if (StartServiceW(old, 0, IntPtr.Zero) || Marshal.GetLastWin32Error() == 1056) StopAndDelete(old);
                        else DeleteService(old);
                        CloseServiceHandle(old);
                        Thread.Sleep(300);
                    }
                    svc = CreateServiceW(scm, SVC, SVC, SERVICE_ALL, SERVICE_KERNEL_DRIVER, SERVICE_DEMAND_START, SERVICE_ERROR_NORMAL, sysPath, null, IntPtr.Zero, null, null, null);
                }
                if (svc == IntPtr.Zero) { Console.WriteLine("CreateService failed err=" + Marshal.GetLastWin32Error()); return 3; }
            }
            if (!StartServiceW(svc, 0, IntPtr.Zero))
            {
                int e = Marshal.GetLastWin32Error();
                if (e != 1056) { Console.WriteLine("StartService failed err=" + e); return 4; }
            }
            for (int i = 0; i < 20; i++)
            {
                dev = CreateFileW(DEVICE_PATH, GENERIC_READ | GENERIC_WRITE, 0, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
                if (dev != INVALID) break;
                Thread.Sleep(100);
            }
            if (dev == INVALID) { Console.WriteLine("open " + DEVICE_PATH + " failed err=" + Marshal.GetLastWin32Error()); return 5; }

            byte[] data = new byte[DUMP_SIZE];
            foreach (ulong[] r in ranges)
            {
                string msg;
                if (TryRead(dev, r[0], data, out msg))
                {
                    Console.WriteLine("PROM window at BAR 0x" + r[0].ToString("x") + " head=" + BitConverter.ToString(data, 0, 16));
                    Console.WriteLine("sha256[:0x4FE00]=" + Sha256Hex(data, 0x4FE00));
                    string dir = Path.GetDirectoryName(outPath);
                    if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                    string tmp = outPath + ".tmp";
                    File.WriteAllBytes(tmp, data);
                    if (File.Exists(outPath)) File.Delete(outPath);
                    File.Move(tmp, outPath);
                    Console.WriteLine("VBIOSGRAB OK -> " + outPath + " (" + data.Length + " bytes)");
                    return 0;
                }
                Console.WriteLine("  BAR 0x" + r[0].ToString("x") + ": " + msg);
            }
            Console.WriteLine("VBIOSGRAB FAILED: no PROM window found");
            return 9;
        }
        finally
        {
            if (dev != INVALID) CloseHandle(dev);
            if (svc != IntPtr.Zero)
            {
                try { StopAndDelete(svc); Console.WriteLine("driver service stopped and deleted"); }
                catch (Exception ex) { Console.WriteLine("service cleanup error: " + ex.Message); }
                CloseServiceHandle(svc);
            }
            if (scm != IntPtr.Zero) CloseServiceHandle(scm);
        }
    }
}
