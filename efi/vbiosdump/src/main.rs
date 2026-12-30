// CMP 30HX VBIOS dumper UEFI application.
//
// Runs once from the ESP (one-shot BootNext) before Windows.
//
// Why not the PCI ROM BAR: the CMP 30HX (3D controller, no VGA) does not
// implement an expansion ROM BAR (config 0x30 reads back 0 / size 0), and the
// MSI H81 firmware does not fill EFI_PCI_IO_PROTOCOL.RomImage/RomSize either.
//
// What works instead (same path the NVIDIA RM driver uses on Turing, see
// open-gpu-kernel-modules kern_vbios_tu102.c): the GPU exposes the VBIOS flash
// in its own BAR0 register window "NV_PROM_DATA(i)" at BAR0 + 0x300000 + i.
//   1. find the NVIDIA CMP 30HX (10de:2189), its upstream root port and BAR0,
//   2. enable PCI memory decode on the GPU (and root port),
//   3. read 1 MiB from BAR0 + 0x300000 (the flash window, 0x55AA ...),
//   4. restore the command register,
//   5. write the raw dump to \EFI\30HX\VBIOS_RAW.ROM (+ log VBIOSDUMP.TXT).
//
// The Windows setup normalizes the dump into the pinned stock Option ROM and
// continues the normal build + install.  No flash/OTP writes, no GPU register
// writes beyond the PCI command register in config space.
#![no_std]
#![no_main]
extern crate alloc;

use alloc::string::String;
use alloc::vec::Vec;
use core::ffi::c_void;
use core::fmt::Write as _;
use uefi::boot::{self, OpenProtocolAttributes, OpenProtocolParams, ScopedProtocol, SearchType};
use uefi::fs::FileSystem;
use uefi::prelude::*;
use uefi::proto::unsafe_protocol;
use uefi::proto::ProtocolPointer;
use uefi::{CString16, Identify, Status};

const TARGET_VD: u32 = 0x2189_10DE; // 10de:2189 CMP 30HX
const NV_PROM_DATA: u64 = 0x0030_0000; // BAR0 window for the VBIOS flash (Turing)
const DUMP_SIZE: usize = 0x10_0000; // 1 MiB flash window

#[panic_handler]
fn panic(_info: &core::panic::PanicInfo<'_>) -> ! {
    loop {
        // SAFETY: x86_64 EFI runs at firmware privilege; `hlt` idles the CPU.
        unsafe { core::arch::asm!("hlt") }
    }
}

// EFI_PCI_IO_PROTOCOL (x86_64): 18 function pointers, then UINT64 RomSize and
// VOID *RomImage (see MdePkg/Include/Protocol/PciIo.h).
#[repr(C)]
#[unsafe_protocol("4cf5b200-68b8-4ca5-9eec-b23e3f50029a")]
struct PciIo {
    prefix: [usize; 6],
    read_config: unsafe extern "efiapi" fn(*const PciIo, u32, u32, usize, *mut c_void) -> Status,
    write_config: unsafe extern "efiapi" fn(*const PciIo, u32, u32, usize, *mut c_void) -> Status,
    middle: [usize; 6],
    location:
        unsafe extern "efiapi" fn(*const PciIo, *mut usize, *mut usize, *mut usize, *mut usize) -> Status,
    suffix: [usize; 3],
    rom_size: u64,
    rom_image: *const u8,
}
const _: () = assert!(core::mem::size_of::<PciIo>() == 160);
const _: () = assert!(core::mem::offset_of!(PciIo, read_config) == 48);
const _: () = assert!(core::mem::offset_of!(PciIo, write_config) == 56);
const _: () = assert!(core::mem::offset_of!(PciIo, location) == 112);
const _: () = assert!(core::mem::offset_of!(PciIo, rom_size) == 144);
const _: () = assert!(core::mem::offset_of!(PciIo, rom_image) == 152);

fn protocol<P: ProtocolPointer + ?Sized>(handle: Handle) -> Result<ScopedProtocol<P>, Status> {
    unsafe {
        boot::open_protocol::<P>(
            OpenProtocolParams {
                handle,
                agent: boot::image_handle(),
                controller: None,
            },
            OpenProtocolAttributes::GetProtocol,
        )
        .map_err(|e| e.status())
    }
}

fn c16(s: &str) -> Option<CString16> {
    CString16::try_from(s).ok()
}

