# Recording the DMCUB on Linux (live USB) for the 610M port

What this is for: the macOS port is stuck on the **DMCUB** (the display microcontroller of DCN 3.1.6).
Two lines of work need it:

- **HDMI** (`feat/hdmi-dmub`, patches 0073-0093): with the GOP's firmware, the DMCUB ignores the Linux-style
  VBIOS commands; with Linux's `dcn_3_1_6_dmcub.bin` loaded through the PSP by the kext, it consumes commands
  but every one leaves trace code `0x16`, no reply is ever written, and it hangs after a while.
- **Apple's Navi 23 DAL** (`feat/hwcursor-daldry`, patches 0095-0101): the dry runs show the DAL would program
  this eDP correctly (same timing, same surface, no link training), but its power-up restarts the DMCUB with its
  own windows and its mode set sends DMUB commands. Nothing of that can run until the DMCUB is understood.

On bare-metal Linux the same chip, firmware and panel work. A read-only recording of how `amdgpu` sets the DMCUB
up, and what it sends, answers what the kext does differently.

Everything below only **reads** the GPU. Nothing is installed on the laptop and the internal disk is not touched.

---

## 1. What you need

| | |
|---|---|
| Laptop | Lenovo V14 G4 AMN, Ryzen 5 7520U, Radeon 610M (`1002:1506`, DCN 3.1.6), eDP CMN N140HCA-EAC 1920x1080, one HDMI port |
| USB stick 1 | 8 GB or more, for the live system |
| USB stick 2 | any size, **exFAT or FAT32**, for the results (a live ISO written with `dd` / Fedora Media Writer is read-only) |
| HDMI monitor + cable | for the HDMI scenario (optional but valuable) |
| Network | **not required**. The scripts need only `python3`, which both distros below ship. The MediaTek Wi-Fi may not work on a live kernel; phone USB tethering works if you want a network |

### Which Linux and which desktop

- **Recommended: the current Fedora Workstation Live** (GNOME, Wayland). Fedora ships a very new kernel and
  `linux-firmware`, so `amdgpu` has the newest DCN 3.1.6 code and the newest DMCUB firmware; `debugfs`, `python3`,
  `lspci` and `dmesg` are all there. `sudo` works without a password in the live session.
- **Also fine: Ubuntu Desktop LTS** (GNOME) with its HWE kernel. Use "Try Ubuntu".
- Any kernel from **6.8** on supports Mendocino; newer is better. Note the kernel version in the results.
- **The desktop environment does not matter** for the DMCUB: GNOME (the default on both) is fine. The scenarios
  that change the display power state are run **from a text console** (Ctrl+Alt+F3), so the compositor does not
  get in the way. Do not pick a distro without `amdgpu` firmware (minimal / "netinstall" images).

### Making the sticks and booting

1. On the Mac, write the ISO to stick 1 with **Fedora Media Writer** or **balenaEtcher** (Ubuntu: same).
2. Format stick 2 as exFAT (Disk Utility), label it `CAPTURE`.
3. Copy this file **and** the script from section 3 to stick 2 (both are in the repo: `docs/porte-610m/LINUX-DMCUB-CAPTURE.md`
   and `docs/porte-610m/tools/dmcub_capture.py`; the script is the same as the block in section 3).
4. Shut the laptop down, plug stick 1 in, power on and press **F12** (Lenovo boot menu). Pick the USB stick
   directly, **not** OpenCore. Secure Boot can stay as it is (Fedora and Ubuntu are signed).
5. Choose "Start Fedora Live" / "Try Ubuntu". Do **not** install.

For each boot below you edit the kernel command line once: at the boot menu press **e**, go to the line that
starts with `linux`, add the words given, then **Ctrl+X** (or F10) to boot. Nothing is saved.

---

## 2. The two boots

### Boot A: the GOP's state, before `amdgpu` touches anything

Add to the kernel line: `modprobe.blacklist=amdgpu 3`

(`3` = text console, no desktop; the screen stays on the firmware framebuffer.)

Log in (Fedora live: user `liveuser`, no password; Ubuntu: `ubuntu`), then:

```sh
sudo mkdir -p /mnt/cap && sudo mount /dev/disk/by-label/CAPTURE /mnt/cap   # stick 2
cd /mnt/cap
sudo python3 dmcub_capture.py A1-gop-before-amdgpu --mmio     # registers through the PCI BAR, read only
sudo modprobe amdgpu                                          # the screen blinks: amdgpu takes over
sleep 5
sudo python3 dmcub_capture.py A2-after-modprobe               # debugfs: registers, mailbox, trace, fw state
sudo sync; sudo umount /mnt/cap
```

This is the most valuable pair: **exactly what `amdgpu` changed in the DMCUB** (windows, regions, boot options,
inbox, firmware) compared with what the GOP left, which is what macOS sees.

If `--mmio` fails (some kernels refuse to map a BAR), skip A1 and still do A2.

### Boot B: normal desktop, display events

Add to the kernel line: `drm.debug=0x1e log_buf_len=16M`

Let GNOME come up, open a terminal (or go straight to the console with **Ctrl+Alt+F3** and log in), then:

```sh
sudo mkdir -p /mnt/cap && sudo mount /dev/disk/by-label/CAPTURE /mnt/cap
cd /mnt/cap
D=$(dirname $(ls /sys/kernel/debug/dri/*/amdgpu_firmware_info | head -1))
echo 0xffff | sudo tee $D/amdgpu_dm_dmub_trace_mask      # more DMUB trace (optional; fails harmlessly if absent)

sudo python3 dmcub_capture.py B1-desktop-idle
```

Then, **from the text console** (Ctrl+Alt+F3, log in):

```sh
cd /mnt/cap
sudo systemctl isolate multi-user.target                  # stop the desktop: fbcon takes the panel
sleep 3; sudo python3 dmcub_capture.py B2-console
sudo setterm --blank force --term /dev/tty3 </dev/tty3     # panel off (DPMS)
sleep 3; sudo python3 dmcub_capture.py B3-panel-off
sudo setterm --blank poke --term /dev/tty3 </dev/tty3      # panel on again
sleep 3; sudo python3 dmcub_capture.py B4-panel-on
```

HDMI (if you have a monitor): plug the cable in while on the console, wait 10 s, then

