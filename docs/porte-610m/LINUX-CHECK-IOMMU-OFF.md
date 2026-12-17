# Check: does the DMCUB (and HDMI) still work on Linux with the IOMMU off?

Radeon 610M (Mendocino, DCN 3.1.6), Lenovo V14 G4 AMN, Fedora 45 on the internal NVMe. Written 2026-12-17 on
the macOS side, for whoever runs it on Linux (a person or an AI assistant). Everything here is read only
except the one-time kernel option.

## Why

On macOS the kext loads Linux's own DMCUB firmware (0x06001800) and sets it up as amdgpu does; the firmware
starts, but it does not execute inbox commands written after it started (trace code 0x16 for every command)
and its own writes to memory rarely land, so HDMI never lights. The full register comparison
(`dmcub-capture/C1-desktop-full` against macOS) shows the DMCUB registers equal, and one block on the
DMCUB's memory path set up only on Linux:

| Register (absolute dword) | Linux (C1, IOMMU on) | macOS |
|---|---|---|
| `DCHVM_RIOMMU_CTRL0` (0x6ac7) | `00000002` (HOSTVM_POWERSTATUS) | `00000000` |
| `DCHVM_RIOMMU_STAT0` (0x6ac8) | `00000003` (RIOMMU_ACTIVE, HOSTVM_PREFETCH_DONE) | `00000000` |
| `DCHVM_CLK_CTRL` (0x6ac5) | `00000a00` | `00000a33` |
| `DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_LO32` (0x3a1b) | `3fc00001` | `00000000` |

This is DC's `dcn21_dchvm_init` (HostVM / rIOMMU), which runs because Fedora boots with the AMD IOMMU in
translated mode. macOS runs without an IOMMU. **Question: with `amd_iommu=off`, does amdgpu still bring up
DMUB, do its VBIOS commands still run, and does HDMI still work?**

- Yes: the rIOMMU is not what the DMCUB needs; the C3 capture below is then the reference without IOMMU.
- No: that is the difference macOS is missing.

## 1. Boot Fedora once with the IOMMU off

1. In the GRUB menu, highlight Fedora and press `e`.
2. Go to the line that starts with `linux` and append ` amd_iommu=off` at its end.
3. Press Ctrl+X (or F10) to boot. This is for this boot only; nothing is saved.
4. Leave the HDMI monitor **unplugged** until step 3.

## 2. Confirm the IOMMU is off and DMUB came up

```
cat /proc/cmdline                                   # must contain amd_iommu=off
sudo dmesg | grep -iE "AMD-Vi|iommu group|IOMMU" | head -20   # expect no "Adding to iommu group" lines
sudo dmesg | grep -iE "DMUB|dmcub|amdgpu.*error|REG_WAIT|timeout" | head -30
```

Note in the summary whether `DMUB hardware initialized: version=0x06001800` is there and any errors.

Read the DCHVM registers (amdgpu debugfs, read only):

```
sudo python3 - <<'PY'
import glob, os, struct
f = os.open(glob.glob("/sys/kernel/debug/dri/*/amdgpu_regs")[0], os.O_RDONLY)
for a, n in ((0x6ac3, "DCHVM_CTRL0"), (0x6ac5, "DCHVM_CLK_CTRL"), (0x6ac6, "DCHVM_MEM_CTRL"),
             (0x6ac7, "DCHVM_RIOMMU_CTRL0"), (0x6ac8, "DCHVM_RIOMMU_STAT0"),
             (0x3a1b, "DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_LO32"), (0x3938, "DCN_VM_AGP_BOT")):
    print("%05x %-44s %08x" % (a, n, struct.unpack("<I", os.pread(f, 4, a * 4))[0]))
PY
```

## 3. HDMI

1. Plug the HDMI monitor in and wait about 10 s.
2. Does GNOME show a picture on it (extended desktop)? Write down yes or no, and the mode it uses
   (`Settings > Displays`, or `cat /sys/class/drm/card*-HDMI-A-1/modes | head -1`).
3. Check the DMUB trace for VBIOS commands. Code 33 / 34 = a VBIOS command started / ended, code 22 (0x16) =
   what macOS gets for every command:

```
D=$(dirname $(ls /sys/kernel/debug/dri/*/amdgpu_dm_dmub_tracebuffer | head -1))
sudo grep -c "trace_code=33 " $D/amdgpu_dm_dmub_tracebuffer
sudo grep -c "trace_code=22 " $D/amdgpu_dm_dmub_tracebuffer
sudo tail -40 $D/amdgpu_dm_dmub_tracebuffer
```

## 4. Capture (HDMI still plugged in, picture on it if it works)

```
sudo mkdir -p /mnt/oc && sudo mount /dev/nvme0n1p1 /mnt/oc
cd /mnt/oc/rmb-capture
sudo python3 dmcub_capture.py C3-noiommu-hdmi --full
```

Then write `dmcub-capture/C3-noiommu-hdmi/SUMMARY.md` with:

- `/proc/cmdline` (the `amd_iommu=off` part is enough) and the kernel version
- the dmesg lines from step 2 (IOMMU, DMUB, errors)
- the DCHVM register values from step 2
- HDMI: picture yes/no, mode
- trace counts for codes 33, 34 and 22, and the last 40 trace lines
- anything that looked wrong

Finish with:

```
cd / && sync && sudo umount /mnt/oc
```

then reboot normally (the option is gone after a reboot).

## 5. Optional, if time allows: the same with the IOMMU on

For a like-for-like comparison, in a normal boot (no extra option), HDMI plugged in with a picture:

```
sudo mount /dev/nvme0n1p1 /mnt/oc && cd /mnt/oc/rmb-capture
sudo python3 dmcub_capture.py C2-iommu-hdmi --full
cd / && sync && sudo umount /mnt/oc
```

## Rules for an AI assistant doing this

- Read only. Do not write GPU registers, do not unbind or reload amdgpu, do not change GRUB permanently.
- If the desktop does not come up with `amd_iommu=off`, switch to a text console (Ctrl+Alt+F3), still run
  steps 2 and 4, and note it; that is a result too.
- Do not copy files with personal data (home directory, keys) to the EFI partition; the capture folder only.