fn write_diag(fs: &mut FileSystem, text: &str) {
    if let Some(p) = c16("\\EFI\\30HX\\VBIOSDUMP.TXT") {
        let _ = fs.write(p.as_ref(), text.as_bytes());
    }
}

fn cfg_read(io: &PciIo, offset: u32) -> Option<u32> {
    let mut value: u32 = 0;
    let status = unsafe {
        (io.read_config)(
            io,
            2, // Uint32
            offset,
            1,
            (&mut value as *mut u32).cast::<c_void>(),
        )
    };
    if status.is_error() {
        None
    } else {
        Some(value)
    }
}

fn cfg_write(io: &PciIo, offset: u32, value: u32) -> bool {
    let mut v = value;
    let status = unsafe {
        (io.write_config)(
            io,
            2, // Uint32
            offset,
            1,
            (&mut v as *mut u32).cast::<c_void>(),
        )
    };
    !status.is_error()
}

fn loc(io: &PciIo) -> [usize; 4] {
    let [mut seg, mut bus, mut dev, mut fun] = [0usize; 4];
    let status = unsafe { (io.location)(io, &mut seg, &mut bus, &mut dev, &mut fun) };
    if status.is_error() {
        [usize::MAX; 4]
    } else {
        [seg, bus, dev, fun]
    }
}

