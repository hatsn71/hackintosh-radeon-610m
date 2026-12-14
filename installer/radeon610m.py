#!/usr/bin/env python3
"""Installer tools for RembrandtGfx on the Radeon 610M (1002:1506).

Uses only the Python 3 standard library. Always run with `python3 -I`.

Subcommands:
  detect [--ioreg-service FILE] [--ioreg-acpi FILE] [--save-vfct FILE] [--path-out FILE]
      Looks for the 1002:1506 GPU in the macOS registry, builds its device path
      (PciRoot(...)/Pci(...)/...) and, if the ACPI VFCT table is published, saves a copy.
      Without --ioreg-*, it runs `ioreg` itself. Read-only; writes nothing except --save-vfct.
  rom VFCT OUT.rom [--vram-mb N]
      Extracts the 610M video BIOS from the VFCT, changes the PCIR device-id to 73ff (Navi 23),
      appends the two ATOM tables Apple's driver requires (PSP directory and vram_info) and
      fixes the checksum. Byte-for-byte the same result as scripts/vfct-rom.py followed by
      scripts/augment-rom.py from RembrandtGfx (GPL-2.0, caoshiyuan0211-blip).
  config CONFIG.plist --rom FILE --gpu-path PATH [--dry-run]
      Adds to the OpenCore config.plist what the driver needs: RembrandtGfx in Kernel > Add
      (after Lilu), the GPU properties and the boot-args of the working state.
      Disables WhateverGreen and NootedRed if they are enabled. With --dry-run it only shows.
"""
import argparse
import os
import plistlib
import re
import struct
import subprocess
import sys

VENDOR, DEVICE = 0x1002, 0x1506
FAKE_DEVICE = 0x73FF

# Measured working state (README, CHANGELOG): stage 3 and the GPU display path.
BOOT_ARGS = ["rmbstage=3", "-rmbfbstubs", "-rmbirqauto", "-rmbgopfb", "-rmbpcalloc7e",
             "-rmbagdc", "-rmbgopflip", "-rmbgoplinear"]

# DeviceProperties of the port (docs/porte-610m/M2-NOTAS.md, section 5; M3 uses the same).
def gpu_properties(rom):
    return {
        "device-id": bytes.fromhex("FF730000"),
        "ATY,bin_image": rom,
        "CFG_NO_BOOT_PWDN": bytes.fromhex("0100000000000000"),
        "CFG_USE_AGDC": bytes(8),
        # Only what System Information shows; nothing reads it. The device-id above is what
        # Apple's driver matches (Navi 23).
        "model": "AMD Radeon 610M",
    }

KEXT_ENTRY = {
    "Arch": "Any",
    "BundlePath": "RembrandtGfx.kext",
    "Comment": "Radeon 610M (hatsn71/hackintosh-radeon-610m)",
    "Enabled": True,
    "ExecutablePath": "Contents/MacOS/RembrandtGfx",
    "MaxKernel": "",
    "MinKernel": "",
    "PlistPath": "Contents/Info.plist",
}

# Kexts that compete with RembrandtGfx for the GPU: the port runs without WhateverGreen (HANDOFF, M3).
CONFLICTING = ("WhateverGreen.kext", "NootedRed.kext")


def error(msg):
    sys.exit("ERROR: " + msg)


# ---------------------------------------------------------------- detect

NODE_RE = re.compile(r"^([ |]*)\+-o (\S+?)(?:@([0-9A-Fa-f,]+))?\s+<class (\w+)")
PROP_RE = re.compile(r'^[ |]*"([^"]+)" = (.*)$')


def parse_ioreg(text):
    """Reads `ioreg -l -w0` output (text). Returns the list of nodes in order, each with
    name, location (what follows the @), class, depth, parent and properties (raw text)."""
    nodes, stack = [], []
    for line in text.splitlines():
        m = NODE_RE.match(line)
        if m:
            depth = len(m.group(1))
            while stack and stack[-1]["depth"] >= depth:
                stack.pop()
            node = {"name": m.group(2), "loc": m.group(3), "class": m.group(4), "depth": depth,
                    "parent": stack[-1] if stack else None, "props": {}}
            nodes.append(node)
            stack.append(node)
            continue
        m = PROP_RE.match(line)
        if m and nodes:
            nodes[-1]["props"][m.group(1)] = m.group(2).strip()
    return nodes


