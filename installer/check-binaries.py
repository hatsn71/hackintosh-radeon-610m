#!/usr/bin/env python3
"""Checks whether the Apple binaries of the running macOS have what RembrandtGfx expects.

The kext was measured on macOS 15.8.1. It hooks Apple functions by name (Lilu) and, in a few
places, looks for exact byte sequences or addresses measured on that version. On a newer macOS
(Tahoe 26, for example) you need to know, before booting with the driver, whether those points
are still there. This script only READS:

  - /System/Library/KernelCollections/*.kc   (AMD kexts, IOPCIFamily, kernel)
  - the dyld shared cache                     (Metal driver AMDRadeonX6000MTLDriver)

and compares them with the symbol list from the source (optional, --source) and with the
patterns below, which are copies of the ones in the code (kern_start.cpp, display.cpp,
probe.cpp, umdpatch.cpp).

  python3 -I installer/check-binaries.py [--source DIR/src/RembrandtGfx]

Runs on any Intel Mac/Hackintosh with the macOS to check; does not need the Radeon 610M.
Exits with code 1 if something the working state uses is not found.
"""
import argparse
import glob
import mmap
import os
import re
import struct
import subprocess
import sys

KC_SYS = "/System/Library/KernelCollections/SystemKernelExtensions.kc"
KC_BOOT = "/System/Library/KernelCollections/BootKernelExtensions.kc"
DYLD_GLOBS = ["/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_x86_64h*",
              "/System/Library/dyld/dyld_shared_cache_x86_64h*"]

FB = "com.apple.kext.AMDRadeonX6000Framebuffer"
ACCEL = "com.apple.kext.AMDRadeonX6000"
HWLIBS = "com.apple.kext.AMDRadeonX6000HWLibs"
HWSERV = "com.apple.kext.AMDRadeonX6000HWServices"
OTHERS = ["com.apple.driver.AppleBacklight", "com.apple.iokit.IOPCIFamily", "com.apple.kernel",
          "com.apple.AppleGraphicsDeviceControl", "com.apple.driver.usb.AppleUSBXHCI"]
REQUIRED = (HWLIBS, FB, ACCEL, HWSERV, "com.apple.iokit.IOPCIFamily", "com.apple.kernel")

# --------------------------------------------------------------------- Mach-O fileset (KC)


