<div align="center">

# Hackintosh Radeon 610M — macOS Sequoia

**Metal 3D & GPU-Composited Display Acceleration on AMD Radeon 610M (Mendocino) under macOS Sequoia 15.8.1**

[![macOS Sequoia 15.8.1](https://img.shields.io/badge/macOS-Sequoia%2015.8.1-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/hatsn71/hackintosh-radeon-610m)
[![GPU AMD Radeon 610M](https://img.shields.io/badge/GPU-AMD%20Radeon%20610M%20(1002%3A1506)-ED1C24?style=flat-square&logo=amd&logoColor=white)](https://github.com/hatsn71/hackintosh-radeon-610m)
[![Architecture RDNA 2 GC 10.3.7](https://img.shields.io/badge/Arch-RDNA%202%20%C2%B7%20GC%2010.3.7%20%C2%B7%202%20CUs-ED1C24?style=flat-square)](https://github.com/hatsn71/hackintosh-radeon-610m)
[![Acceleration Metal 3D + WindowServer](https://img.shields.io/badge/Accel-Metal%203D%20%2B%20WindowServer-2ea043?style=flat-square)](https://github.com/hatsn71/hackintosh-radeon-610m)
[![License GPL-2.0](https://img.shields.io/badge/License-GPL--2.0-0969da?style=flat-square)](LICENSE)



</div>

---

## Overview

On **November 26, 2026**, full **Metal 3D rendering** and **GPU-composited WindowServer display** ran bare-metal for the first time on the **AMD Radeon 610M (`1002:1506`)** inside a **Lenovo IdeaPad 1 82X5 (Ryzen 5 7520U)** running **macOS Sequoia 15.8.1**.

Out of the box, macOS ships zero support for AMD Mendocino (`GC 10.3.7`): `ioreg -c IOAccelerator` comes up empty, no Apple kext matches `0x1506`, and existing community AMD APU efforts — such as NootedRed (Vega) and Radeonized for the 680M ([`src/common/rb_gpuname.h:57`](https://github.com/FranciumOS-org/Radeonized/blob/a5399fe1f3f0338dce3996c6638e78822c5d942c/src/common/rb_gpuname.h#L57-L58)) — do not support the 610M.

This project applies a **50-patch series** on top of **RembrandtGfx** (a [Lilu](https://github.com/acidanthera/Lilu) kernel plugin) to adapt Apple's **Navi 23** graphics stack (`AMDRadeonX6000`, `AMDRadeonX6000Framebuffer`, `AMDRadeonX6000HWLibs`, and the user-space Metal driver) at runtime to Mendocino's much smaller silicon — discovered boot by boot by cross-checking live hardware measurements against Linux `amdgpu`, Mesa, and Apple binary disassembly.

### Measured Highlights

| Metric | Measured Result |
|---|---|
| **3D & Compute** | **`324.2 GFLOPS`** (`metal-bench` FP32 compute shader), animated 3D *Sequoia* & *Macintosh* wallpapers, OpenGL 3D |
| **GPU Clocks** | **`400 MHz`** most of the time at the desktop (74% of a 23-min sample, `200–533 MHz` otherwise) → **`1900 MHz`** boost under load (`GFXCLK` via SMU `13.0.8`); shown live in `ioreg` / Stats / iStat Menus since `0054` |
| **Compositor Efficiency** | `WindowServer` CPU dropped from **~49%** (software rendering) to **~3%** (Metal hardware composition), **`0`** GPU errors, **`0`** kernel panics |
| **Interrupt Latency** | **`~1.8 ms`** Metal command round-trip (`IH` ring / `MSI`) |

---

## Installation

To use the driver on a macOS Sequoia 15.8.1 (or, experimentally, Tahoe 26) that already boots through OpenCore: **[step-by-step guide](docs/INSTALL.md)**. An installer detects the GPU, builds the video BIOS, copies the kext, edits `config.plist` and keeps a backup of the EFI:

```bash
cd installer
bash install-610m.sh           # check only, writes nothing
bash install-610m.sh --apply   # install (with backup)
bash install-610m.sh --undo    # restore the previous EFI
```

### macOS Tahoe 26 (experimental)

Patch `0049` lets the kext load on **macOS Tahoe 26**. Apple still ships the Navi 23 stack on Tahoe (Intel builds) and still matches `0x73FF`. [`installer/check-binaries.py`](installer/check-binaries.py) compares the Apple binaries of the running macOS against everything the kext relies on: the ~200 hooked symbols, the byte patterns it patches in the framebuffer and the Metal driver, and the function prologues it checks. On **26.7.3 (`25G342`)** it reports **0 failures**. The 4 warnings cover only diagnostics or stage 0. The first boot on real hardware under Tahoe (Lenovo V14 G4 AMN, Ryzen 5 7520U) came up without Metal: the stage 3 preflight blocked GPU init because Tahoe's DMCUB code calls `gc_get_hw_version` with the DCN version, which overwrote the GC version the preflight checks. Patch `0050` fixes that; Metal on Tahoe is not confirmed yet. On Tahoe the installer runs this check by itself and stops if anything is missing. Keep the rescue USB stick ready.

```bash
python3 -I installer/check-binaries.py   # read-only, ~30 s, does not need the 610M
```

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

---

## Capabilities & Milestone Matrix

> **Patch numbering note:** The kext log label (`kext patch 00NN`) matches the patch filenames up to `0028`, and diverges from `0028b` onward across the **50 patch files** (`0001`–`0050`, up to kext label `0041`). See [`CHANGELOG.md`](CHANGELOG.md) for the complete mapping.

| Capability | Status | Kext Label |
|---|---|---|
| GPU Firmware (`PSP`, `RLC`, `TMR`) & Virtual Memory (`GART`, `UTCL2`) | ✅ | `0020–0022` |
| Apple Hardware Accelerator (`powerUpHW`, `GFX` & `SDMA` engines) | ✅ | `0024` |
| MSI Interrupts & IH Ring (~1.8 ms Metal completion, automatic boot init) | ✅ | `0025–0026` |
| Internal eDP Panel via UEFI GOP Mode Inheritance (`1366×768 @ 60 Hz`) | ✅ | `0027–0028e` |
| OpenGL 3D Acceleration (macOS Chess) | ✅ | `0034` |
| **Metal 3D Rendering** (animated *Macintosh* & *Sequoia* wallpapers, 3D/compute shaders) | ✅ | **`0035`** |
| **SMU Dynamic Clock Boost** (`GFXCLK` scaling up to **1900 MHz** under load) | ✅ | `0036` |
| **GPU-Composited Internal Display** (`AGDC`, `OTG0` timings, `HUBP0` linear page-flip; `WindowServer` ~3% CPU) | ✅ | **`0037–0041`** |
| Live GPU clocks in `PerformanceStatistics` (`Core Clock(MHz)`, `Memory Clock(MHz)` for `ioreg`, Stats, iStat Menus) | ✅ | `0054` |
| GPU power-off at idle (`GFXOFF`, `-rmbgfxoff`: froze the boot on the hardware, off by default) | ❌ | `0053` |

---

## Technical Deep Dives

### 1. Solving the 2-CU Metal 3D Hang (`0033` → `0035`)

Animated 3D scenes originally locked up the GPU the exact same way every time: the command processor finished the IB and waited forever for draw completion. Three targeted measurements isolated the root cause:

1. **`0033`**: Confirmed shader binaries in memory were intact and ruled out CPU-to-VRAM `HDP` flush issues.
2. **`0034`**: Sampled live GPU state during the hang — **zero active waves** on the GPU. The `SPI` wave-launch block never even started.
3. **Apple Metal vs. Mesa**: Apple's user-space Metal driver (`amdMtl_GFX10_InitStaticHwRegs`) enables parameter-cache oversubscription (`GE_PC_ALLOC = 0x3ff`) without checking `late_alloc`. With only **2 CUs**, that deadlocks wave launch; Mesa (`radeonsi`) programs `0x7e` on Mendocino.

Patch **`0035`** rewrites **18 bytes** of `amdMtl_GFX10_InitStaticHwRegs` in the `dyld` shared cache at load time to emit `0x7e`, immediately bringing 3D rendering back to life.

*(Technical note: `0x7e` disables oversubscription and reduces cache lines; the earlier `0031` test with 256 lines and oversubscription still enabled via `0x1ff` continued to hang, pointing directly to oversubscription.)*

### 2. GPU-Composited Display Without Apple DAL (`0037` → `0041`)

Getting `WindowServer` off ~49% CPU software compositing required wiring the Apple Graphics Device Control (`AGDC`) and physical display scanout path directly to Mendocino's `DCN 3.1.6` hardware:

```text
createAgdc (-rmbagdc)
 └─ scaler capability 0x711
     └─ getLinkConfig 0x921 (IODetailedTimingInformationV2 built live from OTG0: 1366×768, total 1592×798, 60 Hz, 76,224,960 Hz)
         └─ 'amtr' transactions & flip+0x08 polling (-rmbgopflip)
             └─ HUBP0 (0x3aca / 0x3acb) physical scanout
```

With tiled `64KB_R_X` surfaces, the panel repeated scanlines because UEFI GOP had initialized request/swath/DET state for linear scanout. Patch `0047` (kext label **`0041`**, `-rmbgoplinear`) forces display surfaces (`ADDR2_SURFACE_FLAGS` bit `5`, `display`, verified against Mesa's `addrinterface.h`) to linear mode inside `getPreferredSwizzleMode2`, delivering clean, tear-free Metal composition on the internal panel.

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
 └─ Lilu + RembrandtGfx (50 patches over upstream 87a01b5)
     ├─ stage 3: GPU firmware, memory & graphics core initialized per Linux amdgpu
     ├─ 4a: framebuffers registered & Apple hardware accelerator enabled
     ├─ gopfb: internal panel inherits UEFI GOP mode without Apple DAL, wired via AGDC + HUBP0 linear flip
     └─ umdpatch: runtime dyld shared-cache fixes for Apple's user-space Metal driver
```

> [!WARNING]
> **Experimental kernel-level GPU modifications.** This driver modifies GPU firmware loading, memory translation, and runtime Metal driver behavior. Although now capable of running as the main `EFI/OC` boot configuration, always keep a clean fallback OpenCore entry (`EFI/OC-NORMAL` or a bootable USB backup) ready when testing or updating patches.

---

## Repository Map

| Path | Contents |
|---|---|
| [`docs/INSTALL.md`](docs/INSTALL.md), [`installer/`](installer/) | Installation guide and the installer (`install-610m.sh`, `check-610m.sh`, `check-binaries.py`, `radeon610m.py`) |
| [`docs/porte-610m/patches/`](docs/porte-610m/patches/) | All 50 patches in the series, applicable via `git am` onto upstream `87a01b5` |
| [`docs/porte-610m/setup/build-mac.sh`](docs/porte-610m/setup/build-mac.sh) | Builds the kext natively on macOS (used by CI) |
| [`docs/porte-610m/`](docs/porte-610m/) | Original development archive (patch history, lab scripts, research tools), kept as written, mostly in Portuguese |
| [`CHANGELOG.md`](CHANGELOG.md) | Detailed patch-by-patch changelog and kext label mapping |
| [`CREDITS.md`](CREDITS.md) | Full origins, attributions, and license compliance audit |

---

## Credits & Licenses

- **RembrandtGfx** (Radeon 680M base driver): [caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh](https://github.com/caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh) ([GPL-2.0](LICENSE)).
- **Radeonized** (680M driver): [FranciumOS-org/Radeonized](https://github.com/FranciumOS-org/Radeonized) (MIT) — ported logic and findings used in the display stage (`OTG0` timings, `AGDC` responses, framebuffer readback, linear surface handling).
- **Lilu** & **OpenCore**: [acidanthera/Lilu](https://github.com/acidanthera/Lilu) & [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg) (BSD-3-Clause).
- **Linux `amdgpu` & Mesa**: Hardware programming reference for Mendocino (`GC 10.3.7`, `DCN 3.1.6`, `GE_PC_ALLOC`, `ADDR2_SURFACE_FLAGS`).
- **610M Port Author**: **Roger Luft** ([about.rogerluft.com.br](https://about.rogerluft.com.br/?lang=en) · [@RLuf](https://github.com/RLuf) · [GitHub Sponsors](https://github.com/sponsors/RLuf)), with `opus-fable`. Full origins and license notices: [`CREDITS.md`](CREDITS.md).