def hexdata(value):
    """<02100000> -> bytes. Returns None if it is not data between < >."""
    m = re.fullmatch(r"<([0-9a-fA-F]*)>", value or "")
    return bytes.fromhex(m.group(1)) if m else None


def read_id(node, key):
    b = hexdata(node["props"].get(key))
    return struct.unpack_from("<H", b)[0] if b and len(b) >= 2 else None


def gpu_path(nodes):
    """Finds the 1002:1506 and builds PciRoot(UID)/Pci(d,f)/... from the @d,f locations of the
    PCI devices above it, up to the root bridge (node with _HID/_CID PNP0A08/PNP0A03)."""
    gpus = [n for n in nodes if n["class"] == "IOPCIDevice"
            and read_id(n, "vendor-id") == VENDOR and read_id(n, "device-id") == DEVICE]
    if not gpus:
        return None, "no PCI device 1002:1506 (Radeon 610M) in the registry"
    if len(gpus) > 1:
        return None, "more than one 1002:1506 in the registry"
    parts, node = [], gpus[0]
    while node is not None:
        if node["class"] == "IOPCIDevice":
            loc = node["loc"] or ""
            d, _, f = loc.partition(",")
            try:
                parts.append("Pci(0x%x,0x%x)" % (int(d, 16), int(f or "0", 16)))
            except ValueError:
                return None, "unreadable PCI location at %s@%s" % (node["name"], loc)
        else:
            ids = " ".join(node["props"].get(k, "") for k in ("compatible", "name", "_HID", "_CID"))
            if "PNP0A08" in ids or "PNP0A03" in ids:
                uid = node["props"].get("_UID", "").strip('"')
                if not re.fullmatch(r"[0-9]+|0x[0-9A-Fa-f]+", uid):
                    return None, "root bridge %s does not publish _UID; pass --gpu-path" % node["name"]
                return "PciRoot(0x%x)/" % int(uid, 0) + "/".join(reversed(parts)), None
        node = node["parent"]
    return None, "could not find the PCI root bridge above the GPU; pass --gpu-path"


def vfct_from_ioreg(text):
    m = re.search(r'"VFCT"=<([0-9a-fA-F]+)>', text)
    return bytes.fromhex(m.group(1)) if m else None


def ioreg(*args):
    try:
        return subprocess.run(["ioreg", *args], capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError) as e:
        error("could not run ioreg (%s). This step runs on macOS." % e)


def cmd_detect(a):
    serv = open(a.ioreg_service).read() if a.ioreg_service else ioreg("-l", "-w0", "-p", "IOService")
    acpi = open(a.ioreg_acpi).read() if a.ioreg_acpi else ioreg("-l", "-w0", "-r", "-c", "AppleACPIPlatformExpert", "-d", "1")
    path, reason = gpu_path(parse_ioreg(serv))
    print("GPU 1002:1506:", path if path else "NOT DETERMINED (" + reason + ")")
    vfct = vfct_from_ioreg(acpi)
    if vfct:
        print("VFCT table: %d bytes" % len(vfct))
        if a.save_vfct:
            open(a.save_vfct, "wb").write(vfct)
            print("VFCT saved to", a.save_vfct)
    else:
        print("VFCT table: NOT published by macOS (use --vfct with a copy; see the guide)")
    if a.path_out and path:
        open(a.path_out, "w").write(path + "\n")
    return 0 if path and vfct else 1


# ---------------------------------------------------------------- rom

PSP_SLOT, VRAM_SLOT, GDDR6 = 0x16, 0x3C, 0x70