class KC:
    def __init__(self, path):
        self.path = path
        self.f = open(path, "rb")
        self.d = mmap.mmap(self.f.fileno(), 0, access=mmap.ACCESS_READ)
        self.segs = []      # (vmaddr, vmsize, fileoff, filesize) of the whole file
        self.entries = {}   # bundle id -> fileoff of its header
        for cmd, p in self._lcs(0):
            if cmd == 0x19:  # LC_SEGMENT_64
                self.segs.append(struct.unpack_from("<QQQQ", self.d, p + 24))
            elif cmd == 0x80000035:  # LC_FILESET_ENTRY
                _, fileoff, nameoff = struct.unpack_from("<QQI", self.d, p + 8)
                end = self.d.find(b"\0", p + nameoff)
                self.entries[self.d[p + nameoff:end].decode()] = fileoff

    def _lcs(self, off):
        magic, _, _, _, ncmds = struct.unpack_from("<IiiII", self.d, off)
        if magic != 0xFEEDFACF:
            raise ValueError("not a 64-bit Mach-O at %#x" % off)
        p = off + 32
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", self.d, p)
            yield cmd, p
            p += size

    def vm2off(self, vm):
        for va, vs, fo, fs in self.segs:
            if va <= vm < va + min(vs, fs):
                return fo + vm - va
        return None

    def segments(self, bid):
        """Code/constant segments of the entry: list of (name, vmaddr, fileoff, size)."""
        out = []
        for cmd, p in self._lcs(self.entries[bid]):
            if cmd == 0x19:
                name = self.d[p + 8:p + 24].split(b"\0")[0].decode()
                va, vs, fo, fs = struct.unpack_from("<QQQQ", self.d, p + 24)
                if fs and name in ("__TEXT", "__TEXT_EXEC"):
                    out.append((name, va, fo, fs))
        return out

    def symbols(self, bid):
        """Defined symbols of the entry: name -> vmaddr."""
        r = {}
        for cmd, p in self._lcs(self.entries[bid]):
            if cmd != 2:  # LC_SYMTAB
                continue
            symoff, nsyms, stroff, _ = struct.unpack_from("<IIII", self.d, p + 8)
            for i in range(nsyms):
                strx, ntype, _, _, val = struct.unpack_from("<IBBHQ", self.d, symoff + i * 16)
                if ntype & 0x0E == 0x0E:
                    end = self.d.find(b"\0", stroff + strx)
                    r[self.d[stroff + strx:end].decode("latin1")] = val
        return r

    def find(self, bid, pattern, stride=1):
        """Positions (vmaddr) of pattern in the entry's __TEXT/__TEXT_EXEC segments."""
        hits = []
        for _, va, fo, fs in self.segments(bid):
            i = self.d.find(pattern, fo, fo + fs)
            while i != -1:
                if (i - fo) % stride == 0:
                    hits.append(va + i - fo)
                i = self.d.find(pattern, i + 1, fo + fs)
        return hits

    def bytes_at(self, vm, n):
        o = self.vm2off(vm)
        return None if o is None else bytes(self.d[o:o + n])

    def base(self, bid):
        """vmaddr of the entry's Mach-O header (the 'address' Lilu hands to the kext)."""
        return min(va for _, va, _, _ in self.segments(bid))


# --------------------------------------------------------------------- patterns (copied from the code)

def u32s(*v):
    return b"".join(struct.pack("<I", x) for x in v)


# Framebuffer, kern_start.cpp capPipes(): res_cap_dcn302 and dcn302_resource_construct
PIPES_TAB = u32s(5, 5, 5, 5, 5, 0, 1, 5, 16, 5)
PIPES_CODE = bytes([0x48, 0xb9, 0x05, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0xff, 0x49, 0x89, 0x8d, 0xa8, 0x02, 0x00,
                    0x00, 0x41, 0xc7, 0x85, 0x78, 0x03, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00])
# Framebuffer, kern_start.cpp capHdmiPixelClock() (stage 0 only)
HDMI = bytes([0x0f, 0, 0, 0, 0x04, 0, 0, 0, 0xc0, 0x27, 0x09, 0x00, 0x01])
# Framebuffer, kern_start.cpp ihMmioWptr(): IH get-wptr, 2 functions, prologue 9 bytes before
IH_WPTR = bytes([0xf6, 0x86, 0xe4, 0x00, 0x00, 0x00, 0x02, 0x75, 0x0d, 0xbe, 0x24, 0x11, 0x00, 0x00,
                 0xff, 0x97, 0xb0, 0x43, 0x00, 0x00, 0xeb, 0x06, 0x48, 0x8b, 0x43, 0x48, 0x8b, 0x00])