```sh
sleep 10; sudo python3 dmcub_capture.py B5-hdmi-plugged
sudo systemctl isolate graphical.target                    # desktop back; GNOME extends to the monitor
sleep 15; sudo python3 dmcub_capture.py B6-hdmi-desktop
```

Unplug, then `sudo python3 dmcub_capture.py B7-hdmi-unplugged`. Finish with `sudo sync; sudo umount /mnt/cap`.

Every run writes a folder `dmcub-capture/<label>/` on stick 2. Bring the whole `dmcub-capture` folder back to the
Mac (`~/Radeon610M-kexts/linux-capture/`).

---

## 3. The capture script (`dmcub_capture.py`)

Read only. In debugfs mode it reads `amdgpu_regs` (register dword `r` at byte offset `4*r`) and `amdgpu_vram`;
in `--mmio` mode (no `amdgpu` bound) it maps the register BAR (`resource5`) and the VRAM BAR (`resource0`) of the
GPU **read-only**. It never writes a register.

```python
#!/usr/bin/env python3
"""Read-only capture of the DCN 3.1.6 / DMCUB state of the Radeon 610M for the macOS port.

  sudo python3 dmcub_capture.py LABEL [--mmio]

Writes dmcub-capture/LABEL/ next to this script. Debugfs mode needs amdgpu loaded; --mmio needs it NOT bound
(boot with modprobe.blacklist=amdgpu). Register numbers are absolute dword addresses (Linux
dcn_3_1_6_offset.h: DCN segment base + offset; segments 0x12, 0xC0, 0x34C0, 0x9000, 0x02403C00).
"""
import glob, mmap, os, re, struct, subprocess, sys, time

REGS = """
0x00109 DCCG_GATE_DISABLE_CNTL4
0x00134 DCCG_GATE_DISABLE_CNTL
0x0013c DCCG_GATE_DISABLE_CNTL2
0x0351a DCCG_GATE_DISABLE_CNTL3
0x03541 DOMAIN0_PG_STATUS
0x03543 DOMAIN1_PG_STATUS
0x03545 DOMAIN2_PG_STATUS
0x03547 DOMAIN3_PG_STATUS
0x0354a DOMAIN16_PG_STATUS
0x0354c DOMAIN17_PG_STATUS
0x0354e DOMAIN18_PG_STATUS
0x03553 DC_IP_REQUEST_CNTL
0x0358b DMU_CLK_CNTL
0x0358c DMU_MEM_PWR_CNTL
0x03596 DMU_MISC_ALLOW_DS_FORCE
0x03609 DMU_INTERRUPT_DEST
0x0360a DMU_INTERRUPT_DEST2
0x0361f DIO_INTERRUPT_DEST
0x0363a DMCUB_RBBMIF_SEC_CNTL
0x0364e DMCUB_REGION0_OFFSET
0x0364f DMCUB_REGION0_OFFSET_HIGH
0x03650 DMCUB_REGION1_OFFSET
0x03651 DMCUB_REGION1_OFFSET_HIGH
0x03652 DMCUB_REGION2_OFFSET
0x03653 DMCUB_REGION2_OFFSET_HIGH
0x03656 DMCUB_REGION4_OFFSET
0x03657 DMCUB_REGION4_OFFSET_HIGH
0x03658 DMCUB_REGION5_OFFSET
0x03659 DMCUB_REGION5_OFFSET_HIGH
0x0365a DMCUB_REGION6_OFFSET
0x0365b DMCUB_REGION6_OFFSET_HIGH
0x0365c DMCUB_REGION7_OFFSET
0x0365d DMCUB_REGION7_OFFSET_HIGH
0x0365e DMCUB_REGION0_TOP_ADDRESS
0x0365f DMCUB_REGION1_TOP_ADDRESS
0x03660 DMCUB_REGION2_TOP_ADDRESS
0x03661 DMCUB_REGION4_TOP_ADDRESS
0x03662 DMCUB_REGION5_TOP_ADDRESS
0x03663 DMCUB_REGION6_TOP_ADDRESS
0x03664 DMCUB_REGION7_TOP_ADDRESS
0x03665 DMCUB_REGION3_CW0_BASE_ADDRESS
0x03666 DMCUB_REGION3_CW1_BASE_ADDRESS
0x03667 DMCUB_REGION3_CW2_BASE_ADDRESS
0x03668 DMCUB_REGION3_CW3_BASE_ADDRESS
0x03669 DMCUB_REGION3_CW4_BASE_ADDRESS
0x0366a DMCUB_REGION3_CW5_BASE_ADDRESS
0x0366b DMCUB_REGION3_CW6_BASE_ADDRESS
0x0366c DMCUB_REGION3_CW7_BASE_ADDRESS
0x0366d DMCUB_REGION3_CW0_TOP_ADDRESS
0x0366e DMCUB_REGION3_CW1_TOP_ADDRESS
0x0366f DMCUB_REGION3_CW2_TOP_ADDRESS
0x03670 DMCUB_REGION3_CW3_TOP_ADDRESS
0x03671 DMCUB_REGION3_CW4_TOP_ADDRESS
0x03672 DMCUB_REGION3_CW5_TOP_ADDRESS
0x03673 DMCUB_REGION3_CW6_TOP_ADDRESS
0x03674 DMCUB_REGION3_CW7_TOP_ADDRESS
0x03675 DMCUB_REGION3_CW0_OFFSET
0x03676 DMCUB_REGION3_CW0_OFFSET_HIGH
0x03677 DMCUB_REGION3_CW1_OFFSET
0x03678 DMCUB_REGION3_CW1_OFFSET_HIGH
0x03679 DMCUB_REGION3_CW2_OFFSET
0x0367a DMCUB_REGION3_CW2_OFFSET_HIGH
0x0367b DMCUB_REGION3_CW3_OFFSET
0x0367c DMCUB_REGION3_CW3_OFFSET_HIGH
0x0367d DMCUB_REGION3_CW4_OFFSET
0x0367e DMCUB_REGION3_CW4_OFFSET_HIGH
0x0367f DMCUB_REGION3_CW5_OFFSET
0x03680 DMCUB_REGION3_CW5_OFFSET_HIGH
0x03681 DMCUB_REGION3_CW6_OFFSET
0x03682 DMCUB_REGION3_CW6_OFFSET_HIGH
0x03683 DMCUB_REGION3_CW7_OFFSET
0x03684 DMCUB_REGION3_CW7_OFFSET_HIGH
0x03685 DMCUB_INTERRUPT_ENABLE
0x03686 DMCUB_INTERRUPT_ACK
0x03687 DMCUB_INTERRUPT_STATUS
0x03688 DMCUB_INTERRUPT_TYPE
0x03689 DMCUB_EXT_INTERRUPT_STATUS
0x0368a DMCUB_EXT_INTERRUPT_CTXID
0x0368b DMCUB_EXT_INTERRUPT_ACK
0x0368c DMCUB_INST_FETCH_FAULT_ADDR
0x0368d DMCUB_DATA_WRITE_FAULT_ADDR
0x0368e DMCUB_SEC_CNTL
0x0368f DMCUB_MEM_CNTL
0x03690 DMCUB_INBOX0_BASE_ADDRESS
0x03691 DMCUB_INBOX0_SIZE
0x03692 DMCUB_INBOX0_WPTR
0x03693 DMCUB_INBOX0_RPTR
0x03694 DMCUB_INBOX1_BASE_ADDRESS
0x03695 DMCUB_INBOX1_SIZE
0x03696 DMCUB_INBOX1_WPTR
0x03697 DMCUB_INBOX1_RPTR
0x03698 DMCUB_OUTBOX0_BASE_ADDRESS
0x03699 DMCUB_OUTBOX0_SIZE
0x0369a DMCUB_OUTBOX0_WPTR
0x0369b DMCUB_OUTBOX0_RPTR
0x0369c DMCUB_OUTBOX1_BASE_ADDRESS
0x0369d DMCUB_OUTBOX1_SIZE
0x0369e DMCUB_OUTBOX1_WPTR
0x0369f DMCUB_OUTBOX1_RPTR
0x036a0 DMCUB_TIMER_TRIGGER0
0x036a1 DMCUB_TIMER_TRIGGER1
0x036a2 DMCUB_TIMER_WINDOW
0x036a3 DMCUB_SCRATCH0
0x036a4 DMCUB_SCRATCH1
0x036a5 DMCUB_SCRATCH2
0x036a6 DMCUB_SCRATCH3
0x036a7 DMCUB_SCRATCH4
0x036a8 DMCUB_SCRATCH5
0x036a9 DMCUB_SCRATCH6
0x036aa DMCUB_SCRATCH7
0x036ab DMCUB_SCRATCH8
0x036ac DMCUB_SCRATCH9
0x036ad DMCUB_SCRATCH10
0x036ae DMCUB_SCRATCH11
0x036af DMCUB_SCRATCH12
0x036b0 DMCUB_SCRATCH13
0x036b1 DMCUB_SCRATCH14
0x036b2 DMCUB_SCRATCH15
0x036b6 DMCUB_CNTL
0x036b7 DMCUB_GPINT_DATAIN0
0x036b8 DMCUB_GPINT_DATAIN1
0x036b9 DMCUB_GPINT_DATAOUT
0x036ba DMCUB_UNDEFINED_ADDRESS_FAULT_ADDR
0x036bb DMCUB_LS_WAKE_INT_ENABLE
0x036bc DMCUB_MEM_PWR_CNTL
0x036bd DMCUB_TIMER_CURRENT
0x036bf DMCUB_PROC_ID
0x036c0 DMCUB_CNTL2
0x03806 DMU_IF_ERR_STATUS
0x0392f DCHUBBUB_SDPIF_CFG0
0x03930 DCHUBBUB_SDPIF_CFG1
0x03931 DCHUBBUB_SDPIF_CFG2
0x03935 DCN_VM_FB_LOCATION_BASE
0x03936 DCN_VM_FB_LOCATION_TOP
0x03937 DCN_VM_FB_OFFSET
0x03938 DCN_VM_AGP_BOT
0x03939 DCN_VM_AGP_TOP
0x0393a DCN_VM_AGP_BASE
0x0393b DCN_VM_LOCAL_HBM_ADDRESS_START
0x0393c DCN_VM_LOCAL_HBM_ADDRESS_END
0x0393d DCN_VM_LOCAL_HBM_ADDRESS_LOCK_CNTL
0x0393e DCHUBBUB_SDPIF_PIPE_SEC_LVL
0x0393f DCHUBBUB_SDPIF_PIPE_DMDATA_SEC_LVL
0x03943 DCHUBBUB_SDPIF_MEM_PWR_CTRL
0x03944 DCHUBBUB_SDPIF_MEM_PWR_STATUS
0x039bc DCHUBBUB_ARB_DRAM_STATE_CNTL
0x03a19 DCN_VM_CONTEXT0_CNTL
0x03a1a DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_HI32
0x03a1b DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_LO32
0x03a1c DCN_VM_CONTEXT0_PAGE_TABLE_START_ADDR_HI32
0x03a1d DCN_VM_CONTEXT0_PAGE_TABLE_START_ADDR_LO32
0x03a1e DCN_VM_CONTEXT0_PAGE_TABLE_END_ADDR_HI32
0x03a1f DCN_VM_CONTEXT0_PAGE_TABLE_END_ADDR_LO32
0x03a20 DCN_VM_CONTEXT1_CNTL
0x03a21 DCN_VM_CONTEXT1_PAGE_TABLE_BASE_ADDR_HI32
0x03a22 DCN_VM_CONTEXT1_PAGE_TABLE_BASE_ADDR_LO32
0x03a23 DCN_VM_CONTEXT1_PAGE_TABLE_START_ADDR_HI32
0x03a24 DCN_VM_CONTEXT1_PAGE_TABLE_START_ADDR_LO32
0x03a25 DCN_VM_CONTEXT1_PAGE_TABLE_END_ADDR_HI32
0x03a26 DCN_VM_CONTEXT1_PAGE_TABLE_END_ADDR_LO32
0x03a27 DCN_VM_CONTEXT2_CNTL
0x03a28 DCN_VM_CONTEXT2_PAGE_TABLE_BASE_ADDR_HI32
0x03a29 DCN_VM_CONTEXT2_PAGE_TABLE_BASE_ADDR_LO32
0x03a2a DCN_VM_CONTEXT2_PAGE_TABLE_START_ADDR_HI32
0x03a2b DCN_VM_CONTEXT2_PAGE_TABLE_START_ADDR_LO32
0x03a2c DCN_VM_CONTEXT2_PAGE_TABLE_END_ADDR_HI32
0x03a2d DCN_VM_CONTEXT2_PAGE_TABLE_END_ADDR_LO32
0x03a2e DCN_VM_CONTEXT3_CNTL
0x03a2f DCN_VM_CONTEXT3_PAGE_TABLE_BASE_ADDR_HI32
0x03a30 DCN_VM_CONTEXT3_PAGE_TABLE_BASE_ADDR_LO32
0x03a31 DCN_VM_CONTEXT3_PAGE_TABLE_START_ADDR_HI32
0x03a32 DCN_VM_CONTEXT3_PAGE_TABLE_START_ADDR_LO32
0x03a33 DCN_VM_CONTEXT3_PAGE_TABLE_END_ADDR_HI32
0x03a34 DCN_VM_CONTEXT3_PAGE_TABLE_END_ADDR_LO32
0x03a35 DCN_VM_CONTEXT4_CNTL
0x03a36 DCN_VM_CONTEXT4_PAGE_TABLE_BASE_ADDR_HI32
0x03a37 DCN_VM_CONTEXT4_PAGE_TABLE_BASE_ADDR_LO32
0x03a38 DCN_VM_CONTEXT4_PAGE_TABLE_START_ADDR_HI32
0x03a39 DCN_VM_CONTEXT4_PAGE_TABLE_START_ADDR_LO32
0x03a3a DCN_VM_CONTEXT4_PAGE_TABLE_END_ADDR_HI32
0x03a3b DCN_VM_CONTEXT4_PAGE_TABLE_END_ADDR_LO32
0x03a3c DCN_VM_CONTEXT5_CNTL
0x03a3d DCN_VM_CONTEXT5_PAGE_TABLE_BASE_ADDR_HI32
0x03a3e DCN_VM_CONTEXT5_PAGE_TABLE_BASE_ADDR_LO32
0x03a3f DCN_VM_CONTEXT5_PAGE_TABLE_START_ADDR_HI32
0x03a40 DCN_VM_CONTEXT5_PAGE_TABLE_START_ADDR_LO32
0x03a41 DCN_VM_CONTEXT5_PAGE_TABLE_END_ADDR_HI32
0x03a42 DCN_VM_CONTEXT5_PAGE_TABLE_END_ADDR_LO32
0x03a43 DCN_VM_CONTEXT6_CNTL
0x03a44 DCN_VM_CONTEXT6_PAGE_TABLE_BASE_ADDR_HI32
0x03a45 DCN_VM_CONTEXT6_PAGE_TABLE_BASE_ADDR_LO32
0x03a46 DCN_VM_CONTEXT6_PAGE_TABLE_START_ADDR_HI32
0x03a47 DCN_VM_CONTEXT6_PAGE_TABLE_START_ADDR_LO32
0x03a48 DCN_VM_CONTEXT6_PAGE_TABLE_END_ADDR_HI32
0x03a49 DCN_VM_CONTEXT6_PAGE_TABLE_END_ADDR_LO32
0x03a4a DCN_VM_CONTEXT7_CNTL
0x03a4b DCN_VM_CONTEXT7_PAGE_TABLE_BASE_ADDR_HI32
0x03a4c DCN_VM_CONTEXT7_PAGE_TABLE_BASE_ADDR_LO32
0x03a4d DCN_VM_CONTEXT7_PAGE_TABLE_START_ADDR_HI32
0x03a4e DCN_VM_CONTEXT7_PAGE_TABLE_START_ADDR_LO32
0x03a4f DCN_VM_CONTEXT7_PAGE_TABLE_END_ADDR_HI32
0x03a50 DCN_VM_CONTEXT7_PAGE_TABLE_END_ADDR_LO32
0x03a51 DCN_VM_CONTEXT8_CNTL
0x03a52 DCN_VM_CONTEXT8_PAGE_TABLE_BASE_ADDR_HI32
0x03a53 DCN_VM_CONTEXT8_PAGE_TABLE_BASE_ADDR_LO32
0x03a54 DCN_VM_CONTEXT8_PAGE_TABLE_START_ADDR_HI32
0x03a55 DCN_VM_CONTEXT8_PAGE_TABLE_START_ADDR_LO32
0x03a56 DCN_VM_CONTEXT8_PAGE_TABLE_END_ADDR_HI32
0x03a57 DCN_VM_CONTEXT8_PAGE_TABLE_END_ADDR_LO32
0x03a58 DCN_VM_CONTEXT9_CNTL
0x03a59 DCN_VM_CONTEXT9_PAGE_TABLE_BASE_ADDR_HI32
0x03a5a DCN_VM_CONTEXT9_PAGE_TABLE_BASE_ADDR_LO32
0x03a5b DCN_VM_CONTEXT9_PAGE_TABLE_START_ADDR_HI32
0x03a5c DCN_VM_CONTEXT9_PAGE_TABLE_START_ADDR_LO32
0x03a5d DCN_VM_CONTEXT9_PAGE_TABLE_END_ADDR_HI32
0x03a5e DCN_VM_CONTEXT9_PAGE_TABLE_END_ADDR_LO32
0x03a5f DCN_VM_CONTEXT10_CNTL
0x03a60 DCN_VM_CONTEXT10_PAGE_TABLE_BASE_ADDR_HI32
0x03a61 DCN_VM_CONTEXT10_PAGE_TABLE_BASE_ADDR_LO32
0x03a62 DCN_VM_CONTEXT10_PAGE_TABLE_START_ADDR_HI32
0x03a63 DCN_VM_CONTEXT10_PAGE_TABLE_START_ADDR_LO32
0x03a64 DCN_VM_CONTEXT10_PAGE_TABLE_END_ADDR_HI32
0x03a65 DCN_VM_CONTEXT10_PAGE_TABLE_END_ADDR_LO32
0x03a66 DCN_VM_CONTEXT11_CNTL
0x03a67 DCN_VM_CONTEXT11_PAGE_TABLE_BASE_ADDR_HI32
0x03a68 DCN_VM_CONTEXT11_PAGE_TABLE_BASE_ADDR_LO32
0x03a69 DCN_VM_CONTEXT11_PAGE_TABLE_START_ADDR_HI32
0x03a6a DCN_VM_CONTEXT11_PAGE_TABLE_START_ADDR_LO32
0x03a6b DCN_VM_CONTEXT11_PAGE_TABLE_END_ADDR_HI32
0x03a6c DCN_VM_CONTEXT11_PAGE_TABLE_END_ADDR_LO32
0x03a6d DCN_VM_CONTEXT12_CNTL
0x03a6e DCN_VM_CONTEXT12_PAGE_TABLE_BASE_ADDR_HI32
0x03a6f DCN_VM_CONTEXT12_PAGE_TABLE_BASE_ADDR_LO32
0x03a70 DCN_VM_CONTEXT12_PAGE_TABLE_START_ADDR_HI32
0x03a71 DCN_VM_CONTEXT12_PAGE_TABLE_START_ADDR_LO32
0x03a72 DCN_VM_CONTEXT12_PAGE_TABLE_END_ADDR_HI32
0x03a73 DCN_VM_CONTEXT12_PAGE_TABLE_END_ADDR_LO32
0x03a74 DCN_VM_CONTEXT13_CNTL
0x03a75 DCN_VM_CONTEXT13_PAGE_TABLE_BASE_ADDR_HI32
0x03a76 DCN_VM_CONTEXT13_PAGE_TABLE_BASE_ADDR_LO32
0x03a77 DCN_VM_CONTEXT13_PAGE_TABLE_START_ADDR_HI32
0x03a78 DCN_VM_CONTEXT13_PAGE_TABLE_START_ADDR_LO32
0x03a79 DCN_VM_CONTEXT13_PAGE_TABLE_END_ADDR_HI32
0x03a7a DCN_VM_CONTEXT13_PAGE_TABLE_END_ADDR_LO32
0x03a7b DCN_VM_CONTEXT14_CNTL
0x03a7c DCN_VM_CONTEXT14_PAGE_TABLE_BASE_ADDR_HI32
0x03a7d DCN_VM_CONTEXT14_PAGE_TABLE_BASE_ADDR_LO32
0x03a7e DCN_VM_CONTEXT14_PAGE_TABLE_START_ADDR_HI32
0x03a7f DCN_VM_CONTEXT14_PAGE_TABLE_START_ADDR_LO32
0x03a80 DCN_VM_CONTEXT14_PAGE_TABLE_END_ADDR_HI32
0x03a81 DCN_VM_CONTEXT14_PAGE_TABLE_END_ADDR_LO32
0x03a82 DCN_VM_CONTEXT15_CNTL
0x03a83 DCN_VM_CONTEXT15_PAGE_TABLE_BASE_ADDR_HI32
0x03a84 DCN_VM_CONTEXT15_PAGE_TABLE_BASE_ADDR_LO32
0x03a85 DCN_VM_CONTEXT15_PAGE_TABLE_START_ADDR_HI32
0x03a86 DCN_VM_CONTEXT15_PAGE_TABLE_START_ADDR_LO32
0x03a87 DCN_VM_CONTEXT15_PAGE_TABLE_END_ADDR_HI32
0x03a88 DCN_VM_CONTEXT15_PAGE_TABLE_END_ADDR_LO32
0x03a89 DCN_VM_DEFAULT_ADDR_MSB
0x03a8a DCN_VM_DEFAULT_ADDR_LSB
0x03a8b DCN_VM_FAULT_CNTL
0x03a8c DCN_VM_FAULT_STATUS
0x03a8d DCN_VM_FAULT_ADDR_MSB
0x03a8e DCN_VM_FAULT_ADDR_LSB
0x03aa5 HUBP0_DCSURF_SURFACE_CONFIG
0x03aca HUBPREQ0_DCSURF_PRIMARY_SURFACE_ADDRESS
0x03acb HUBPREQ0_DCSURF_PRIMARY_SURFACE_ADDRESS_HIGH
0x03acc HUBPREQ0_DCSURF_PRIMARY_SURFACE_ADDRESS_C
0x03acd HUBPREQ0_DCSURF_PRIMARY_SURFACE_ADDRESS_HIGH_C
0x03ad2 HUBPREQ0_DCSURF_PRIMARY_META_SURFACE_ADDRESS
0x03ad3 HUBPREQ0_DCSURF_PRIMARY_META_SURFACE_ADDRESS_HIGH
0x03ad4 HUBPREQ0_DCSURF_PRIMARY_META_SURFACE_ADDRESS_C
0x03ad5 HUBPREQ0_DCSURF_PRIMARY_META_SURFACE_ADDRESS_HIGH_C
0x05001 OTG0_OTG_CONTROL
0x0538a DIO_SCRATCH0
0x0538b DIO_SCRATCH1
0x0538c DIO_SCRATCH2
0x0538d DIO_SCRATCH3
0x0538e DIO_SCRATCH4
0x0538f DIO_SCRATCH5
0x05390 DIO_SCRATCH6
0x05391 DIO_SCRATCH7
0x0539d DIO_MEM_PWR_STATUS
0x0539e DIO_MEM_PWR_CTRL
0x0539f DIO_MEM_PWR_CTRL2
0x053a0 DIO_CLK_CNTL
0x053a4 DIO_POWER_MANAGEMENT_CNTL
0x053b2 DIO_CLK_CNTL2
0x053b3 DIO_CLK_CNTL3
0x053bf DIO_HDMI_RXSTATUS_TIMER_CONTROL
0x053c0 DIO_PSP_INTERRUPT_STATUS
0x053c1 DIO_PSP_INTERRUPT_CLEAR
0x053c2 DIO_GENERIC_INTERRUPT_MESSAGE
0x053c3 DIO_GENERIC_INTERRUPT_CLEAR
0x053c4 DIO_LINKA_CNTL
0x053c5 DIO_LINKB_CNTL
0x053c6 DIO_LINKC_CNTL
0x053c7 DIO_LINKD_CNTL
0x053c8 DIO_LINKE_CNTL
0x053c9 DIO_LINKF_CNTL
0x053d4 HPD0_DC_HPD_INT_STATUS
0x053dc HPD1_DC_HPD_INT_STATUS
0x053e4 HPD2_DC_HPD_INT_STATUS
0x053ec HPD3_DC_HPD_INT_STATUS
0x053f4 HPD4_DC_HPD_INT_STATUS
0x05412 DP_AUX0_AUX_ARB_CONTROL
0x05570 DIG0_DIG_BE_CNTL
0x05670 DIG1_DIG_BE_CNTL
"""

def sh(cmd):
    try:
        return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=60).stdout
    except Exception as e:
        return "ERROR %s\n" % e

def gpu_pci():
    for d in glob.glob("/sys/bus/pci/devices/*"):
        try:
            if open(d + "/vendor").read().strip() == "0x1002" and open(d + "/class").read().startswith("0x03"):
                return d
        except OSError:
            pass
    return None

class Debugfs:
    def __init__(self):
        cands = [os.path.dirname(p) for p in glob.glob("/sys/kernel/debug/dri/*/amdgpu_firmware_info")]
        if not cands:
            sys.exit("no amdgpu debugfs (is amdgpu loaded? is debugfs mounted?)")
        self.dir = cands[0]
        self.regs = os.open(self.dir + "/amdgpu_regs", os.O_RDONLY)
        self.vram = os.open(self.dir + "/amdgpu_vram", os.O_RDONLY)
    def reg(self, r):
        try:
            return struct.unpack("<I", os.pread(self.regs, 4, r * 4))[0]
        except OSError:
            return None
    def vread(self, off, n):
        try:
            return os.pread(self.vram, n, off)
        except OSError:
            return b""

class Mmio:
    def __init__(self):
        d = gpu_pci()
        if not d:
            sys.exit("no AMD display device on PCI")
        if os.path.exists(d + "/driver"):
            sys.exit("a driver is bound to %s: use debugfs mode, or boot with modprobe.blacklist=amdgpu" % d)
        self.dir = d
        def mapres(n):
            p = "%s/resource%d" % (d, n)
            size = os.path.getsize(p)
            fd = os.open(p, os.O_RDONLY | os.O_SYNC)
            return mmap.mmap(fd, size, mmap.MAP_SHARED, mmap.PROT_READ), size
        self.mm, self.mmsize = mapres(5)
        try:
            self.vr, self.vrsize = mapres(0)
        except OSError:
            self.vr, self.vrsize = None, 0
    def reg(self, r):
        if r * 4 + 4 > self.mmsize:
            return None
        return struct.unpack_from("<I", self.mm, r * 4)[0]
    def vread(self, off, n):
        if self.vr and off + n <= self.vrsize:
            return bytes(self.vr[off:off + n])
        # APU: VRAM is a carve-out of system RAM at DCN_VM_FB_OFFSET << 24 and BAR0 only shows the first 256 MB.
        # Read-only mmap of /dev/mem (read() is refused above high_memory; the carve-out is "Reserved", so allowed).
        phys = (self.reg(0x3937) & 0xFFFFFF) << 24
        if not phys:
            return b""
        try:
            fd = os.open("/dev/mem", os.O_RDONLY | os.O_SYNC)
            a = (phys + off) & ~0xFFF
            m = mmap.mmap(fd, (phys + off + n - a + 0xFFF) & ~0xFFF, mmap.MAP_SHARED, mmap.PROT_READ, offset=a)
            b = bytes(m[phys + off - a:phys + off - a + n])
            m.close(); os.close(fd)
            return b
        except (OSError, ValueError):
            return b""

# dmub_cmd.h: header = type:8 sub_type:8 ret_status:1 multi_cmd_pending:1 is_reg_based:1 rsvd:5 payload_bytes:6
CMD = {0: "NULL", 5: "PLAT_54186_WA", 6: "QUERY_FEATURE_CAPS", 8: "GET_VISUAL_CONFIRM_COLOR", 64: "PSR", 65: "MALL",
       66: "ABM", 67: "UPDATE_DIRTY_RECT", 68: "UPDATE_CURSOR_INFO", 69: "HW_LOCK", 70: "DP_AUX_ACCESS",
       71: "OUTBOX1_ENABLE", 72: "IDLE_OPT", 73: "CLK_MGR", 74: "PANEL_CNTL", 75: "CAB_FOR_SS",
       76: "FW_ASSISTED_MCLK_SWITCH", 77: "DPIA", 79: "EDID_CEA", 81: "GET_USBC_CABLE_ID", 82: "QUERY_HPD_STATE",
       83: "REPLAY", 85: "SECURE_DISPLAY", 86: "DPIA_HPD_INT_ENABLE", 91: "IPS", 128: "VBIOS"}
SUB = {66: {0: "INIT_CONFIG", 1: "SET_PIPE", 2: "SET_BACKLIGHT", 3: "SET_LEVEL", 4: "SET_AMBIENT_LEVEL",
            5: "SET_PWM_FRAC", 6: "PAUSE", 7: "SAVE_RESTORE", 8: "QUERY_CAPS"},
       73: {0: "NOTIFY_CLOCKS"},
       128: {0: "DIGX_ENCODER_CONTROL", 1: "DIG1_TRANSMITTER_CONTROL", 2: "SET_PIXEL_CLOCK",
             3: "ENABLE_DISP_POWER_GATING", 15: "LVTMA_CONTROL", 26: "TRANSMITTER_QUERY_DP_ALT",
             28: "DOMAIN_CONTROL", 29: "TRANSMITTER_SET_PHY_FSM"}}

def decode_ring(raw, rptr, wptr):
    """One line per 64-byte command, oldest first, starting at wptr (the ring wraps). '>' marks rptr..wptr."""
    n = len(raw) // 64
    lines = ["# slot type sub ret/multi/reg payload | first 32 payload bytes   (* = not yet consumed: rptr..wptr)\n"]
    for k in range(n):
        o = (wptr + k * 64) % (n * 64)
        c = raw[o:o + 64]
        if not any(c):
            continue
        pend = (o - rptr) % (n * 64) < (wptr - rptr) % (n * 64)
        lines.append("%s%04x %-22s %-26s %d/%d/%d %2d | %s\n" % ("*" if pend else " ", o, CMD.get(c[0], "?%d" % c[0]),
                     SUB.get(c[0], {}).get(c[1], str(c[1])), c[2] & 1, c[2] >> 1 & 1, c[2] >> 2 & 1, c[3] & 0x3F,
                     c[4:36].hex()))
    return "".join(lines)

def hexdump(b, base=0):
    out = []
    for i in range(0, len(b), 16):
        out.append("%08x: %s\n" % (base + i, " ".join("%02x" % c for c in b[i:i + 16])))
    return "".join(out)

def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    label, mmio = sys.argv[1], "--mmio" in sys.argv
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dmcub-capture", label)
    os.makedirs(out, exist_ok=True)
    w = lambda name, text: open(os.path.join(out, name), "w").write(text)
    w("meta.txt", "label %s\nmode %s\ntime %s\n\n%s\n%s\n%s\n" % (label, "mmio" if mmio else "debugfs", time.ctime(),
      sh("uname -a"), sh("cat /proc/cmdline"), sh("lspci -nnk -d 1002:")))
    w("dmesg.txt", sh("dmesg"))
    src = Mmio() if mmio else Debugfs()

    # registers
    names, vals = [], {}
    lines = []
    for l in REGS.strip().splitlines():
        a, n = l.split()
        a = int(a, 16)
        v = src.reg(a)
        vals[n] = v
        lines.append("%05x %-48s %s\n" % (a, n, "--------" if v is None else "%08x" % v))
    w("regs.txt", "".join(lines))
    g = lambda n: vals.get(n) or 0

    # DMCUB windows: where the inbox, the outboxes, the trace and the fw state live
    fb_base = None
    m = re.search(r"VRAM:\s+\d+M\s+0x([0-9A-Fa-f]+)", open(os.path.join(out, "dmesg.txt")).read())
    if m:
        fb_base = int(m.group(1), 16)
    if fb_base is None and g("DCN_VM_FB_LOCATION_BASE"):
        fb_base = (g("DCN_VM_FB_LOCATION_BASE") & 0xFFFFFF) << 24
    # (name, lo, hi, mc offset, enable). The CW registers keep 28 bits: the driver uses them at 0x6n000000
    # (dmub_srv.c DMUB_CWn_BASE), so a 0x0/0x6 top nibble is the same window. REGION4/5 sit at fixed bases.
    wins = []
    for i in range(8):
        base, top = g("DMCUB_REGION3_CW%d_BASE_ADDRESS" % i), g("DMCUB_REGION3_CW%d_TOP_ADDRESS" % i)
        off = g("DMCUB_REGION3_CW%d_OFFSET_HIGH" % i) << 32 | g("DMCUB_REGION3_CW%d_OFFSET" % i)
        wins.append(("CW%d" % i, base & 0x0FFFFFFF, top & 0x0FFFFFFF, off, top >> 31))
    for r, fixed in ((4, 0x80000000), (5, 0xA0000000)):
        top = g("DMCUB_REGION%d_TOP_ADDRESS" % r)
        off = g("DMCUB_REGION%d_OFFSET_HIGH" % r) << 32 | g("DMCUB_REGION%d_OFFSET" % r)
        wins.append(("REGION%d" % r, fixed, fixed + (top & 0x7FFFFFFF), off, top >> 31))
    txt = "fb_base %s\n" % (hex(fb_base) if fb_base is not None else "unknown")
    for n, b, t, o, en in wins:
        txt += "%-8s dmcub %08x..%08x  mc %016x  enable-bit %u\n" % (n, b, t, o, en)
    def to_vram(dmcub_addr):
        for n, b, t, o, en in wins:
            a = dmcub_addr & 0x0FFFFFFF if n.startswith("CW") and dmcub_addr >> 28 in (0x0, 0x6) else dmcub_addr
            if en and o and b <= a <= t:
                mc = o + (a - b)
                return n, mc, (mc - fb_base) if fb_base is not None and mc >= fb_base else None
        return None, None, None
    for box in ("INBOX0", "INBOX1", "OUTBOX0", "OUTBOX1"):
        base, size = g("DMCUB_%s_BASE_ADDRESS" % box), g("DMCUB_%s_SIZE" % box)
        rp, wp = g("DMCUB_%s_RPTR" % box), g("DMCUB_%s_WPTR" % box)
        win, mc, voff = to_vram(base) if base else (None, None, None)
        txt += "%s base %08x size %x rptr %x wptr %x -> %s mc %s vram %s\n" % (box, base, size, rp, wp, win,
               hex(mc) if mc else "-", hex(voff) if voff is not None else "-")
        if voff is not None and 0 < size <= 0x20000:
            raw = src.vread(voff, size)
            w("%s.hex" % box.lower(), hexdump(raw, base))
            if box in ("INBOX1", "OUTBOX1") and raw:
                w("%s_cmds.txt" % box.lower(), decode_ring(raw, rp, wp))
    w("windows.txt", txt)

    # raw copy of every enabled window backed by VRAM (CW6 = fw state, CW5 = trace: works when debugfs refuses)
    roles = {"CW3": "data", "CW4": "mailbox", "CW5": "trace", "CW6": "fw_state", "CW7": "cw7", "REGION4": "region4"}
    for n, b, t, o, en in wins:
        size = (t - b + (1 if n.startswith("REGION") else 0) + 3) & ~3   # CW top is exclusive, REGION top inclusive
        if n in roles and en and o and fb_base is not None and o >= fb_base and 0 < size <= 0x100000:
            raw = src.vread(o - fb_base, size)
            if raw:
                open(os.path.join(out, "win_%s_%s.bin" % (n, roles[n])), "wb").write(raw)

    # what amdgpu itself shows
    if not mmio:
        d = src.dir
        for f in ("amdgpu_firmware_info", "amdgpu_dm_dmub_tracebuffer", "amdgpu_dm_dmub_fw_state", "amdgpu_dm_dtn_log",
                  "amdgpu_dm_dmub_trace_mask", "amdgpu_dm_visual_confirm", "amdgpu_current_backlight_pwm",
                  "amdgpu_target_backlight_pwm", "amdgpu_vm_info", "clients", "state"):
            p = os.path.join(d, f)
            if os.path.exists(p):
                try:
                    w("dbg_" + f + ".txt", open(p, errors="replace").read())
                except OSError as e:
                    w("dbg_" + f + ".txt", "ERROR %s\n" % e)
        for conn in glob.glob(d + "/*-[0-9]*"):   # eDP-1, HDMI-A-1: link settings, PSR, ...
            if os.path.isdir(conn):
                txt = ""
                for f in sorted(os.listdir(conn)):
                    if f in ("dp_sdp_message", "trigger_hotplug", "force_yuv420_output", "dp_dsc_clock_en"):
                        continue
                    try:
                        txt += "== %s\n%s\n" % (f, open(os.path.join(conn, f), errors="replace").read(4096))
                    except OSError as e:
                        txt += "== %s\nERROR %s\n" % (f, e)
                w("conn_%s.txt" % os.path.basename(conn), txt)
        try:
            vb = open(d + "/amdgpu_vbios", "rb").read()
            open(os.path.join(out, "vbios.bin"), "wb").write(vb)
        except OSError:
            pass
    print("written:", out)

main()
```