def image_610m(vfct):
    sig, length = struct.unpack_from("<4sI", vfct, 0)
    if sig != b"VFCT":
        error("the file is not a VFCT table (signature %r)" % sig)
    off, = struct.unpack_from("<I", vfct, 36 + 16)
    while off + 28 <= length:
        bus, dev, fn, ven, did, ssv, ssid, rev, ilen = struct.unpack_from("<IIIHHHHII", vfct, off)
        img = bytearray(vfct[off + 28:off + 28 + ilen])
        off += 28 + ilen
        if ven == VENDOR and did == DEVICE and ilen:
            if len(img) != ilen:
                error("truncated VFCT image")
            if img[:2] != b"\x55\xaa":
                error("image without the option ROM signature (55 AA)")
            return img
    error("the VFCT has no 1002:1506 image (this machine is not a Radeon 610M)")


def swap_id(img):
    pcir, = struct.unpack_from("<H", img, 0x18)
    if img[pcir:pcir + 4] != b"PCIR":
        error("PCIR not found")
    if struct.unpack_from("<HH", img, pcir + 4) != (VENDOR, DEVICE):
        error("the PCIR ID differs from the image header in the VFCT")
    struct.pack_into("<H", img, pcir + 6, FAKE_DEVICE)
    size = img[2] * 512
    img[0x21] = (img[0x21] - sum(img[:size])) & 0xFF
    assert sum(img[:size]) & 0xFF == 0
    return img


def header(size, frev, crev):
    return struct.pack("<HBB", size, frev, crev)


def psp_directory():
    t = header(0x414, 2, 1) + struct.pack("<4sIII", b"$PSP", 0, 0, 0)
    return t + bytes(0x414 - len(t))


def vram_info(vram_mb, bus_width=128):
    channel_width = 4
    channel_num = bus_width >> channel_width
    module = struct.pack("<III6sHHBBBBBBBBBB20s", vram_mb, (1 << channel_num) - 1, 0, bytes(6), 0,
                         0x34, 0, GDDR6, channel_num, channel_width, 0, 0, 0, 0, 0, 0, b"RMB-UMA\0")
    assert len(module) == 0x34
    t = header(0x358, 2, 6) + bytes(16) + struct.pack("<BBBB", 1, 0, 0, 0) + module
    return t + bytes(0x358 - len(t))


def augment(rom, vram_mb):
    romhdr = struct.unpack_from("<H", rom, 0x48)[0]
    if rom[romhdr + 4:romhdr + 8] != b"ATOM":
        error("ATOM header not found")
    mdt = struct.unpack_from("<H", rom, romhdr + 0x20)[0]
    pcir = struct.unpack_from("<H", rom, 0x18)[0]
    if not rom[pcir + 0x15] & 0x80:
        error("the ROM has more than one image")
    if max(PSP_SLOT, VRAM_SLOT) + 2 > struct.unpack_from("<H", rom, mdt)[0]:
        error("master data table too short")
    for slot, blob in ((PSP_SLOT, psp_directory()), (VRAM_SLOT, vram_info(vram_mb))):
        if struct.unpack_from("<H", rom, mdt + slot)[0]:
            continue
        off = (len(rom) + 0xF) & ~0xF
        rom += bytes(off - len(rom)) + blob
        if off + len(blob) > 0xFFFF:
            error("the ROM went past 64 KB")
        struct.pack_into("<H", rom, mdt + slot, off)
    rom += bytes(-len(rom) % 512)
    blocks = len(rom) // 512
    if blocks >= 256:
        error("ROM too large")
    rom[2] = blocks
    struct.pack_into("<H", rom, pcir + 0x10, blocks)
    rom[0x21] = 0
    rom[0x21] = -sum(rom) & 0xFF
    assert sum(rom) & 0xFF == 0
    return rom


def cmd_rom(a):
    rom = augment(swap_id(image_610m(open(a.vfct, "rb").read())), a.vram_mb)
    open(a.out, "wb").write(rom)
    print("ROM ready: %s (%d bytes, VRAM %d MB)" % (a.out, len(rom), a.vram_mb))