IH_PROLOGUE = bytes([0x55, 0x48, 0x89, 0xe5, 0x53, 0x50, 0x48, 0x89, 0xf3])
# Framebuffer, kern_start.cpp safeModes(): connectFlags is an empty stub
CONNECT_FLAGS = "__ZN35AMDRadeonX6000_AmdRadeonFramebuffer12connectFlagsEiiPj"
EMPTY_STUB = bytes([0x55, 0x48, 0x89, 0xe5, 0x31, 0xc0, 0x5d, 0xc3])
# Framebuffer, display.cpp: unsymbolized addresses measured on 15.8.1 (relative to FbTextBase)
FB_TEXT_BASE = 0xBFE6000
FB_FIXED = [
    ("generic_reg_wait", 0xC0F6BD7, bytes([0x55, 0x48, 0x89, 0xe5, 0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x53])),
    ("dm_logger_write", 0xC14FB83, bytes([0x55, 0x48, 0x89, 0xe5, 0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x53,
                                          0x48, 0x81, 0xec])),
]
# Accelerator, probe.cpp (-rmbibdump, measurement only)
IBDUMP_FN = "__ZN30AMDRadeonX6000_AMDAccelChannel38writePendingCommandInfoDiagnosisReportERPcRjP18AMD_COMMAND_BUFFERP11IOAccelTask"
IBDUMP = (0x305, bytes([0x45, 0x8d, 0x85, 0x00, 0x01, 0x00, 0x00]))
# AppleUSBXHCI, kern_start.cpp xhciPrimaryInterrupter() (stage 0 only)
XHCI = [
    ("setup", bytes([0x48, 0x89, 0x01, 0xc7, 0x41, 0x08, 0x08, 0x00, 0x40, 0x00])),
    ("normal", bytes([0xc7, 0x44, 0x08, 0x08, 0x00, 0x00, 0x40, 0x00, 0xc7, 0x44, 0x08, 0x0c, 0x21, 0x04, 0x00, 0x00])),
    ("data", bytes([0x44, 0x09, 0xf1, 0x81, 0xc9, 0x00, 0x00, 0x40, 0x00, 0x42, 0x89, 0x4c, 0x2a, 0x08])),
    ("event", bytes([0x48, 0xc7, 0x04, 0x18, 0x00, 0x00, 0x00, 0x00, 0xc7, 0x44, 0x18, 0x08, 0x00, 0x00, 0x40, 0x00])),
    ("status", bytes([0xc7, 0x44, 0x08, 0x08, 0x00, 0x00, 0x40, 0x00, 0xc7, 0x44, 0x08, 0x0c, 0x00, 0x18, 0x00, 0x00])),
    ("sparse", bytes([0x41, 0xb8, 0x00, 0x00, 0x40, 0x00, 0x44, 0x89, 0x44, 0x3e, 0x08])),
]
# Metal driver (dyld cache), umdpatch.cpp. (name, pattern, boot-arg, used in the working state)
UMD = [
    ("pipeBankXor 0 (HwlComputePipeBankXor)", bytes([0x48, 0x63, 0x04, 0x87, 0x48, 0x01, 0xf8, 0x8b, 0x76, 0x04, 0x83,
     0xe6, 0x07, 0x8b, 0x04, 0xb0, 0x80, 0xc1, 0x02, 0xd3, 0xe0, 0x89, 0x42, 0x04]), "default (off: -rmbnoxor0)", True,
     # umdpatch.cpp's xorRep at offset 13 (xor %eax,%eax + nops); on in stage 3 since patch 0057.
     bytes([0x48, 0x63, 0x04, 0x87, 0x48, 0x01, 0xf8, 0x8b, 0x76, 0x04, 0x83, 0xe6, 0x07, 0x31, 0xc0, 0x0f, 0x1f,
            0x40, 0x00, 0x66, 0x90, 0x89, 0x42, 0x04])),
    ("WALK_FENCE_SIZE render pipeline", bytes([0x48, 0xc7, 0x43, 0x48, 0xb8, 0x01, 0x02, 0x06]), "-rmbwalkfence2", False),
    ("WALK_FENCE_SIZE blt draw", bytes([0x81, 0xc9, 0xb0, 0x01, 0x02, 0x06]), "-rmbwalkfence2", False),
    ("GE_PC_ALLOC lines 512 -> 256", bytes([0x8b, 0x47, 0x78, 0x89, 0xc1, 0xc1, 0xe1, 0x09, 0xff, 0xc9, 0xba, 0xff,
     0x03, 0x00, 0x00]), "-rmbpclines256", False),
    ("PA_SC_BINNER_CNTL_0 binning off", bytes([0xb9, 0x00, 0xe0, 0xff, 0x19, 0xba, 0x00, 0xe0, 0x7f, 0x18, 0x0f, 0x44,
     0xd1]), "-rmbnobinning", False),
    ("GE_PC_ALLOC 0x3ff -> 0x7e", bytes([0xb8, 0xff, 0x03, 0x00, 0x00, 0x23, 0x87, 0xac, 0x00, 0x00, 0x00, 0x8d, 0x04,
     0x45, 0x01, 0x00, 0x00, 0x00]), "-rmbpcalloc7e", True,
     # umdpatch.cpp's replacement: with the driver running, the kext patches these pages as they are
     # paged in (cs_validate_page), and reading the cache file returns them patched.
     bytes([0xb8, 0x3f, 0x00, 0x00, 0x00, 0x23, 0x87, 0xac, 0x00, 0x00, 0x00, 0x8d, 0x04, 0x45, 0x00, 0x00, 0x00, 0x00])),
]