#[entry]
fn main() -> Status {
    if let Err(error) = uefi::helpers::init() {
        return error.status();
    }
    let _ = boot::set_watchdog_timer(0, 0x10000, None);

    let mut log = String::new();
    let _ = writeln!(log, "CMP30HX VBIOSDUMP BEGIN (prom-window method v4)");

    let fs_result = boot::get_image_file_system(boot::image_handle());
    let mut fs = match fs_result {
        Ok(p) => FileSystem::new(p),
        Err(e) => return e.status(),
    };
    write_diag(&mut fs, &log);

    let handles = match boot::locate_handle_buffer(SearchType::ByProtocol(&PciIo::GUID)) {
        Ok(h) => h,
        Err(e) => {
            let _ = writeln!(log, "locate_handle_buffer failed: {:?}", e.status());
            write_diag(&mut fs, &log);
            return e.status();
        }
    };
    let _ = writeln!(log, "pci handles: {}", handles.len());

    // Locate the GPU and the upstream bridge whose bus range contains it.
    let mut gpu_handle: Option<Handle> = None;
    let mut gpu_bus = 0usize;
    let mut root_handle: Option<Handle> = None;
    let mut root_bus = 0usize;

    let mut entries: Vec<(Handle, [usize; 4], u32, u32)> = Vec::new();
    for handle in handles.iter() {
        let io = match protocol::<PciIo>(*handle) {
            Ok(io) => io,
            Err(_) => continue,
        };
        let location = loc(&io);
        let vd = cfg_read(&io, 0).unwrap_or(0xFFFF_FFFF);
        let busses = cfg_read(&io, 0x18).unwrap_or(0);
        entries.push((*handle, location, vd, busses));
    }
    for (handle, location, vd, _) in entries.iter() {
        if *vd == TARGET_VD {
            gpu_handle = Some(*handle);
            gpu_bus = location[1];
        }
    }
    let Some(gpu_handle) = gpu_handle else {
        let _ = writeln!(log, "RESULT: NO_GPU");
        write_diag(&mut fs, &log);
        return Status::NOT_FOUND;
    };
    for (handle, _location, vd, busses) in entries.iter() {
        if *vd == 0xFFFF_FFFF {
            continue;
        }
        let primary = *busses & 0xff;
        let secondary = (*busses >> 8) & 0xff;
        let subordinate = (*busses >> 16) & 0xff;
        if primary != secondary
            && (secondary as usize) <= gpu_bus
            && gpu_bus <= subordinate as usize
        {
            if root_handle.is_none() || (secondary as usize) >= root_bus {
                root_handle = Some(*handle);
                root_bus = secondary as usize;
            }
        }
    }
    let _ = writeln!(
        log,
        "gpu bus={} root_port={} root_sec={}",
        gpu_bus,
        root_handle.is_some(),
        root_bus
    );

    let gpu_io = match protocol::<PciIo>(gpu_handle) {
        Ok(io) => io,
        Err(e) => {
            let _ = writeln!(log, "open gpu failed: {:?}", e);
            write_diag(&mut fs, &log);
            return e;
        }
    };
    let root_io = match root_handle {
        Some(h) => protocol::<PciIo>(h).ok(),
        None => None,
    };

    let cmd = cfg_read(&gpu_io, 0x04).unwrap_or(0);
    let bar0_low = cfg_read(&gpu_io, 0x10).unwrap_or(0);
    let bar0_is64 = (bar0_low & 0x6) == 0x4;
    let bar0_high = if bar0_is64 {
        cfg_read(&gpu_io, 0x14).unwrap_or(0)
    } else {
        0
    };
    let bar0 = ((bar0_high as u64) << 32) | ((bar0_low & 0xFFFF_FFF0u32) as u64);
    let root_cmd = match &root_io {
        Some(r) => cfg_read(r, 0x04).unwrap_or(0),
        None => 0,
    };
    let _ = writeln!(
        log,
        "gpu cmd=0x{:08x} bar0=0x{:x} (low=0x{:08x} is64={} high=0x{:08x}) root_cmd=0x{:08x}",
        cmd, bar0, bar0_low, bar0_is64, bar0_high, root_cmd
    );
    if bar0 == 0 || bar0 >= 0x1_0000_0000 {
        let _ = writeln!(log, "RESULT: NO_USABLE_BAR0");
        write_diag(&mut fs, &log);
        return Status::NOT_FOUND;
    }

    // Enable memory decode on the GPU (firmware leaves command = 0 because it
    // has no driver for this card) and make sure the root port forwards it.
    let gpu_cmd_new = (cmd & 0xFFFF) | 0x2;
    let _ = cfg_write(&gpu_io, 0x04, gpu_cmd_new);
    if let Some(r) = &root_io {
        let _ = cfg_write(r, 0x04, (root_cmd & 0xFFFF) | 0x2);
    }
    let _ = writeln!(
        log,
        "cmd now=0x{:08x} root_cmd now=0x{:08x}",
        cfg_read(&gpu_io, 0x04).unwrap_or(0),
        match &root_io {
            Some(r) => cfg_read(r, 0x04).unwrap_or(0),
            None => 0,
        }
    );

    // Read the VBIOS flash through the NV_PROM_DATA window in BAR0.
    let prom = (bar0 + NV_PROM_DATA) as *const u8;
    let mut bytes: Vec<u8> = Vec::with_capacity(DUMP_SIZE);
    let ok_sig;
    unsafe {
        let head = prom;
        let mut h = String::new();
        for i in 0..16usize {
            let _ = write!(h, "{:02x} ", core::ptr::read_volatile(head.add(i)));
        }
        let _ = writeln!(log, "prom head: {}", h);
        let b0 = core::ptr::read_volatile(head);
        let b1 = core::ptr::read_volatile(head.add(1));
        ok_sig = b0 == 0x55 && b1 == 0xAA;
        if ok_sig {
            // 32-bit reads, little-endian conversion.
            let mut i = 0usize;
            while i < DUMP_SIZE {
                let w = core::ptr::read_volatile((prom.add(i)) as *const u32);
                let le = w.to_le_bytes();
                bytes.extend_from_slice(&le);
                i += 4;
            }
        }
    }

    // Restore the command register.
    let _ = cfg_write(&gpu_io, 0x04, cmd & 0xFFFF);
    if let Some(r) = &root_io {
        let _ = cfg_write(r, 0x04, root_cmd & 0xFFFF);
    }
    let _ = writeln!(
        log,
        "restored: cmd=0x{:08x}",
        cfg_read(&gpu_io, 0x04).unwrap_or(0)
    );

    if !ok_sig {
        let _ = writeln!(log, "RESULT: NO_ROM_SIG");
        write_diag(&mut fs, &log);
        return Status::NOT_FOUND;
    }
    let path = match c16("\\EFI\\30HX\\VBIOS_RAW.ROM") {
        Some(p) => p,
        None => return Status::INVALID_PARAMETER,
    };
    match fs.write(path.as_ref(), &bytes) {
        Ok(()) => {
            let _ = writeln!(log, "RESULT: OK bytes={}", bytes.len());
            write_diag(&mut fs, &log);
            Status::SUCCESS
        }
        Err(_) => {
            let _ = writeln!(log, "RESULT: WRITE_FAILED");
            write_diag(&mut fs, &log);
            Status::DEVICE_ERROR
        }
    }
}