Registers recorded (absolute dword addresses, from Linux `dcn_3_1_6_offset.h`): every `DMCUB_*` register (control,
scratch, GPINT, timers, inbox/outbox 0/1, regions 3-5 and the eight code windows), the DCN VM / SDPIF apertures,
the power-gating status of every domain, the DCCG gates, `DMU_*`, `DIO_*`, AUX0 arbitration, DIG0/1 back ends,
HPD interrupt status, pipe 0's surface and `OTG0_OTG_CONTROL`. The list is inside the script.

---

## 4. Prompt for an AI assistant on the Linux side

Paste this into an AI assistant (Claude Code in the live session, or a chat on another device where you paste the
command output). It is written so the assistant does the capture safely and writes a summary.

````text
You are helping capture, read-only, how Linux's amdgpu driver sets up the DMCUB (display microcontroller) of an
AMD Radeon 610M (Mendocino, PCI 1002:1506, DCN 3.1.6) on a Lenovo V14 G4 AMN (Ryzen 5 7520U), running from a
live USB. The results go to a macOS driver port that cannot get this DMCUB to execute commands.

Rules:
- Read only. Never write a GPU register, never use umr in write mode, never write to /dev/mem, never mount or
  modify the internal disk. The only writes allowed: files on the USB stick labelled CAPTURE (mounted at
  /mnt/cap), and `echo 0xffff > .../amdgpu_dm_dmub_trace_mask` (a driver trace setting).