# --------------------------------------------------------------------- output

failures, warnings = [], []


def ok(msg):
    print("   ok     " + msg)


def warn(msg):
    print("   WARN   " + msg)
    warnings.append(msg)


def fail(msg):
    print("   FAIL   " + msg)
    failures.append(msg)


def step(msg):
    print("\n== " + msg)


def hx(v):
    return "%#x" % v


# --------------------------------------------------------------------- checks


def check_kexts(kcs):
    step("Apple kexts RembrandtGfx looks for")
    where = {}
    for bid in [HWLIBS, FB, ACCEL, HWSERV] + OTHERS:
        kc = next((k for k in kcs if bid in k.entries), None)
        if kc:
            where[bid] = kc
            ok("%s in %s" % (bid, os.path.basename(kc.path)))
        elif bid in REQUIRED:
            fail("%s is not in any kernel collection" % bid)
        else:
            warn("%s is not in any kernel collection (used only outside the working state)" % bid)
    return where


def check_pci():
    step("Device-id 0x73FF (Navi 23, spoof target) in Apple's personalities")
    for k in ("AMDRadeonX6000HWServices", "AMDRadeonX6000Framebuffer", "AMDRadeonX6000"):
        plist = "/System/Library/Extensions/%s.kext/Contents/Info.plist" % k
        try:
            txt = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", plist], capture_output=True,
                                 text=True, check=True).stdout
        except (OSError, subprocess.CalledProcessError):
            warn("could not read %s" % plist)
            continue
        if re.search(r"0x73[fF][fF]1002", txt):
            ok("%s matches 0x73FF1002" % k)
        else:
            fail("%s no longer matches 0x73FF1002: the RX 6600 spoof does not load this kext" % k)


def check_symbols(where, source):
    step("Symbols used by the code")
    if not source:
        print("   (skipped: pass --source DIR/src/RembrandtGfx to check the ~200 symbols)")
        return
    names = set()
    for f in glob.glob(os.path.join(source, "*.cpp")):
        names.update(re.findall(r'"(_[A-Za-z0-9_]+)"', open(f, encoding="utf-8", errors="replace").read()))
    every = set()
    for bid, kc in where.items():
        every.update(kc.symbols(bid))
    # names used as a prefix (e.g. a class without a method) count if some symbol starts with them
    missing = sorted(n for n in names if n not in every and not any(t.startswith(n) for t in every))
    if missing:
        for n in missing:
            fail("symbol not found: " + n)
    else:
        ok("all %d symbols named in the code exist" % len(names))


