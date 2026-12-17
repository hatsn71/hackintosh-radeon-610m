# C3-noiommu-hdmi: IOMMU OFF, HDMI plugged in

Captured 2026-12-17 on Linux (Fedora 45), following `CHECK-IOMMU-OFF.md` steps 1-4. Reference with the
IOMMU on, the same session and setup: `C2-iommu-hdmi` (step 5, run before the reboot).

## Answer

**Yes, everything works without the IOMMU.** DMUB comes up, VBIOS commands run (trace 33/34 in pairs,
no code 22), and HDMI shows a picture as an extended desktop. The rIOMMU (DCHVM) is off and its registers
read like macOS, so **the rIOMMU is not what the macOS DMCUB is missing.** This capture is the reference
without IOMMU.

## Boot
- Kernel `7.2.11-300.fc45.x86_64`
- cmdline: `... ro rhgb quiet amd_iommu=off` (one-time GRUB edit)

## dmesg
- IOMMU: only `iommu: Default domain type: Translated` / `DMA domain TLB invalidation policy: lazy mode`;
  **no** `AMD-Vi` IVRS lines and **no** "Adding to iommu group" lines (the AMD IOMMU is off)
- `[drm] Loading DMUB firmware via PSP: version=0x06001800`
- `[drm] DMUB hardware initialized: version=0x06001800`
- `REG_WAIT timeout 1us * 100 tries - dcn31_program_compbuf_size line:141` at 15.5 s, 16.0 s, 23.4 s and
  91.5 s (the last one at the HDMI hotplug); the same warning as with the IOMMU on, harmless

## DCHVM registers (step 2, before HDMI; same values after HDMI)
```
06ac3 DCHVM_CTRL0                                  00000000
06ac5 DCHVM_CLK_CTRL                               00000a33
06ac6 DCHVM_MEM_CTRL                               00000010
06ac7 DCHVM_RIOMMU_CTRL0                           00000000
06ac8 DCHVM_RIOMMU_STAT0                           00000000
03a1b DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_LO32    3fc00001
03938 DCN_VM_AGP_BOT                               00ffffff
```
| Register | C2 (IOMMU on) | C3 (IOMMU off) | macOS |
|---|---|---|---|
| DCHVM_RIOMMU_CTRL0 | 00000002 | **00000000** | 00000000 |
| DCHVM_RIOMMU_STAT0 | 00000003 | **00000000** | 00000000 |
| DCHVM_CLK_CTRL | 00000a00 | **00000a33** | 00000a33 |
| DCHVM_MEM_CTRL | 00000000 | 00000010 | (see macOS dump) |
| DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_LO32 | 3fc00001 | 3fc00001 | 00000000 |

With the IOMMU off, DC skips `dcn21_dchvm_init`'s rIOMMU part: CTRL0/STAT0/CLK_CTRL match macOS.
`DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_LO32` stays `3fc00001` on Linux either way (the GART page table
that amdgpu programs into the DCN VM, MMHUB-side), and is still 0 on macOS: the remaining difference on this
path, though DMUB evidently does not depend on the rIOMMU.

## HDMI
- Picture: **yes**, extended desktop (confirmed by the user)
- `card1-HDMI-A-1` connected, enabled, DPMS On; mode 1920x1080@60 (148.5 MHz, CEA timing); eDP 1920x1080@60

## DMUB trace
| | before HDMI | after HDMI |
|---|---|---|
| trace_code=33 (VBIOS cmd start) | 17 | 20 |
| trace_code=34 (VBIOS cmd end) | 17 | 20 |
| trace_code=22 (0x16, macOS) | 0 | 0 |

`DMCUB_INBOX1_RPTR == DMCUB_INBOX1_WPTR` (00000580): the firmware consumed every inbox command.