- Before any command that changes the display state (systemctl isolate, setterm --blank, modprobe), say what it
  will do and wait for the user.
- If something fails, record the error in the output folder and continue with the next step.

Material on the stick: LINUX-DMCUB-CAPTURE.md (the procedure, sections 2-3) and dmcub_capture.py.
Follow section 2 exactly (boot A with modprobe.blacklist=amdgpu 3, then boot B with drm.debug=0x1e
log_buf_len=16M). Run dmcub_capture.py with the labels given there.

After the captures, write /mnt/cap/dmcub-capture/SUMMARY.md answering, with the register values as evidence:
1. Kernel version, DMCUB firmware version (amdgpu_firmware_info, dmesg), and whether amdgpu loaded the DMCUB
   firmware through the PSP (dmesg lines with "DMUB", "dmub", "PSP").
2. A1 vs A2 (GOP state vs after amdgpu): every DMCUB_* register that changed. In particular CNTL, CNTL2,
   SCRATCH0-15 (SCRATCH14 = boot options), SEC_CNTL, MEM_CNTL, REGION3_CW0-7 BASE/TOP/OFFSET(_HIGH), REGION4/5
   OFFSET/TOP, INBOX0/1 and OUTBOX0/1 BASE/SIZE/RPTR/WPTR, GPINT_DATAIN0/1, DATAOUT. Which windows are enabled
   (bit 31 of TOP), where each points (MC address, and VRAM offset = MC - VRAM base from dmesg).