def check_fb(kc):
    step("Framebuffer (AMDRadeonX6000Framebuffer)")
    n = len(kc.find(FB, PIPES_TAB, 4))
    (ok if n else fail)("res_cap_dcn302 (5 pipes -> 4): %d table(s)" % n)
    n = len(kc.find(FB, PIPES_CODE))
    (ok if n else fail)("dcn302_resource_construct pipe/mpcc count: %d place(s)" % n)
    ih = kc.find(FB, IH_WPTR)
    if len(ih) >= 2:
        ok("IH get-wptr (stage 3): %d place(s)" % len(ih))
    else:
        fail("IH get-wptr (stage 3): %d place(s), the code expects 2" % len(ih))
    for k, vm in enumerate(ih[:2]):
        b = kc.bytes_at(vm - 9, len(IH_PROLOGUE))
        (ok if b == IH_PROLOGUE else fail)("IH get-wptr #%d: prologue %s" % (k, "matches" if b == IH_PROLOGUE else "differs"))
    n = len(kc.find(FB, HDMI))
    (ok if n else warn)("max_hdmi_pixel_clock (stage 0 only): %d table(s)" % n)
    vm = kc.symbols(FB).get(CONNECT_FLAGS)
    b = kc.bytes_at(vm, len(EMPTY_STUB)) if vm else None
    if b == EMPTY_STUB:
        ok("connectFlags is the empty stub (stage 0 only)")
    else:
        warn("connectFlags %s (stage 0 only)" % ("not found" if vm is None else "is no longer the empty stub"))
    base = kc.base(FB)
    for name, addr, prologue in FB_FIXED:
        b = kc.bytes_at(base + addr - FB_TEXT_BASE, len(prologue))
        if b == prologue:
            ok("%s at the address measured on 15.8.1 (+%s)" % (name, hx(addr - FB_TEXT_BASE)))
        else:
            warn("%s is not at the address measured on 15.8.1 (+%s): the kext checks the prologue and does not hook it "
                 "(stage 0 only, DAL diagnostics; update the address in display.cpp)" % (name, hx(addr - FB_TEXT_BASE)))


def check_accel(kc):
    step("Accelerator (AMDRadeonX6000)")
    vm = kc.symbols(ACCEL).get(IBDUMP_FN)
    off, want = IBDUMP
    b = kc.bytes_at(vm + off, len(want)) if vm else None
    (ok if b == want else warn)("writePendingCommandInfoDiagnosisReport +%s (-rmbibdump only): %s"
                                % (hx(off), "matches" if b == want else "differs"))


def check_xhci(kc):
    step("AppleUSBXHCI (stage 0 only)")
    bid = "com.apple.driver.usb.AppleUSBXHCI"
    for name, pattern in XHCI:
        n = len(kc.find(bid, pattern))
        (ok if n else warn)("TRB interrupter %s: %d place(s)" % (name, n))


UMD_IMAGE = "/System/Library/Extensions/AMDRadeonX6000MTLDriver.bundle/Contents/MacOS/AMDRadeonX6000MTLDriver"


def image_text_in_cache(files, path):
    """__TEXT of image `path` inside the dyld shared cache (main file + subcaches).

    Read with pread, not mmap: on Tahoe 26.7.3 the caches live in the Preboot cryptex
    (/System/Volumes/Preboot/Cryptexes/OS), and touching an mmap of a subcache there killed
    Python with SIGBUS ("Bus error: 10") while pread of the same bytes works."""
    maps = []  # (vmaddr, size, fileoff, fd)
    fds = []
    main = None

    def pread(fd, n, off):
        b = os.pread(fd, n, off)
        if len(b) != n:
            raise OSError("short read: %d of %d bytes at %#x" % (len(b), n, off))
        return b

    try:
        for a in files:
            fd = os.open(a, os.O_RDONLY)
            fds.append(fd)
            head = os.pread(fd, 0x200, 0)
            if not head[:7] == b"dyld_v1":
                continue
            mo, mc = struct.unpack_from("<II", head, 0x10)
            m = pread(fd, mc * 32, mo)
            for i in range(mc):
                va, size, fo = struct.unpack_from("<QQQ", m, i * 32)
                maps.append((va, size, fo, fd))
            if main is None:
                main = (fd, head)
        if main is None:
            return None

        def read(vm, n):
            for va, size, fo, fd in maps:
                if va <= vm and vm + n <= va + size:
                    return pread(fd, n, fo + vm - va)
            return None

        mfd, head = main
        io, ic = struct.unpack_from("<II", head, 0x1C0)
        if not ic:
            io, ic = struct.unpack_from("<II", head, 0x18)
        imgs = pread(mfd, ic * 32, io)
        want = path.encode("latin1")
        for i in range(ic):
            addr, _, _, po = struct.unpack_from("<QQQI", imgs, i * 32)
            if os.pread(mfd, len(want) + 1, po) != want + b"\0":
                continue
            hdr = read(addr, 32)
            if hdr is None:
                return None
            magic, _, _, _, ncmds, sizeofcmds = struct.unpack_from("<IiiIII", hdr)
            if magic != 0xFEEDFACF:
                return None
            lcs = read(addr + 32, sizeofcmds)
            p = 0
            for _ in range(ncmds):
                cmd, size = struct.unpack_from("<II", lcs, p)
                if cmd == 0x19 and lcs[p + 8:p + 24].split(b"\0")[0] == b"__TEXT":
                    va, vs = struct.unpack_from("<QQ", lcs, p + 24)
                    return read(va, vs)
                p += size
        return None
    finally:
        for fd in fds:
            os.close(fd)