Last 40 trace lines (after HDMI):
```
trace_code=173 tick_count=3078758565 param0=1 param1=3
trace_code=163 tick_count=3078758721 param0=1 param1=15
trace_code=164 tick_count=3078759153 param0=1 param1=1
trace_code=163 tick_count=3078759257 param0=1 param1=15
trace_code=164 tick_count=3078759349 param0=0 param1=1
trace_code=165 tick_count=3078759361 param0=1 param1=0
trace_code=166 tick_count=3078759501 param0=1 param1=0
trace_code=167 tick_count=3078759921 param0=1 param1=0
trace_code=168 tick_count=3078760069 param0=1 param1=0
trace_code=242 tick_count=3078760769 param0=0 param1=4
trace_code=243 tick_count=3078760793 param0=62 param1=0
trace_code=244 tick_count=3078760801 param0=0 param1=0
trace_code=174 tick_count=3078761009 param0=1 param1=0
trace_code=217 tick_count=3078761021 param0=1 param1=22275
trace_code=34 tick_count=3078761181 param0=2 param1=0
trace_code=33 tick_count=3079141353 param0=0 param1=67309313
trace_code=34 tick_count=3079141537 param0=0 param1=0
trace_code=33 tick_count=3079143349 param0=1 param1=67305729
trace_code=286 tick_count=3079143461 param0=0 param1=0
trace_code=294 tick_count=3079143473 param0=1 param1=1
trace_code=295 tick_count=3079143481 param0=3 param1=1
trace_code=296 tick_count=3079143493 param0=4 param1=0
trace_code=297 tick_count=3079143501 param0=22275 param1=0
trace_code=298 tick_count=3079143513 param0=2 param1=1
trace_code=299 tick_count=3079143521 param0=0 param1=0
trace_code=300 tick_count=3079143529 param0=0 param1=2
trace_code=202 tick_count=3079144181 param0=1 param1=22275
trace_code=175 tick_count=3079144237 param0=1 param1=3
trace_code=327 tick_count=3079144281 param0=4 param1=15
trace_code=246 tick_count=3079144545 param0=0 param1=0
trace_code=245 tick_count=3079145753 param0=5 param1=22275
trace_code=163 tick_count=3079146177 param0=1 param1=15
trace_code=164 tick_count=3079167213 param0=1 param1=1
trace_code=163 tick_count=3079167313 param0=1 param1=15
trace_code=164 tick_count=3079167405 param0=0 param1=1
trace_code=444 tick_count=3079167573 param0=4 param1=0
trace_code=176 tick_count=3079178161 param0=1 param1=0
trace_code=219 tick_count=3079178169 param0=1 param1=0
trace_code=35 tick_count=3079178345 param0=1 param1=0
trace_code=34 tick_count=3079178357 param0=1 param1=0
```

## C2 (IOMMU on) vs C3 (IOMMU off), full register dump
112 registers differ; almost all are display timing/surface state (HUBP surface addresses, TTU/prefetch/
vblank parameters, cursor, OTG counters), which change with every modeset and allocation. On the VM/DMCUB
path only these differ:
```
000f2_GENFC_RD 00000b00 00000c00
03689_DMCUB_EXT_INTERRUPT_STATUS 00006e03 00006e05
03696_DMCUB_INBOX1_WPTR 00001900 00000580
03697_DMCUB_INBOX1_RPTR 00001900 00000580
0369a_DMCUB_OUTBOX0_WPTR 00000b90 000010d0
036a7_DMCUB_SCRATCH4 04ef01e2 0621024a
036bd_DMCUB_TIMER_CURRENT c393cbbc c8fad20d
039e1_DCHUBBUB_ARB_HOSTVM_CNTL f080203a f080200a
06ac5_DCHVM_CLK_CTRL 00000a00 00000a33
06ac6_DCHVM_MEM_CTRL 00000000 00000010
06ac7_DCHVM_RIOMMU_CTRL0 00000002 00000000
06ac8_DCHVM_RIOMMU_STAT0 00000003 00000000
```
(`DCHUBBUB_ARB_HOSTVM_CNTL` bit 4-5 differ along with the rIOMMU; the DMCUB ones are pointers and timers.)

## Anything wrong
Nothing. The desktop came up normally with `amd_iommu=off`.

## What this means for macOS
The rIOMMU difference from C1 is explained by Fedora's IOMMU and is not needed for the DMCUB to run its inbox
commands. The next things to compare between C3 and macOS are the registers that are still different with the
IOMMU off, starting with the DCN VM / MMHUB setup (`DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_*`, `DCN_VM_FB_*`,
`DCN_VM_AGP_*`, `MMHUB_VM_*`) and whatever the firmware uses to reach its own memory (the trace 0x16 and the
writes that do not land point to its memory path, not to the inbox registers).