3. Where Linux puts inbox 1 (which window: CW4, REGION4...) and its ring contents (inbox1.hex): decode the first
   commands (byte 0 = command type, byte 1 = sub type, bytes 2-3 = flags / payload size).
4. The DMUB trace buffer (dbg_amdgpu_dm_dmub_tracebuffer.txt) and fw state (dbg_amdgpu_dm_dmub_fw_state.txt):
   which trace codes appear for B1-B7, and whether any is 0x16.
5. B2/B3/B4 (console, panel off, panel on): which DMCUB registers and which commands change; what amdgpu sends to
   power the eDP down and up (dmesg with drm.debug shows the DC calls).
6. B5/B6/B7 (HDMI): HPD, DIG1 back end, the commands for link enable, and whether HDMI used PHY B.
7. The DCN VM / SDPIF aperture registers and the power-gating status (DOMAIN*_PG_STATUS) in each state.
8. Anything that looks like a precondition the DMCUB needs before it executes commands (e.g. a window that must
   be enabled, a boot option bit, a register written right before CNTL enable).
Keep raw values; do not round or omit. List what could not be captured and why.
````

---

## 5. Bringing it back

Copy `dmcub-capture/` from stick 2 to `~/Radeon610M-kexts/linux-capture/` on the Mac and tell the macOS-side
assistant where it is. The first thing to compare is A1 (what the GOP leaves, as macOS sees it) against A2 (what
Linux sets up), then the trace codes.