# ---------------------------------------------------------------- config

def cmd_config(a):
    if not re.fullmatch(r"PciRoot\(0x[0-9A-Fa-f]+\)(/Pci\(0x[0-9A-Fa-f]+,0x[0-9A-Fa-f]+\))+", a.gpu_path):
        error("--gpu-path must look like PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)")
    rom = open(a.rom, "rb").read()
    if rom[:2] != b"\x55\xaa" or sum(rom) & 0xFF:
        error("the ROM does not look ready (signature or checksum)")
    with open(a.config, "rb") as f:
        c = plistlib.load(f)
    changes = []

    kadd = c.setdefault("Kernel", {}).setdefault("Add", [])
    names = [os.path.basename(e.get("BundlePath", "")) for e in kadd]
    lilu = [i for i, n in enumerate(names) if n == "Lilu.kext" and kadd[i].get("Enabled")]
    if not lilu:
        error("config.plist has no enabled Lilu.kext in Kernel > Add")
    for i, n in enumerate(names):
        if n in CONFLICTING and kadd[i].get("Enabled"):
            kadd[i]["Enabled"] = False
            changes.append("disabled %s (competes with RembrandtGfx for the GPU)" % n)
    existing = [i for i, n in enumerate(names) if n == "RembrandtGfx.kext"]
    for i in reversed(existing):
        del kadd[i]
    pos = next(i for i, e in enumerate(kadd) if os.path.basename(e.get("BundlePath", "")) == "Lilu.kext" and e.get("Enabled")) + 1
    kadd.insert(pos, dict(KEXT_ENTRY))
    changes.append(("updated" if existing else "added") + " RembrandtGfx.kext in Kernel > Add, right after Lilu")

    props = c.setdefault("DeviceProperties", {}).setdefault("Add", {})
    props[a.gpu_path] = dict(props.get(a.gpu_path, {}), **gpu_properties(rom))
    changes.append("DeviceProperties > Add > %s: device-id ff730000, ATY,bin_image (%d bytes), "
                   "CFG_NO_BOOT_PWDN, CFG_USE_AGDC, model" % (a.gpu_path, len(rom)))

    nv = c.setdefault("NVRAM", {}).setdefault("Add", {}).setdefault("7C436110-AB2A-4BBB-A880-FE41995C9F82", {})
    current = nv.get("boot-args", "").split()
    new = [x for x in current if not (x.startswith("rmbstage=") or x.startswith("-rmb") or x.startswith("agdpmod="))] + BOOT_ARGS
    nv["boot-args"] = " ".join(new)
    delete = c["NVRAM"].setdefault("Delete", {}).setdefault("7C436110-AB2A-4BBB-A880-FE41995C9F82", [])
    if "boot-args" not in delete:
        delete.append("boot-args")
        changes.append("NVRAM > Delete: boot-args (so the config value takes effect)")
    changes.append("boot-args: " + nv["boot-args"])

    for m in changes:
        print(" -", m)
    if a.dry_run:
        print("(dry run: nothing written)")
        return
    tmp = a.config + ".new"
    with open(tmp, "wb") as f:
        plistlib.dump(c, f)
    with open(tmp, "rb") as f:
        plistlib.load(f)
    os.replace(tmp, a.config)
    print("config written:", a.config)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    d = sub.add_parser("detect")
    d.add_argument("--ioreg-service")
    d.add_argument("--ioreg-acpi")
    d.add_argument("--save-vfct")
    d.add_argument("--path-out")
    r = sub.add_parser("rom")
    r.add_argument("vfct")
    r.add_argument("out")
    r.add_argument("--vram-mb", type=int, default=2048)
    k = sub.add_parser("config")
    k.add_argument("config")
    k.add_argument("--rom", required=True)
    k.add_argument("--gpu-path", required=True)
    k.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    return {"detect": cmd_detect, "rom": cmd_rom, "config": cmd_config}[a.cmd](a) or 0


if __name__ == "__main__":
    sys.exit(main())