def check_umd():
    step("Metal driver (AMDRadeonX6000MTLDriver in the dyld shared cache)")
    files = []
    for g in DYLD_GLOBS:
        files = sorted(a for a in glob.glob(g) if not a.endswith((".map", ".atlas")))
        if files:
            break
    if not files:
        fail("x86_64h dyld shared cache not found")
        return
    text = image_text_in_cache(files, UMD_IMAGE)
    if text is None:
        fail("AMDRadeonX6000MTLDriver is not in the dyld shared cache")
        return
    ok("AMDRadeonX6000MTLDriver: __TEXT of %d KB" % (len(text) // 1024))
    def count(pattern):
        n, i = 0, text.find(pattern)
        while i != -1:
            n += 1
            i = text.find(pattern, i + 1)
        return n

    for name, pattern, arg, used, *patched in UMD:
        n = count(pattern)
        msg = "%s [%s]: %d place(s)" % (name, arg, n)
        if n == 0 and patched and count(patched[0]) == 1:
            ok("%s [%s]: already patched (RembrandtGfx is running and patched it as it was paged in)" % (name, arg))
        elif n == 1:
            ok(msg)
        elif used:
            fail(msg + ", the code expects exactly 1")
        else:
            warn(msg + ", expected 1")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--source", help="src/RembrandtGfx folder with the patches applied (checks the symbols)")
    ap.add_argument("--no-umd", action="store_true", help="do not scan the dyld shared cache (slow: ~6 GB)")
    a = ap.parse_args()

    ver = subprocess.run(["sw_vers", "-productVersion"], capture_output=True, text=True).stdout.strip()
    build = subprocess.run(["sw_vers", "-buildVersion"], capture_output=True, text=True).stdout.strip()
    print("macOS %s (%s)" % (ver, build))
    kcs = [KC(c) for c in (KC_SYS, KC_BOOT) if os.path.exists(c)]
    if not kcs:
        sys.exit("ERROR: kernel collections not found in /System/Library/KernelCollections")
    where = check_kexts(kcs)
    check_pci()
    check_symbols(where, a.source)
    if FB in where:
        check_fb(where[FB])
    if ACCEL in where:
        check_accel(where[ACCEL])
    if "com.apple.driver.usb.AppleUSBXHCI" in where:
        check_xhci(where["com.apple.driver.usb.AppleUSBXHCI"])
    if not a.no_umd:
        check_umd()

    step("Summary")
    print("   %d failure(s), %d warning(s)" % (len(failures), len(warnings)))
    if failures:
        print("   The working state (rmbstage=3 ...) depends on something that changed in this macOS.")
        sys.exit(1)
    print("   Everything the working state uses is present. Warnings only touch diagnostics or other stages.")


if __name__ == "__main__":
    main()
