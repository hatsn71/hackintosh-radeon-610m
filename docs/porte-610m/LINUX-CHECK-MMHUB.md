# Check 2: MMHUB registers, and amdgpu's register writes while it loads (Linux)

Radeon 610M (Mendocino, DCN 3.1.6), Fedora 45 on the internal NVMe. Written 2026-12-17 on the macOS side for
whoever runs it on Linux (a person or an AI assistant). Read only, apart from the one-time kernel options.

## Why

C3 (`amd_iommu=off`) showed that the DMCUB runs its inbox commands and HDMI works without any IOMMU, so the
rIOMMU is not what macOS lacks. All DCN registers have now been compared; nothing on the DMCUB's own side
differs. The next block on the memory path is the **MMHUB** (the GPU's memory hub, MMHUB 2.3 here, base
`0x1A000`), which on macOS is set up by Apple's HWLibs and on Linux by amdgpu. Its registers were never captured.
`mmhub230_regs_full.txt` lists all 1154 of them (index/data ports left out); macOS has already been read.

## 1. Boot with the IOMMU off (closest to macOS)

GRUB: highlight Fedora, press `e`, append ` amd_iommu=off` to the `linux` line, Ctrl+X. One boot only.

## 2. MMHUB capture (desktop up, HDMI unplugged)

```
sudo mkdir -p /mnt/oc && sudo mount /dev/nvme0n1p1 /mnt/oc
cd /mnt/oc/rmb-capture
sudo python3 reg_capture.py mmhub230_regs_full.txt C4-noiommu-mmhub
sudo python3 dmcub_capture.py C4-noiommu-mmhub --full      # DCN too, same boot, for a consistent pair
cd / && sync && sudo umount /mnt/oc
```

## 3. Optional, most useful: every register write amdgpu makes while it loads (ftrace)

This shows the exact order in which Linux sets up MMHUB, DCN and the DMCUB, up to the first command the
firmware runs. It needs a boot where amdgpu is not loaded yet, so no desktop (text console only).

1. GRUB `e`, append ` amd_iommu=off modprobe.blacklist=amdgpu 3` to the `linux` line, Ctrl+X. You land on a text
   login (no GNOME). Log in.
2. Arm the trace before loading amdgpu (`:mod:` arms events of a module that is not loaded yet):

```
cd /sys/kernel/tracing
echo 0 | sudo tee tracing_on
echo 262144 | sudo tee buffer_size_kb
echo | sudo tee trace
echo 'amdgpu_device_wreg:mod:amdgpu' | sudo tee -a set_event
echo 'amdgpu_dc_wreg:mod:amdgpu' | sudo tee -a set_event
echo 1 | sudo tee tracing_on
sudo modprobe amdgpu
sleep 15
echo 0 | sudo tee tracing_on
sudo mkdir -p /mnt/oc && sudo mount /dev/nvme0n1p1 /mnt/oc
sudo mkdir -p /mnt/oc/rmb-capture/dmcub-capture/C5-modprobe-trace
sudo sh -c 'cat /sys/kernel/tracing/trace > /mnt/oc/rmb-capture/dmcub-capture/C5-modprobe-trace/trace.txt'
sudo sh -c 'cat /sys/kernel/tracing/set_event > /mnt/oc/rmb-capture/dmcub-capture/C5-modprobe-trace/set_event.txt'
sudo sh -c 'dmesg > /mnt/oc/rmb-capture/dmcub-capture/C5-modprobe-trace/dmesg.txt'
ls -la /mnt/oc/rmb-capture/dmcub-capture/C5-modprobe-trace/
cd / && sync && sudo umount /mnt/oc
```

3. Check `trace.txt` is not empty and has lines with `amdgpu_device_wreg` and/or `amdgpu_dc_wreg`. If
   `set_event` refused the `:mod:` lines (an error from `tee`), note it in the summary and skip this step:
   events of a module cannot be enabled before it loads any other way.
4. The trace can be large (tens of MB). The EFI partition has about 95 MB free; if `trace.txt` would not fit,
   compress it first: `xz -9 trace.txt` on a Linux disk, then copy `trace.txt.xz`.
5. Reboot normally afterwards.

## 4. Summary

Write `dmcub-capture/C4-noiommu-mmhub/SUMMARY.md` (and, if done, `C5-modprobe-trace/SUMMARY.md`): kernel,
cmdline, what was run, anything unusual, and for C5 the number of trace lines and whether the DMUB came up
(`DMUB hardware initialized` in dmesg).

## Rules for an AI assistant

- Read only: no register writes, no unbind/reload of amdgpu beyond the single `modprobe` in step 3, no
  permanent GRUB change.
- Nothing personal onto the EFI partition: only the capture folders.
