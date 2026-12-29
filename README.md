<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
<div align="center">

# Hackintosh Radeon 610M — macOS Tahoe

**Metal 3D, GPU-Composited Display & Hardware Video Decode/Encode on AMD Radeon 610M (Mendocino) under macOS Tahoe 26**

[![macOS Tahoe 26.7.3](https://img.shields.io/badge/macOS-Tahoe%2026.7.3-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/hatsn71/hackintosh-radeon-610m)
[![GPU AMD Radeon 610M](https://img.shields.io/badge/GPU-AMD%20Radeon%20610M%20(1002%3A1506)-ED1C24?style=flat-square&logo=amd&logoColor=white)](https://github.com/hatsn71/hackintosh-radeon-610m)
[![Architecture RDNA 2 GC 10.3.7](https://img.shields.io/badge/Arch-RDNA%202%20%C2%B7%20GC%2010.3.7%20%C2%B7%202%20CUs-ED1C24?style=flat-square)](https://github.com/hatsn71/hackintosh-radeon-610m)
[![Acceleration Metal 3D + WindowServer](https://img.shields.io/badge/Accel-Metal%203D%20%2B%20WindowServer-2ea043?style=flat-square)](https://github.com/hatsn71/hackintosh-radeon-610m)
[![Video H.264 + HEVC decode, H.264 encode on VCN](https://img.shields.io/badge/Video-H.264%20%2B%20HEVC%20decode%2C%20H.264%20encode%20(VCN)-2ea043?style=flat-square)](docs/vcn/RESEARCH.md)
[![License GPL-2.0](https://img.shields.io/badge/License-GPL--2.0-0969da?style=flat-square)](LICENSE)



</div>

---

## Overview

On **November 26, 2026**, full **Metal 3D rendering** and **GPU-composited WindowServer display** ran bare-metal for the first time on the **AMD Radeon 610M (`1002:1506`)** inside a **Lenovo IdeaPad 1 82X5 (Ryzen 5 7520U)**.

The driver runs on **macOS Tahoe 26.7.3 (`25G342`)**, with Metal and GPU composition, on a **Lenovo V14 G4 AMN (Ryzen 5 7520U)**. On **December 16, 2026**, the 610M's video engine (**VCN 3.1.1**) decoded **H.264 and HEVC** and encoded **H.264** for VideoToolbox for the first time: every decoded frame of the test clips came out identical to the source, with no VM fault and no GPU restart. On **December 19, 2026**, **Apple's own display core** (the Navi 23 DAL) took over the panel and the HDMI port on that laptop, which brought Night Shift, scaled resolutions and a second display.

Out of the box, macOS ships zero support for AMD Mendocino (`GC 10.3.7`): `ioreg -c IOAccelerator` comes up empty, no Apple kext matches `0x1506`, and existing community AMD APU efforts — such as NootedRed (Vega) and Radeonized for the 680M ([`src/common/rb_gpuname.h:57`](https://github.com/FranciumOS-org/Radeonized/blob/a5399fe1f3f0338dce3996c6638e78822c5d942c/src/common/rb_gpuname.h#L57-L58)) — do not support the 610M.

This project applies a **71-patch series** on top of **RembrandtGfx** (a [Lilu](https://github.com/acidanthera/Lilu) kernel plugin) to adapt Apple's **Navi 23** graphics stack (`AMDRadeonX6000`, `AMDRadeonX6000Framebuffer`, `AMDRadeonX6000HWLibs`, and the user-space Metal driver) at runtime to Mendocino's much smaller silicon — discovered boot by boot by cross-checking live hardware measurements against Linux `amdgpu`, Mesa, and Apple binary disassembly.

### What Works

On the Lenovo V14 G4 AMN, macOS Tahoe 26.7.3, kext `0071`:

| Area | State |
|---|---|
| Metal 3D, OpenGL, GPU compute, GPU-composited desktop | ✅ |
| Dynamic GPU clock up to `1900 MHz` | ✅ |
| Hardware video: H.264 and HEVC decode, H.264 encode | ✅ |
| Internal panel `1920×1080 @ 60 Hz`, driven by Apple's display core | ✅ `features.sh on dal` |
| Night Shift and colour profiles | ✅ `dal` |
| Scaled resolutions in System Settings: `1600×900`, `1344×756`, `1280×720` | ✅ `dal`; `1600×900` needs the [display override](installer/display-override/install-override.sh) |
| Brightness slider and keys | ✅ |
| Hardware cursor, on both displays | ✅ `hwcursor`, `dal` |
| HDMI as a second display, plug in and unplug at any time | ✅ `hdmiout`; `1920×1080 @ 60 Hz` tested |
| CPU idle C2 and CPPC/EPP | ✅ [`power-mendocino.sh`](installer/power-mendocino.sh) |
| Sleep (ACPI S3), `-rmbs3`, with [`SSDT-S3`](installer/acpi/) ([setup](docs/INSTALL.md#sleep-optional-experimental)) | ✅ wake in about 2 s; sleeps up to 77 minutes and about 1 % battery per hour measured with the old series. Sleep and wake also work with an HDMI monitor connected: it comes back by itself as an extended display, about 5 s after the wake. One plugged in after a wake works too |
| Hibernate (ACPI S4), `-rmbs3`, with HibernationFixup ([setup](docs/INSTALL.md#hibernate-optional-experimental)) | ⚠️ six resumes out of six, off for up to 2 h 14 min, next to no battery use; not tested with HDMI connected |
| Built-in speakers, jack and microphone (ALC257, SimpleHDA) | ⚠️ sound drops out, clicks in the microphone; [`audio-alc257.sh`](installer/audio-alc257.sh) (`install`, then `mic`) is the fix: the microphone is clean, the dropout after a wake is not tested yet, see [AUDIO.md](docs/porte-610m/AUDIO.md) |

### Measured Highlights

| Metric | Measured Result |
|---|---|
| **3D & Compute** | **`324.2 GFLOPS`** (`metal-bench` FP32 compute shader), animated 3D *Macintosh* wallpaper, OpenGL 3D |
| **GPU Clocks** | **`400 MHz`** most of the time at the desktop (74% of a 23-min sample, `200–533 MHz` otherwise) → **`1900 MHz`** boost under load (`GFXCLK` via SMU `13.0.8`); shown live in `ioreg` / Stats / iStat Menus |
| **Compositor Efficiency** | `WindowServer` CPU dropped from **~49%** (software rendering) to **~3%** (Metal hardware composition), **`0`** GPU errors, **`0`** kernel panics |
| **Interrupt Latency** | **`~1.8 ms`** Metal command round-trip (`IH` ring / `MSI`) |
| **Hardware Video** | Decode **H.264 & HEVC** and encode **H.264** on VCN 3.1.1 through VideoToolbox: `120 / 120` decoded frames of 1280×720 test clips identical to the source picture, `120 / 120` frames encoded, **`0`** MM hub VM faults, **`0`** GPU restarts (Tahoe 26.7.3) |
| **Display Core** | 60 minutes on the panel: `97243` flips and `878` brightness levels through Apple's DAL, `0` errors, `0` handed back to the kext; a resolution switch is on Apple's path after about `20–30 ms` |
| **Display Timing** | Refresh measured from the panel's scan position: **`60.01 Hz`** (was reported as 62 Hz), vblank tick locked to the real vblank |

---

## Installation

To use the driver on a macOS Tahoe 26.7.3 that already boots through OpenCore: **[step-by-step guide](docs/INSTALL.md)**. An installer detects the GPU, builds the video BIOS, copies the kext, edits `config.plist` and keeps a backup of the EFI:

```bash
cd installer
bash install-610m.sh           # check only, writes nothing
bash install-610m.sh --apply   # install (with backup)
bash install-610m.sh --undo    # restore the previous EFI
bash install-610m.sh --update --kext RembrandtGfx.kext   # driver installed: replace only the kext
bash install-610m.sh --check   # after the restart; --apply also leaves it to run by itself
```

### macOS Tahoe 26

Patch `0061` lets the kext load on **macOS Tahoe 26**. Apple still ships the Navi 23 stack on Tahoe (Intel builds) and still matches `0x73FF`. [`installer/check-binaries.py`](installer/check-binaries.py) compares the Apple binaries of the running macOS against everything the kext relies on: the ~200 hooked symbols, the byte patterns it patches in the framebuffer and the Metal driver, and the function prologues it checks. On **26.7.3 (`25G342`)** it reports **0 failures**. The 4 warnings cover only diagnostics or stage 0. On a Tahoe build that is not in [`installer/gpus.json`](installer/gpus.json) the installer runs this check by itself and stops if anything is missing. Keep the rescue USB stick ready.

```bash
python3 -I installer/check-binaries.py   # read-only, ~30 s, does not need the 610M
```

### Apple's display core, HDMI and hardware cursor

These are **off in a normal install** and were tested on one laptop (V14 G4 AMN). [`installer/features.sh`](installer/features.sh) writes the boot-args, keeps a backup of `config.plist` and installs a newer staged kext when a feature needs one:

```bash
bash installer/features.sh status
bash installer/features.sh on hwcursor hdmiout dal    # then restart
bash installer/features.sh off dal                    # back to the display the firmware set up
sudo bash installer/display-override/install-override.sh   # only for 1600x900 on the V14 G4 AMN's panel
```

Without `dal` the panel keeps the mode the firmware set up, with no Night Shift and one resolution.

### Hardware video decode and encode

H.264/HEVC decode and H.264 encode on VCN are **on by default** ([`installer/vcn-test.sh`](installer/vcn-test.sh), research log in [`docs/vcn/RESEARCH.md`](docs/vcn/RESEARCH.md)). In a first installation and with `--update` the installer sets the AppleGVA preference apps need on a MacBookPro SMBIOS:

```bash
bash installer/vcn-test.sh status                          # "hardware video: ON by default"
sudo defaults write /Library/Preferences/com.apple.AppleGVA gvaForceAMDKE -bool YES   # done by install-610m.sh
bash installer/vcn-test.sh disable                         # off: adds -rmbnovcn (default: back on)
```

On the `MacBookPro16,2` SMBIOS, AppleGVA uses the AMD decoder and encoder only with the `gvaForceAMDKE` preference. VP9 and AV1 stay in software. If VCN hangs, the kext completes the leftover jobs so it costs one GPU restart, and video goes back to software until the next boot. Confirmed with the test clips (decode and encode) on several boots; long playback, sleep/wake with video playing and 4K are not measured yet.

---

## Hardware & Silicon Profile

| Component | Specification |
|---|---|
| **Host Machine** | Lenovo IdeaPad 1 (`82X5`), AMD Ryzen 5 7520U (Mendocino) |
| **PCI ID & Spoof Target** | `1002:1506` → spoofed as `1002:73ff` (Navi 23 / AMD Radeon RX 6600) |
| **Graphics Core** | **GC 10.3.7** — `1 SE`, `1 SA`, `1 RB`, **`2 Compute Units`** (`TTL: SE=1, SA/SE=1, numActiveRB=1, numActiveCU=2`) |
| **Display Engine** | **DCN 3.1.6** — internal eDP panel BOE `NT156WHM-N44` (`1366×768 @ 60 Hz`) |
| **Firmware** | **PSP & SMU 13.0.8** |
| **Video Memory** | `2048 MB` UMA reserved from system RAM |

### Tahoe Test Machine

Everything listed for Tahoe 26.7.3 above was measured on this laptop, bare metal:

| Component | Specification |
|---|---|
| **Host Machine** | Lenovo V14 G4 AMN, AMD Ryzen 5 7520U (Mendocino, 4 cores / 8 threads), 16 GB RAM, macOS Tahoe 26.7.3 (`25G342`), SMBIOS `MacBookPro16,2` |
| **PCI ID & Spoof Target** | `1002:1506` → spoofed as `1002:73ff` (Navi 23 / AMD Radeon RX 6600) |
| **Graphics Core** | **GC 10.3.7** — `1 SE`, `1 SA`, `1 RB`, **`2 Compute Units`** |
| **Display Engine** | **DCN 3.1.6** — internal 14" eDP panel (`1920×1080 @ 60 Hz`, measured `60.01 Hz`, `OTG0` total `2250×1132`), hardware cursor |
| **Video Engine** | **VCN 3.1.1** — decode H.264 / HEVC, encode H.264; MM hub **MMHUB 2.3** |
| **Firmware** | **PSP & SMU 13.0.8** |
| **Video Memory** | `2048 MB` UMA reserved from system RAM |
| **CPU Power** | MendocinoPowerManagement, idle C2 (`-rmbpmidle-c2`); CPPC autonomous + EPP per power source (AC 224, battery 232, `power-mendocino.sh cppc-on --ac 224 --batt 232`) |
| **Storage & Network** | Micron `MTFDKCD512QGN` 512 GB NVMe; MediaTek MT7921 (`14c3:7961`) Wi-Fi / Bluetooth; Realtek RTL8111 Ethernet |
| **Other Kexts** | Lilu, VirtualSMC, VoodooPS2, VoodooI2C, NVMeFix, AMFIPass, RestrictEvents, USBToolBox, SimpleHDA `1.0.3`, AirportMtkWlan / AirportMtkBt `2.4.7` |

---

## Capabilities & Milestone Matrix

> **Patch numbering note:** `0001`–`0060` are Roger Luft's series as published, `0061`–`0077` are this repository's, one per feature or fix. The kext logs `kext patch 0077 (Radeon 610M port by Roger Luft)`. The label column holds the kext log label up to `0041` and the patch number from there on. The old series with one patch per step, up to `0248`, is on the branch [`dev`](https://github.com/hatsn71/hackintosh-radeon-610m/tree/dev); [`docs/porte-610m/patches/README.md`](docs/porte-610m/patches/README.md) says where each number went.

| Capability | Status | Kext Label |
|---|---|---|
| GPU Firmware (`PSP`, `RLC`, `TMR`) & Virtual Memory (`GART`, `UTCL2`) | ✅ | `0020–0022` |
| Apple Hardware Accelerator (`powerUpHW`, `GFX` & `SDMA` engines) | ✅ | `0024` |
| MSI Interrupts & IH Ring (~1.8 ms Metal completion, automatic boot init) | ✅ | `0025–0026` |
| Internal eDP Panel via UEFI GOP Mode Inheritance (`1366×768 @ 60 Hz`) | ✅ | `0027–0028e` |
| OpenGL 3D Acceleration (macOS Chess) | ✅ | `0034` |
| **Metal 3D Rendering** (animated *Macintosh* wallpaper, 3D/compute shaders) | ✅ | **`0035`** |
| **SMU Dynamic Clock Boost** (`GFXCLK` scaling up to **1900 MHz** under load) | ✅ | `0036` |
| **GPU-Composited Internal Display** (`AGDC`, `OTG0` timings, `HUBP0` linear page-flip; `WindowServer` ~3% CPU) | ✅ | **`0037–0041`** |
| PCI revision `C2` (Ryzen 3 7320U) | ✅ | `0051` |
| CPU-uploaded textures (striped Finder icons, broken text in Chrome/Electron) fixed: `pipeBankXor 0` in stage 3 | ✅ | `0052` |
| OpenGL games no longer hang the GPU (`GE_PC_ALLOC` in the OpenGL driver) | ✅ | `0057` |
| macOS Tahoe 26 | ✅ | `0061` |
| Brightness slider and Fn keys; vblank locked to the panel's scan position (`60.01 Hz`) | ✅ | `0063` |
| **Hardware video**: H.264 and HEVC decode, H.264 encode on VCN 3.1.1, on by default, with a hang guard | ✅ | **`0053`, `0064`** |
| Hardware mouse cursor (`HUBP0` / `DPP0` cursor block) | ✅ | `0065` |
| **HDMI as a second display** (Linux's DMCUB firmware, pipe 1, hot plug by interrupt, own cursor) | ✅ | **`0066`** |
| **Apple's display core (DAL)** on the panel and HDMI: Night Shift, scaled resolutions, flips, cursor, brightness | ✅ | **`0067`** |
| Firmware console held on the panel until macOS has a picture | ✅ | `0068` |
| **Sleep and wake** (ACPI S3, `-rmbs3`) | ✅ | **`0069`** |
| **Hibernate** (ACPI S4, `-rmbs3`) | ⚠️ | **`0076`** |
| Live GPU clocks for `ioreg`, Stats and iStat Menus; GFXCLK cap on battery (`rmbgfxcapbatt=MHz`: 1400 MHz / 193 GFLOPS against 1900 MHz / 276 GFLOPS) | ✅ | `0070` |
| Die temperature and clocks in the I/O Registry (`-rmbsensors`, off by default, measured on the Lenovo 82X5) | ✅ | `0056`, `0059` |

---

## Technical Deep Dives

### 1. Solving the 2-CU Metal 3D Hang (`0033` → `0035`)

Animated 3D scenes originally locked up the GPU the exact same way every time: the command processor finished the IB and waited forever for draw completion. Three targeted measurements isolated the root cause:

1. **`0033`**: Confirmed shader binaries in memory were intact and ruled out CPU-to-VRAM `HDP` flush issues.
2. **`0034`**: Sampled live GPU state during the hang — **zero active waves** on the GPU. The `SPI` wave-launch block never even started.
3. **Apple Metal vs. Mesa**: Apple's user-space Metal driver (`amdMtl_GFX10_InitStaticHwRegs`) enables parameter-cache oversubscription (`GE_PC_ALLOC = 0x3ff`) without checking `late_alloc`. With only **2 CUs**, that deadlocks wave launch; Mesa (`radeonsi`) programs `0x7e` on Mendocino.

Patch **`0035`** rewrites **18 bytes** of `amdMtl_GFX10_InitStaticHwRegs` in the `dyld` shared cache at load time to emit `0x7e`, immediately bringing 3D rendering back to life.

*(Technical note: `0x7e` disables oversubscription and reduces cache lines; the earlier `0031` test with 256 lines and oversubscription still enabled via `0x1ff` continued to hang, pointing directly to oversubscription.)*

### 2. GPU-Composited Display Without Apple DAL (`0037` → `0041`, the default)

Getting `WindowServer` off ~49% CPU software compositing required wiring the Apple Graphics Device Control (`AGDC`) and physical display scanout path directly to Mendocino's `DCN 3.1.6` hardware:

```text
createAgdc (-rmbagdc)
 └─ scaler capability 0x711
     └─ getLinkConfig 0x921 (IODetailedTimingInformationV2 built live from OTG0: 1366×768, total 1592×798, 60 Hz, 76,224,960 Hz)
         └─ 'amtr' transactions & flip+0x08 polling (-rmbgopflip)
             └─ HUBP0 (0x3aca / 0x3acb) physical scanout
```

With tiled `64KB_R_X` surfaces, the panel repeated scanlines because UEFI GOP had initialized request/swath/DET state for linear scanout. Patch `0047` (kext label **`0041`**, `-rmbgoplinear`) forces display surfaces (`ADDR2_SURFACE_FLAGS` bit `5`, `display`, verified against Mesa's `addrinterface.h`) to linear mode inside `getPreferredSwizzleMode2`, delivering clean, tear-free Metal composition on the internal panel.

### 3. Hardware Video on VCN 3.1.1

The numbers here are those of the old series (branch `dev`). Apple's Navi 23 stack has a VCN 3 driver, but on the 610M it never produced a picture. Each layer was found by a test boot:

1. **`0055`**: VCN 3.1 firmware for HWLibs and the PMFW `PowerUpVcn` message.
2. **`0056`**: the accelerator programs the MM hub's VM contexts at MMHUB 2.1 offsets; the 610M has **MMHUB 2.3**, so the table is moved.
3. **`0060`**: video is given back to VideoToolbox only once VCN is ready. Decode then reached VCN, but every frame was empty.
4. **`0063`**: the PSP fills the VCPU's firmware and stack windows with **physical** addresses, which Linux reaches through the MM hub's AGP aperture. It was off; `-rmbvcnagp` turns it on over the VRAM carve-out.
5. **`0064`**: when VCN hung, Apple's GPU restart replayed the hung job into a stopped queue until the machine froze. The kext now completes the leftover VCN jobs itself, so a hang costs one restart.
6. **`0069`**: the MM hub's hub-wide TLB, L2 and fault setup was still the power-on one, because HWLibs writes it at MMHUB 2.1 offsets too. `-rmbmmhubcfg` copies it from the GC hub before the first VCN queue starts, and decode works.
7. **`0070`**: the hang guard covers the encode channels too; H.264 encode then ran on VCN on the first try.

---

### 4. Apple's Display Core on DCN 3.1.6 (`0067`)

The DAL in `AMDRadeonX6000Framebuffer` is written for Navi 23's DCN 3.0.2. On the 610M it would tear down the firmware's picture, restart the display microcontroller and power-gate pipes. It runs here in three layers:

1. **A window that records.** `AmdDalHelper::powerUp`, link setup and detection run at boot with every register write kept in a shadow instead of reaching the hardware. The DAL reads back its own values and ends up in the state it would have on its own hardware.
2. **A filter per job.** The mode set, flips, colours, cursor and brightness then go through, limited to the registers that job needs on pipe 0 (pipe 1 for HDMI). Two flags make the DAL keep the firmware's mode instead of cycling the panel.
3. **Apple's framebuffer answers again.** fb 0's boot-display state is built as Apple's EFI would have left it, so `IOFramebuffer` gets mode, EDID, timings, aperture and AGDC data from Apple's code.

The kext keeps what Apple's code cannot do on this chip: the scaler's register layout, linear surfaces, the HDMI link through the DMCUB, and the moments before Apple's parts run. History and measurements: [`docs/porte-610m/DAL-HANDOFF.md`](docs/porte-610m/DAL-HANDOFF.md), HDMI: [`docs/porte-610m/HDMI.md`](docs/porte-610m/HDMI.md).

---

## Architecture & Boot Configuration

```text
OpenCore (EFI/OC)
 ├─ DeviceProperties (GPU)
 │   ├─ device-id: 0x73ff (Navi 23)
 │   ├─ model: "AMD Radeon 610M" (name shown in System Information)
 │   └─ ATY,bin_image: native Mendocino VBIOS (102-MENDOCINO-006, 46,592 bytes)
 │                     with PCIR header device-id patched to 73ff
 ├─ boot-args: rmbstage=3 -rmbfbstubs -rmbirqauto -rmbgopfb -rmbpcalloc7e -rmbagdc -rmbgopflip -rmbgoplinear
 │   ├─ hardware video: on by default (-rmbnovcn = off)
 │   └─ optional: -rmbhwcursor, -rmbhdmiout and -rmbdal (features.sh on hwcursor hdmiout dal)
 └─ Lilu + RembrandtGfx (77 patches over upstream 87a01b5)
     ├─ stage 3: GPU firmware, memory & graphics core initialized per Linux amdgpu
     ├─ 4a: framebuffers registered & Apple hardware accelerator enabled
     ├─ gopfb: internal panel inherits UEFI GOP mode without Apple DAL, wired via AGDC + HUBP0 linear flip
     ├─ daldry / preslive (optional): Apple's DAL takes the panel and HDMI over from gopfb
     ├─ hdmiout (optional): HDMI link, pipe 1 and hotplug through Linux's DMCUB firmware
     ├─ umdpatch: runtime dyld shared-cache fixes for Apple's user-space Metal driver
     └─ vcn: VCN firmware, MMHUB 2.3 setup and hang guard for hardware video decode and encode
```

> [!WARNING]
> **Experimental kernel-level GPU modifications.** This driver modifies GPU firmware loading, memory translation, and runtime Metal driver behavior. Although now capable of running as the main `EFI/OC` boot configuration, always keep a clean fallback OpenCore entry (`EFI/OC-NORMAL` or a bootable USB backup) ready when testing or updating patches.

---

## Repository Map

| Path | Contents |
|---|---|
| [`docs/INSTALL.md`](docs/INSTALL.md), [`installer/`](installer/) | Installation guide and the installer (`install-610m.sh`, `check-610m.sh`, `check-binaries.py`, `radeon610m.py`); options in [`installer/README.md`](installer/README.md) |
| [`docs/MANUAL-INSTALL.md`](docs/MANUAL-INSTALL.md), [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) | The installation command by command, and problems during the macOS installation |
| [`docs/porte-610m/patches/`](docs/porte-610m/patches/) | All 77 patches in the series, applicable via `git am` onto upstream `87a01b5`; [index](docs/porte-610m/patches/README.md) |
| [`docs/vcn/`](docs/vcn/), [`installer/vcn-test.sh`](installer/vcn-test.sh) | Hardware video research log and the step-by-step boot-args switch |
| [`third_party/mendocino/`](third_party/mendocino/), [`installer/power-mendocino.sh`](installer/power-mendocino.sh) | Source of MendocinoPowerManagement (CPU idle C1/C2 for the Ryzen 5 7520U, by HarveyYasuo) and the script that switches to it from AMDRyzenCPUPowerManagement |
| [`third_party/krisp-amd/`](third_party/krisp-amd/) | KrispAMD, a separate Lilu plugin for Discord's Krisp noise suppression on AMD CPUs |
| [`third_party/simplehda-mic/`](third_party/simplehda-mic/), [`installer/audio-alc257.sh`](installer/audio-alc257.sh) | The fix for the clicks in the built-in microphone (SimpleHDA 1.0.3) and the script that applies it |
| [`installer/features.sh`](installer/features.sh), [`tools/morning-check.sh`](tools/morning-check.sh) | Turn optional features on/off (hardware cursor, HDMI, Apple's display core, quiet logs, the Fn brightness keys, the boot console hold that keeps the black gap out of the boot) and check a boot |
| [`installer/acpi/`](installer/acpi/) | `SSDT-S3`, the ACPI table that lets macOS sleep, from [660m-Metal](https://github.com/rthh21/660m-Metal) |
| [`tools/`](tools/) | Test tools, among them `vt-decode-test.swift` (VideoToolbox decode/encode check), `metal-textest.swift`, `displaylink-rate.swift` |
| [`docs/porte-610m/setup/build-mac.sh`](docs/porte-610m/setup/build-mac.sh) | Builds the kext natively on macOS (used by CI) |
| [`docs/porte-610m/`](docs/porte-610m/) | The port: patch series, build and lab scripts, research tools and notes ([index](docs/porte-610m/README.md)) |
| [`CHANGELOG.md`](CHANGELOG.md) | Detailed patch-by-patch changelog and kext label mapping |
| [`CREDITS.md`](CREDITS.md) | Full origins, attributions, and license compliance audit |
| [`AGENTS.md`](AGENTS.md), [`AUTHORS.md`](AUTHORS.md) | Rules for AI agents; authorship of the 610M port and what a redistribution must keep |

---

## Credits & Licenses

- **RembrandtGfx** (Radeon 680M base driver): [caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh](https://github.com/caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh) ([GPL-2.0](LICENSE)).
- **Radeonized** (680M driver): [FranciumOS-org/Radeonized](https://github.com/FranciumOS-org/Radeonized) (MIT) — ported logic and findings used in the display stage (`OTG0` timings, `AGDC` responses, framebuffer readback, linear surface handling).
- **MendocinoPowerManagement** (CPU idle for the Ryzen 5 7520U): [HarveyYasuo](https://github.com/HarveyYasuo/hp-14-em0021la-sequoia), GPL-2.0, source in [`third_party/mendocino/`](third_party/mendocino/), imported from [RLuf](https://github.com/RLuf/hackintosh-radeon-610m-sequoia).
- **660m-Metal** (Radeon 660M driver): [rthh21/660m-Metal](https://github.com/rthh21/660m-Metal), GPL-2.0 — [`SSDT-S3`](installer/acpi/) and parts of the S3 sleep code.
- **Lilu** & **OpenCore**: [acidanthera/Lilu](https://github.com/acidanthera/Lilu) & [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg) (BSD-3-Clause).
- **Linux `amdgpu` & Mesa**: Hardware programming reference for Mendocino (`GC 10.3.7`, `DCN 3.1.6`, `GE_PC_ALLOC`, `ADDR2_SURFACE_FLAGS`).
- **610M Port Author**: **Roger Luft** ([about.rogerluft.com.br](https://about.rogerluft.com.br/?lang=en) · [@RLuf](https://github.com/RLuf) · [GitHub Sponsors](https://github.com/sponsors/RLuf)), with `opus-fable`. Full origins and license notices: [`CREDITS.md`](CREDITS.md).

Based on the Radeon 610M port by Roger Luft, <https://github.com/RLuf/hackintosh-radeon-610m-sequoia>. Changes in this repository by hatsn71, 2026: patches `0061` to `0077`, Tahoe support, HDMI, Apple's display core, sleep, audio and power scripts.

Copyright (C) 2026 Roger Luft. Licensed under the [GPL-2.0](LICENSE): copies, forks and repackagings keep the copyright notices, the license and the credits ([`AUTHORS.md`](AUTHORS.md)).