## 6. Second capture: every DCN register (C1/C2, 2026-12-17)

The first capture showed the DMCUB registers on macOS already match Linux, yet on macOS the Linux firmware
only runs inbox commands that were in the ring before it started; commands written afterwards trace `0x16`,
and its own writes (trace, replies, state) rarely reach memory. The difference has to be somewhere on the
DMCUB's memory path (MMHUBBUB / DMUIF, DCHVM, DCHUBBUB, DCN VM, DMU clocks and power), which the first
capture did not read. `--full` reads all 6443 registers of DCN segments 0-3 (`dcn316_regs_full.txt`, from
`dcn_3_1_6_offset.h`; index/data ports left out) into `regs_full.txt`. Read only, like the rest.

The two files are on the OpenCore EFI partition in `rmb-capture/` (`dmcub_capture.py`,
`dcn316_regs_full.txt`). On the installed Fedora, at the normal GNOME desktop (amdgpu loaded):

```
sudo mkdir -p /mnt/oc && sudo mount /dev/nvme0n1p1 /mnt/oc
cd /mnt/oc/rmb-capture
sudo python3 dmcub_capture.py C1-full --full          # HDMI monitor unplugged
# plug the HDMI monitor in, wait until GNOME shows a picture on it, then:
sudo python3 dmcub_capture.py C2-full-hdmi --full
cd / && sync && sudo umount /mnt/oc
```

(`/dev/nvme0n1p1` is the 200 MB EFI partition OpenCore boots from; `lsblk -f` shows it as vfat, label `EFI`.)
Each run writes about 1 MB to `rmb-capture/dmcub-capture/<label>/`; macOS reads it back at
`/Volumes/EFI/rmb-capture/dmcub-capture/`. On macOS the same registers are then read with `rmb-hdmi=r`
(only the blocks that matter) and compared.
