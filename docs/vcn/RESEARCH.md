# Hardware video decode (VCN) on the Radeon 610M: research notes

Goal: VideoToolbox (and so Chrome, Safari, QuickTime) decoding H.264 / HEVC / VP9 / AV1 on the
610M's video engine instead of the CPU.

Status (2026-12-15): three blockers are identified, each with a concrete fix. **Step 1 (fixes A
and B) is written as patch `0055`, behind `-rmbvcnfw`**; see section 9 for how to test it. **Step 1 passed on
the hardware** (section 10): the VCN firmware loads and the PMFW powers VCN up. **Step 2 (fix C) is
written as patch `0056`, behind `-rmbmmhub23`** (section 11); **step 2 passed on the hardware** (section
11, results). **Step 3 is
written as patch `0060`, behind `-rmbvcndecode`** (section 12): video goes back to VideoToolbox only on
a boot where steps 1 and 2 worked, and is hidden again on a VCN hang. Not yet run on hardware.

Measured on: Lenovo V14 G4 AMN (Ryzen 5 7520U), macOS Tahoe 26.7.3 (`25G342`), kext built from
`docs/porte-610m/patches` (0001–0054), boot-args
`rmbstage=3 -rmbfbstubs -rmbirqauto -rmbgopfb -rmbpcalloc7e -rmbagdc -rmbgopflip -rmbgoplinear`.

## 1. Where things stand today

| Check | Result |
|---|---|
| `VTIsHardwareDecodeSupported` H.264 / HEVC / VP9 / AV1 | all **no** |
| `ioreg` `SWIP_Firmware_Info` | `"VCN Version"=0` (no VCN firmware loaded) |
| `ioreg` `PerformanceStatistics` | `HWChannel VCN0Dec Commands Completed = 0` |
| kext log | `gopfb: hardware video hidden from VideoToolbox (noVideoEngine started)`, `novcn: hid 8 hardware video properties` |
| Apple log at boot | `AMD Error: Firmware ativvaxy_vcn3_1.dat not found in directory, for deviceId 0x000073ff` |
| kext log | `engine 8 AMDRadeonX6000_AMDVCN3HWEngine powerUp = 1` |

Hardware video is hidden on purpose. Patch 0030 (kext label 0028c) runs `noVideoEngine`, which strips
`IOGVA*`, `IOVARendererID`, `IOVARendererSubID` and `IODVDBundleName` from the accelerator, so
VideoToolbox falls back to software codecs. On the original 610M, a boot with hardware video on hung
at 248.97 s in `_engine_initialize` → `_engine_vcn_fw_loaded` while `VTDecoderXPCService` decoded
video. After that, VMPT/SDMA0 never completed (`POLL_REGMEM`) and watchdogd panicked. `-rmbvcn` keeps
the properties and **will reproduce that panic**, so do not use it on its own.

The upstream comment (`display.cpp`, above `isVideoKey`) already named two of the causes: VCN is power
gated, and the VMPT jobs use Navi MMHUB 2.0 offsets. This research confirms both and adds a third:
the firmware is missing.

## 2. The chip's VCN

From the IP discovery table read at boot (`/var/log/rmb-msgbuf.log`):

```
hw_id=12 (VCN/UVD) v=3.1.1 bases=0x00007800 0x00007E00 0x02403000
hw_id=34 (MMHUB)   v=2.4.0 bases=0x00013200 0x0001A000 0x02408800
```

- VCN **3.1.1**, revision byte `0x01`: bits 7:6 are 0, so both decode and encode are enabled
  (`amdgpu_discovery.c`, VCN_HWID comment).
- Linux drives VCN 3.1.x with `vcn_v3_0.c` and the **same** `vcn_3_0_0` register headers as Navi 2x.
  The VCN bases also match Navi 23's (`0x7800`, `0x7E00`). HWLibs takes the VCN bases from the
  discovery table, so its VCN 3.0 register code already lands on the right registers.
- Linux decode caps for 3.1.1/3.1.2: `yc_video_codecs_decode` (`nv.c`).
- Linux firmware: 3.1.1 → `yellow_carp_vcn.bin`, 3.1.2 → `vcn_3_1_2.bin`. **The two files are
  byte-identical** (575,056 bytes, crc32 `0xcc11e9fe`, ucode_version `0x04121022`), so the
  3.1.1-vs-3.1.2 question does not matter for the firmware.

## 3. Blocker A: no VCN firmware for VCN 3.1 in HWLibs

`AMDRadeonX6000_AMDRadeonHWLibsX6000::populateFirmwareDirectory` (`0xc273c30` in the Tahoe 26.7.3 SystemKC)
builds an `AMDFirmwareDirectory` keyed by `_AMD_DEVICE_TYPE`:

| putFirmware(type, …) | blob | size | flags | name |
|---|---|---|---|---|
| 3, 4, 5 | `aucVcn2v0_Firmware` | `0x60780` | `0x200` | `ativvaxy_nv.dat` |
| 6, 8 | `aucVcn3v0_Firmware` | `0x85980` | `0x300` | `ativvaxy_vcn3.dat` |
| 3, 4, 5, 6 | SMC images | … | … | `createFirmware(…, name, name2)` |

`deviceTypeTable` maps `0x73ff` → **type 8** (Navi 23, together with `0x73e0..0x73e3`). Because the
discovery table says VCN 3.1, HWLibs asks for `ativvaxy_vcn3_1.dat`. That name is a string in
X6000HWLibs, but no blob is registered under it for type 8, so loading fails.

**Format check:** the `.dat` blob is exactly the Linux firmware **payload** (the bytes from
`ucode_array_offset_bytes`, `0x100`, for `ucode_size_bytes`), a PSP-signed image with `$PS1` at
`+0x10`. Apple's `aucVcn3v0_Firmware` and Linux `dimgrey_cavefish_vcn.bin`'s payload have the same
layout (`$PS1`, then size, then `01 00 00 00 … 70 ec 3e 2d 8a 69 47 92` at `+0x30`). They are
different builds, so the bytes are not identical.

**Fix A (as written in patch 0055):** wrap `AMDFirmwareDirectory::getFirmware(this, type, name)`.
When Apple's directory has nothing for `ativvaxy_vcn3_1.dat`, return a static `AMDFirmware`
`{name, 0x8c550, 0x300, payload, nullptr}` (layout from `AMDFirmware::initFirmware`: `+0` name,
`+8` size, `+0xc` flags, `+0x10` data, `+0x18` second name). The payload comes from
`yellow_carp_vcn.bin` and is added the same way as the GC/SDMA/PSP/DMCUB firmware: `build-mac.sh`
downloads it from linux-firmware and `fw-extract.py` gets one more entry. Calling `putFirmware` from
a `populateFirmwareDirectory` wrapper would also work, but the directory is built with 2 slots per
device type (`AMDFirmwareDirectory(2)`, and `putFirmware` returns false when the type is full), so
the lookup wrapper is the safer choice.

## 4. Blocker B: VCN is never powered up

The kext replaces HWLibs' SMU SWIP with a shim (`smu.cpp`). Every PowerPlay op is a logging stub, and
in stage 3 `sendMsg` only lets an allowlist through (GetSmuVersion, DisallowGfxOff, clock queries…).
Linux powers up the media engines **on every APU at SMU hw init** (`amdgpu_smu.c`, `smu_hw_init`):

```c
if (smu->is_apu) {
    ...
    smu_dpm_set_vcn_enable(smu, true);   // yellow_carp: PPSMC_MSG_PowerUpVcn  (0x07), arg 0
    smu_dpm_set_jpeg_enable(smu, true);  // yellow_carp: PPSMC_MSG_PowerUpJpeg (0x22), arg 0
```

SMU 13.0.8 is driven by `yellow_carp_ppt.c` (`smu_v13_0_1_ppsmc.h`: `PowerDownVcn 0x06`,
`PowerUpVcn 0x07`, `PowerDownJpeg 0x21`, `PowerUpJpeg 0x22`). The header itself notes "VCN is power
gated by default".

**Fix B (as written in patch 0055):** in `smuHwInit` (stage 3, armed), send `PowerUpVcn(0)` and
`PowerUpJpeg(0)` after DisallowGfxOff, and add both to the stage 3 allowlist. No power-down is sent:
Linux `smu_hw_fini` sends one, but a power-off or restart resets the platform anyway, and leaving the
shutdown path unchanged avoids a new way to hang there. Stage 3 does not support sleep.

## 5. Blocker C: the MMHUB registers in the accelerator are Navi 23's

VCN reaches memory through the **MM hub**. `AMDRadeonX6000_AMDNavi23Hardware::newMMHub` creates
`AMDMMHub_2_1_1`. Its `fillVMRegisters(AMD_GFX10_VM_REGS_PER_HUB*)` (`0xbe5ebac`) reads base 0 of
IP `0x1b` and writes **Navi (MMHUB 2.0/2.1) offsets** into a table. The SDMA VM-invalidate and VMPT
jobs then use that table. On Mendocino (MMHUB 2.3 layout, registers on **base index 1** =
`0x1A000`), every one of these offsets is a different register:

| struct offset | register | Navi (base 0) | MMHUB 2.3 (base 1) |
|---|---|---|---|
| +0x00 | MMMC_VM_MX_L1_TLB_CNTL | 0x873 | 0x8f3 |
| +0x04..+0x0c | MMVM_L2_CNTL, CNTL2, CNTL3 | 0x680..0x682 | 0x700..0x702 |
| +0x10 | MMVM_L2_CNTL4 | 0x698 | 0x718 |
| +0x14..+0x2c | L2_PROTECTION_FAULT_CNTL, CNTL2, MM_CNTL3, MM_CNTL4, STATUS, ADDR_LO32, ADDR_HI32 | 0x688..0x68e | 0x708..0x70e |
| +0x30 + 28·i (i = 0..15) | CONTEXTi PAGE_TABLE_BASE_LO/HI, START_LO/HI, END_LO/HI, CNTL | 0x72b+2i, 0x72c+2i, 0x74b+2i, 0x74c+2i, 0x76b+2i, 0x76c+2i, 0x6c0+i | 0x940+8i, 0x941+8i, 0x942+8i, 0x943+8i, 0x944+8i, 0x945+8i, 0x740+i |
| +0x1f0 + 20·j (j = 0..17) | INVALIDATE_ENGj ADDR_RANGE_LO32/HI32, REQ, ACK, SEM | 0x707+2j, 0x708+2j, 0x6e3+j, 0x6f5+j, 0x6d1+j | 0xa03+8j, 0xa04+8j, 0xa01+8j, 0xa02+8j, 0xa00+8j |

(Navi values: from the disassembly; their names: `mmhub_2_0_0_offset.h`. MMHUB 2.3:
`mmhub_2_3_0_offset.h`. Strides checked against both headers for CONTEXT1, CONTEXT15, ENG1 and
ENG17: in 2.3 the context page-table and invalidate-engine registers are 8 apart (for example
`mmMMVM_INVALIDATE_ENG17_ACK` = `0xa02 + 17·8` = `0xa8a`, `CONTEXT15_PAGE_TABLE_BASE_ADDR_LO32` =
`0x940 + 15·8` = `0x9b8`), and `CONTEXTi_CNTL` is 1 apart. The Navi column matches the header too,
so the disassembly was read correctly.)

The bit layout of `MMVM_INVALIDATE_ENG0_REQ` is the same in 2.0 and 2.3 (PER_VMID 0, FLUSH_TYPE 16,
L2_PTES 19, PDE0..2 20–22, L1_PTES 23, CLEAR_FAULT 24, LOG 25, 4K_ONLY 26), so
`getValue_VM_INVALIDATE_ENG_REQ` can stay.

HWLibs' own MM hub init is already right: the GC version is presented as 10.3.3, which selects
`vm_10_3_3_*` and `mmhub_2_3_0_initialize_registers`. Only the accelerator's per-hub table is wrong.
This matches the upstream note ("Navi's MMHUB 2.0 VM regs … are other regs on MMHUB 2.3, so the VMPT
job's invalidate-ack poll never ends -> SDMA0_PAGE hang"). The kext's `mmhubDump` (vmwatch.cpp)
already reads MMHUB 2.3 at `0x1A000 + 0x740/0x940`.

**Fix C:** route `AMDMMHub_2_1_1::fillVMRegisters` to a replacement. It fills the same struct with
the MMHUB 2.3 offsets on the IP's base index 1 (read through the same `[+0x2c0]→[+0x58]` call with
segment 1, or the discovery base `0x1A000`) and returns true.

## 6. Open questions (answer before or during the first boots)

1. **fw_shared SMU interface.** Linux sets `fw_shared->smu_interface_info.smu_interface_type = 1`
   for VCN 3.1.1 (2 for 3.1.2) and the `AMDGPU_VCN_SMU_VERSION_INFO_FLAG` present flag
   (`vcn_v3_0.c` sw_init). Apple's VCN 3.0 path probably does neither. Find where HWLibs or the
   accelerator fills the VCN fw_shared buffer (`present_flag_0`) and whether the 3.1 firmware needs it.
2. **PSP load of the VCN image.** The kext presents MP0 13.0.8 as 11.0.11. Check that the PSP 11 path
   in HWLibs (`psp_np_fw_update_vcn_sram`, `_engine_vcn_submit_sram`, `GFX_FW_TYPE_VCN`) is accepted
   by PSP 13.0.8. The log will show it: `SWIP_Firmware_Info` "VCN Version" ≠ 0.
3. **DPG vs. non-DPG start.** Linux enables `AMD_PG_SUPPORT_VCN_DPG` on Yellow Carp. HWLibs picks
   `engine_3_0` DPG settings from the Navi 23 caps. Either may work; watch `vcn_hw_init` / `UVD_STATUS`.
4. **User-space side.** `AMDRadeonVADriver2.bundle` reads the restored `IOGVA*` properties (Navi 23
   codec list). Mesa drives VCN 3.1.1 with the same VCN 3.0 decode interface, so this is expected to
   work, but it is not verified.

## 7. Plan: patch 0055 behind a new boot-arg, tested in safe steps

All behind **`-rmbvcnfw`** (new), so the working boot stays as it is. `noVideoEngine` stays on until
step 3. Every step needs a reboot on the hardware, with the fallback OpenCore entry ready.

| Step | Boot-args added | What it proves | Risk |
|---|---|---|---|
| 1 | `-rmbvcnfw` (Fix A + B) | VCN firmware loads and the engine initializes: `SWIP_Firmware_Info` "VCN Version" ≠ 0, `vcn_hw_init` OK in the log. Video stays hidden, so nothing submits decode work. | low: init only |
| 2 | `-rmbvcnfw` (+ Fix C) | MM hub table correct: `mmhubDump` shows MM contexts with sane bases; no VMPT/SDMA hang during normal use | low–medium |
| 3 | `-rmbvcnfw -rmbvcn` | VideoToolbox: `VTIsHardwareDecodeSupported` = yes; decode a short H.264 clip with a small test tool; `VCN0Dec Commands Completed` > 0 | **high: may panic** |
| 4 | same | Chrome: `chrome://gpu` "Video Decode: Hardware accelerated"; `chrome://media-internals` shows `VideoToolboxVideoDecoder`; HEVC/VP9/AV1 | medium |

Safety net for step 3: wrap `_engine_wait_vcn_fw_loaded` / `_vcn_hw_init`. If either fails or times
out, strip the video properties again, so VideoToolbox never reaches a dead engine.

## 8. Reproducing the research

```bash
bash docs/porte-610m/setup/build-mac.sh docs/porte-610m/patches   # source tree in ~/fzdrv/src/mendocino
python3 -I docs/vcn/tools/kcsyms.py 'vcn' 200                       # VCN symbols in Apple's AMD kexts
python3 -I docs/vcn/tools/dis.py AMDRadeonX6000HWLibs __ZN35AMDRadeonX6000_AMDRadeonHWLibsX600025populateFirmwareDirectoryEv
python3 -I docs/vcn/tools/dis.py AMDRadeonX6000 __ZN29AMDRadeonX6000_AMDMMHub_2_1_115fillVMRegistersEP25AMD_GFX10_VM_REGS_PER_HUB
```

Both scripts only read `/System/Library/KernelCollections/SystemKernelExtensions.kc`, through the KC
parser in `installer/check-binaries.py`. Addresses above are from Tahoe 26.7.3 `25G342`; the kext
must find everything by symbol, never by address.

Linux references (v6.12, MIT/GPL-2.0 headers): `drivers/gpu/drm/amd/amdgpu/{vcn_v3_0.c,
amdgpu_vcn.c,amdgpu_discovery.c,nv.c,amdgpu_ucode.c}`, `pm/swsmu/amdgpu_smu.c`,
`pm/swsmu/smu13/yellow_carp_ppt.c`, `pm/swsmu/inc/pmfw_if/smu_v13_0_1_ppsmc.h`,
`include/asic_reg/mmhub/mmhub_2_{0,3}_0_{offset,sh_mask}.h`. Firmware: linux-firmware
`amdgpu/yellow_carp_vcn.bin`.

## 9. Testing step 1 (patch 0055, `-rmbvcnfw`)

What it should show, and what each outcome means:

| Look at | Good | Bad, and what it points to |
|---|---|---|
| boot | the desktop comes up as before | hang or panic: boot the fallback entry and send `/private/var/log/rmb-msgbuf.log` |
| log `vcnfw: on (-rmbvcnfw): embedded VCN image 0x8c550 bytes, '$PS1' header ok` | present | `MISSING`: stale build |
| log `smu_hw_init: PowerUpVcn resp 1, PowerUpJpeg resp 1` | both `1` | other value: the PMFW refused; compare `PGFSM_STATUS`/`POWER_STATUS` before and after |
| log `vcnfw: getFirmware(type 8, ativvaxy_vcn3_1.dat): ... answering the embedded VCN 3.1 image` | present, and no more "AMD Error: Firmware ativvaxy_vcn3_1.dat not found" | absent: HWLibs never asked (look at `vcn_sw_init`) |
| log `psp-km: LOAD_IP_FW type=...` with size `0x8c550` or close | `ret=0 tos=0` | non-zero `tos`: the PSP rejected the image (open question 2) |
| log `vcnfw: << vcn_hw_init #1 = 0`, `<< engine_wait_vcn_fw_loaded = 0` | `0` | non-zero or a 1 s wait: firmware not running (open questions 1 and 3) |
| `ioreg -l -w0 \| grep -o '"VCN Version"=[0-9]*'` | not `0` | `0`: firmware not loaded |

Video stays hidden in this step, so `VTIsHardwareDecodeSupported` still says no. That is expected.

### Turning it on and off: `installer/vcn-test.sh`

```bash
bash installer/install-610m.sh --update --kext ~/fzdrv/out/RembrandtGfx.kext   # the 0055 kext only (backs up the EFI)
bash installer/vcn-test.sh enable     # backs up config.plist + kext, adds -rmbvcnfw
bash installer/vcn-test.sh status     # boot-args in config.plist and of this boot, kext label
```

The script finds the OpenCore EFI from the newest backup in `~/Radeon610M-backup` (it stores the
partition UUID). If there is no backup, it uses the partition OpenCore booted from. So it reaches the
internal EFI even when macOS was started from the rescue USB stick. `--efi diskXsY` overrides it.

**Fallback**, if the test boot hangs, panics or misbehaves:

1. At the OpenCore picker, start the fallback entry or the **rescue USB stick** (INSTALL.md, Step 1).
2. In Terminal: `bash installer/vcn-test.sh disable`. This removes `-rmbvcnfw` (and `-rmbvcn`). The
   `0055` kext without them behaves as `0054`.
3. Restart. Before that, copy `/private/var/log/rmb-msgbuf.log` from the internal disk if you can.
   It holds the failed boot.

Other ways back: `vcn-test.sh restore` puts back `config.plist` and the kext from the newest backup
taken with the test off, and `install-610m.sh --undo` restores the whole `EFI/OC` from before the
installer ran.

### By hand, without a working macOS

From macOS Recovery (Terminal) or another Mac/PC that can open the disk's EFI partition:

```bash
diskutil mount disk0s1    # the internal EFI on this laptop (NVMe); check with: diskutil list
/usr/libexec/PlistBuddy -c "Print :NVRAM:Add:7C436110-AB2A-4BBB-A880-FE41995C9F82:boot-args" /Volumes/EFI/EFI/OC/config.plist
```

Then `Set` the same key to the printed value without `-rmbvcnfw`, or edit `config.plist` in any text
editor (`NVRAM > Add > 7C436110-… > boot-args`) and delete ` -rmbvcnfw`.

## 10. Step 1 results (2026-12-15, Lenovo V14 G4 AMN, Tahoe 26.7.3, kext `0055` with `-rmbvcnfw`)

Booted to the desktop. No GPU hang, fault or reset in the kext log.

| Check | Result |
|---|---|
| `vcnfw: on` | `embedded VCN image 0x8c550 bytes, '$PS1' header ok` |
| firmware lookup | `getFirmware(type 8, ativvaxy_vcn3_1.dat): … answering the embedded VCN 3.1 image`; the "not found in directory" error is gone |
| PSP load | **new entry in `psp_np_fw_load`: `type 14 -> load`, `LOAD_IP_FW type=14 ret=0 tos=0 … size 0x8c550`**. PSP 13.0.8 accepts the image through Apple's PSP 11 path (open question 2: answered) |
| PMFW | `PowerUpVcn resp 1, PowerUpJpeg resp 1`. Before: `PGFSM_STATUS ffffffff POWER_STATUS ffffffff` (not readable, domain off). After: `PGFSM_STATUS 2aaaaaaa POWER_STATUS 801` |
| HWLibs | `vcn_sw_init = 0`, `vcn_hw_init = 0` |
| `ioreg` `SWIP_Firmware_Info` | **`"VCN Version"=68292642` = `0x04121022`**, the `ucode_version` of `yellow_carp_vcn.bin` (was 0) |
| VideoToolbox | still no hardware decode (expected: `noVideoEngine` hid 8 properties) |

Order at boot: `vcn_sw_init` (13.12 s, firmware fetched) → PSP `LOAD_IP_FW` type 14 (14.27 s) →
`PowerUpVcn` (14.44 s) → `vcn_hw_init` (14.50 s) → accelerator `AMDVCN3HWEngine powerUp = 1` (15.62 s).
Linux has the same order (PSP loads the ucode, `smu_hw_init` powers up, then `vcn_v3_0_hw_init`).

Observations for step 2 and 3:

- After `vcn_hw_init` the VCN tiles are still gated (`PGFSM_STATUS 0x2aaaaaaa`, each 2-bit field 2 =
  off), `UVD_STATUS` reads `deadbeef` and `VCPU_CNTL` `ffffffff`. HWLibs does not start the VCPU at
  init: it is started on demand, when a decode queue is created. That happens only once video is
  shown to VideoToolbox (step 3), so watch `vcn_start`/queue creation there.
- `_engine_vcn_submit_sram` and `_engine_wait_vcn_fw_loaded` were never called: with PSP loading, the
  image goes through `psp_np_fw_load` (type 14) instead. The old 248.97 s hang was in
  `_engine_vcn_fw_loaded`, on the path where the firmware was missing.
- `pTtlCreateHybridEngine failed! (status: 4)` at 15.62 s sits between `engine slot 1 SDMA … start = 1`
  and `engine slot 2 … no SDMA1 on Rembrandt, ignoring`: it is the missing SDMA1, not VCN.
- `Error SW_IP_CLIENT_ID__GC: event_id=0xc00c0401` (13.12 s) and `psp_np_fw_load_wait_and_get_status:
  fw is unsupported` (tag `0x20`) are GC/PSP entries. The PSP one was already in the `0054` boot. The
  `0054` log was not kept, so whether the GC one is older could not be compared.

## 11. Step 2: patch 0056, `-rmbmmhub23` (fix C)

What the patch does (details in the patch message): `AMDMMHub_2_1_1::fillVMRegisters` is wrapped. After
Apple's fill, **VM contexts 1–15 and the 18 invalidate engines** get their MMHUB 2.3 offsets on base 1
(`0x1a000`, read from the discovery table: hw_id 34, v2.4.0).

Kept as Apple fills them, on purpose:
- the header (`L1_TLB_CNTL`, L2 and fault registers). `AMDGFX10Hardware::initializeTlbRegs(hub)`
  writes `0x40` to the `+0x00` register through an accessor whose meaning (set or OR) is not known.
  On the real register that could change MMHUB setup that HWLibs already made.
- context 0 (VMID 0, the GART the display reads through), set up by HWLibs'
  `mmhub_2_3_0_initialize_registers`.

Both are what runs today, so the working desktop does not depend on them changing.

How the table is used (26.7.3 disassembly): `AMDGFX10VMM::fillVMRegisters` zeroes `0x6b0` bytes at
`vmm+0xba0` and fills hub 0 (GC) there and hub 1 (MM) at `+0xef8` through vtable `+0x120`.
`prepareVMInvalidateRequest` reads context `i` (`+0x30 + 28·i`: base, start, end) and engine 5 or 6
(`+0x1f0 + 20·j`: range lo/hi, REQ, ACK; SEM at `+0x10` not used there). `programAndInvalidateVM`
writes the request by CPU MMIO and polls the ACK up to 0x30 times.

Checks done before writing it: all 195 remapped fields match `mmhub_2_3_0_offset.h`; Apple's Navi fill
(simulated from the disassembly) matches `mmhub_2_0_0_offset.h`; the table ends at `0x358`, the hub
stride. At run time the wrapper only changes the table if every moved field holds `base0` plus its
Navi offset; otherwise it logs the mismatch and leaves the table alone.

### Testing step 2

```bash
bash installer/install-610m.sh --update --kext ~/fzdrv/out/RembrandtGfx.kext   # kext 0056
bash installer/vcn-test.sh enable              # step 2: -rmbvcnfw -rmbmmhub23
```

| Look at | Good | Bad, and what it points to |
|---|---|---|
| boot, desktop, moving windows, a few minutes of use | as with step 1 | black screen, frozen picture, hang or panic: the MM hub change touched something the display uses. Fall back with `vcn-test.sh enable --step 1` (from the rescue stick) and send the log |
| log `mmhub23: discovery MMHUB found v2.4.0 bases 0x13200 0x1a000: MMHUB 2.3 layout, base 1 used` | present | other: hub not recognized, nothing changed |
| log `mmhub23: fillVMRegisters #1: MM hub table on MMHUB 2.3 offsets (base 0x1a000, was base0 0x13200)` | `CONTEXT1 base/cntl 0x1a948/0x1a741`, `ENG5 req/ack 0x1aa29/0x1aa2a`, `ENG6 req/ack 0x1aa31/0x1aa32` | `table NOT changed`: layout differs on this macOS |
| log `mmhub: mmhub23 +60 s: …` | MMHUB 2.3 state read back (fb range, contexts) | missing: no route, see above |
| everything from step 1 (`vcnfw:`, `"VCN Version"`) | unchanged | |

Fallback: `bash installer/vcn-test.sh disable` turns off both steps; `--step 1` keeps only step 1.

### Step 2 results (2026-12-15, Lenovo V14 G4 AMN, Tahoe 26.7.3, kext `0060` with `-rmbvcnfw -rmbmmhub23`)

Booted to the desktop. No GPU hang, fault or VM fault, and the desktop was used normally for 10+ minutes.

| Check | Result |
|---|---|
| discovery | `mmhub23: discovery MMHUB found v2.4.0 bases 0x13200 0x1a000: MMHUB 2.3 layout, base 1 used` |
| table | `fillVMRegisters #1: MM hub table on MMHUB 2.3 offsets (base 0x1a000, was base0 0x13200): CONTEXT1 base/cntl 0x1a948/0x1a741, ENG5 req/ack 0x1aa29/0x1aa2a, ENG6 req/ack 0x1aa31/0x1aa32`: exactly the expected values |
| `mmhub: mmhub23 +60 s` | L2 fault status 0; context 0 = GART (`cntl 1555481`, base `3_cfdfc001`); contexts 1–15 `cntl 3b` with base 0. Nothing has used the MM hub's per-process contexts yet, because video is still hidden |
| step 1 | unchanged: firmware served, `PowerUpVcn` → `POWER_STATUS 801`, `vcn_hw_init = 0` |

New in the logs of `0060`: HWLibs creates **3 VCN queues at init** (`vcn_create_queue #1..#3 = 0`, at
16.29–16.31 s, before the accelerator's MM hub table is filled). The VCN tiles stay gated
(`PGFSM_STATUS 2aaaaaaa`, `UVD_STATUS deadbeef`), so the queues exist but the VCPU is not running.
It should start in `vcn_start_queue`, which step 3 will show.

Test tool for step 3: `tools/vt-decode-test.swift` (`check`, `gen`, `decode`). Before step 3, with
video hidden: `check` says no for all four codecs; `decode` with the hardware decoder required fails
with `-12906` (no decoder). With software allowed, it decodes 120 of 120 frames with 0 differences for
both H.264 and HEVC.

## 12. Step 3: patch 0060, `-rmbvcndecode`

The first step that sends decode work to VCN. Run it only after step 2 has booted cleanly and the
desktop worked for a while.

What the patch does:
- `noVideoEngine` still hides the 8 video properties (`IOGVA*`, `IOVARendererID`, `IOVARendererSubID`,
  `IODVDBundleName`) as soon as the accelerator appears, so nothing reaches VCN before the checks. It
  now keeps a copy of what it hid.
- With `-rmbvcndecode` it gives the copy back once this boot shows every piece steps 1 and 2 proved:
  VCN firmware served to HWLibs, `vcn_hw_init` returned 0, the PMFW accepted `PowerUpVcn`, and the MM
  hub table was moved to MMHUB 2.3. If that is not the case 120 s after the accelerator appeared, video
  stays hidden for the boot, as without the boot-arg.
- HWLibs `_vcn_notify_tdr` and `AMDVCN3HWEngine::dumpEngineHangState` are watched. If either is called,
  the properties are hidden again for the rest of the boot. New sessions go back to software. A hang
  that is already under way is not undone by this, and may still need a reboot.
- `vcn_create_queue`, `vcn_start_queue` and `vcn_stop_queue` are logged (first 8 calls) with
  `PGFSM_STATUS`, `POWER_STATUS`, `UVD_STATUS` and `VCPU_CNTL`. Step 1 showed that HWLibs starts the
  VCPU there, not at init.

Open question 1 (fw_shared `smu_interface_info`) is still open. HWLibs asks for `ativvaxy_vcn3_1.dat`
itself, so its VCN 3.1 code path exists, but whether it sets the SMU interface type for an APU was not
traced. The queue logs of step 3 are the first place it would show (VCPU not starting, or
`UVD_STATUS` not reaching idle).

### Testing step 3

```bash
bash installer/vcn-test.sh enable --step 3     # -rmbvcnfw -rmbmmhub23 -rmbvcndecode, needs kext 0060
```

| Look at | Good | Bad, and what it points to |
|---|---|---|
| log `vcndecode: on`, `dumpEngineHangState watched`, `vcn_notify_tdr watched` | present | `NOT routed`: no hang guard; turn the step off |
| log `vcndecode: VCN ready at +N s (...)` | `8 video properties given back` | `VCN not ready 120 s after ...` with the reason: step 1 or 2 did not hold at this boot |
| `VTIsHardwareDecodeSupported` H.264 / HEVC | yes | no: VideoToolbox does not take the properties back at run time (then they must stay from boot) |
| play a short H.264 video (QuickTime) | plays, `HWChannel VCN0Dec Commands Completed` > 0 in `ioreg` | stalls: look for `vcn_create_queue` / `vcn_start_queue` results and `vcndecode: ... hang` in the log |

Fallback: `bash installer/vcn-test.sh enable --step 2` keeps steps 1 and 2; `disable` turns off all three.

### Step 3 results (2026-12-15, kext `0060`, `-rmbvcnfw -rmbmmhub23 -rmbvcndecode`)

- The gate worked: `vcndecode: VCN ready at +1 s (firmware served, vcn_hw_init 0, PowerUpVcn accepted, MM hub table on MMHUB 2.3, hang hooks tdr/dump): 8 video properties given back`. `vt-decode-test check`: hardware decode **H.264 yes, HEVC yes** (VP9 and AV1 no: Apple's Navi 23 codec list).
- **AppleGVA refused the AMD renderer on this SMBIOS.** A decoder that required hardware failed with `-12913`, and the log said `GVA error: AVDCreateGPUAccelerators: Error loading GPU renderer`. AMD's own entry point (`AMDRadeonVADriver2` `AVD_CreateAVDAccelerator`) succeeds when called in a test process (renderer ID `0x01020004`; selector `0x100` reports device `0x73ff`, family 10 = Navi 23). The cause is AppleGVA's renderer choice (disassembly of `AVDGetGPUAccelerators`). It sorts renderers by `IOVARendererID`: `0x1080xxx` are Intel and `0x1020000/2/4` are AMD. It then uses AMD only on three board-ids: Mac Pro 2013 `Mac-F60DEB81FF30ACF6`, iMac Pro `Mac-7BA5B2D9E42DDD94` and Mac Pro 2019 `Mac-27AD2F918AE68F61`. On `MacBookPro16,2` (`Mac-5F9802EFE386AA28`) it wants Intel, and this machine has none. Four preferences in `com.apple.AppleGVA` override that: `gvaForceAMDAVCDecode`, `gvaForceAMDAVCEncode`, `gvaForceAMDHEVCDecode` and `gvaForceAMDKE` (all of them). With **`defaults write com.apple.AppleGVA gvaForceAMDKE -bool YES`** (user preference; undo with `defaults delete com.apple.AppleGVA gvaForceAMDKE`), the log says `GVA info: AVDGetGPUAccelerators, force AMD`.
- **Then the decode reached VCN.** `using hardware decoder: true`, `HWChannel VCN0Dec Commands Submitted` 366 after three runs. `vcn_start_queue` = 0, and `engine_vcn_submit_sram` now runs at queue start (DPG SRAM). `UVD_POWER_STATUS` went `0x801` → `0x905` (DPG mode, `UVD_PG_MODE` and `UVD_PG_EN`) and back to `0x901` at `vcn_stop_queue`. No hang and no TDR: the desktop kept working.
- **But every frame came back empty** (luma 0). Apple's driver logged 1395 MM hub VM faults: 540 reads at `0x400010000` / `0x400030000` in vmid 0, and 855 writes at `0xfffffffff000` in vmid 15. The two read addresses are `0x20000` (`AMDGPU_VCN_STACK_SIZE`) apart: the VCPU's stack and context cache windows. The VCPU runs, but its memory is not mapped through the MM hub.

Leading suspect for the vmid 0 reads: context 0 of the accelerator's MM hub table, which 0056 left on Navi offsets. If Apple reprograms context 0 after HWLibs' init (as it does on the GC hub), the MM hub never gets it. Patch `0061` measures that and offers a fix (step 4):
- `vcnVmProbe` (with `-rmbvcndecode`): after `vcn_start_queue` and before `vcn_stop_queue`, it logs every enabled GC and MM context (CNTL, base, start, end), the MM fault status, and which GC VMID maps `0x400010000`, `0x400030000` and `0xfffffffff000`.
- `-rmbmmctx0`: before `vcn_start_queue`, **only if** GC context 0 maps `0x400010000` and MM context 0 does not, it copies GC context 0 into MM context 0 and invalidates the MM TLB for vmid 0 (engine 17, with its semaphore). Otherwise it logs why it did nothing. Stage 3's MMIO write rules let exactly those MM registers through.

### Testing step 4

```bash
defaults write com.apple.AppleGVA gvaForceAMDKE -bool YES   # once, as the logged-in user
bash installer/vcn-test.sh enable --step 4                  # needs kext 0061
# after the reboot, nothing else using video first:
~/Radeon610M-kexts/vt-test/vt-decode-test decode ~/Radeon610M-kexts/vt-test/clip-h264.mov
```

Read in the log: `vcnvm: after vcn_start_queue: GC contexts ...`, the `va 400010000:` line (which VMID maps it), and `mmctx0: ...`. If the frames are still empty, the `vcnvm` lines say what to map next.

### Step 4 results (2026-12-15, kext `0061`, `... -rmbvcndecode -rmbmmctx0`)

- The decode ran again with `gvaForceAMDKE`: hardware decoder, 120 frames, every frame empty (luma 0), same MM faults, no hang.
- **Context 0 is not the cause.** GC context 0 holds only the GART (`ffbfa00`–`ffffe00` in pages, base `3_cfdfc001`), the same as MM context 0, so `mmctx0` correctly copied nothing.
- **0056 works for the process VMs.** During the decode, Apple programmed MM context 2 with the decode process's page table (`b4_3b0ff000`, `0x4_0000_0000`–`0x23_ffff_ffff`), the same table as GC vmid 6. GC contexts 1–13 are per-process VMs over that range.
- **`0x400010000` and `0x400030000` are mapped in no VMID** (walked in every enabled GC context). The pair matches Linux's PSP-mode VCN start: `UVD_LMI_VCPU_CACHE1_64BIT_BAR` = `gpu_addr` (stack) and `CACHE2` = `gpu_addr + AMDGPU_VCN_STACK_SIZE` (context), both read through vmid 0. So HWLibs hands the VCPU a VCN buffer address, `0x4_0001_0000`, that no page table on this machine maps in vmid 0. The `0xfffffffff000` writes in vmid 15 look like an address that was never filled in (fence or feedback).
- Next: find where HWLibs gets `0x4_0001_0000`. `engine_vcn_submit_sram` only forwards to the CGS callback `_internal_cgs_submit_sram`; the DPG SRAM it submits holds the `UVD_LMI_VCPU_CACHE*_64BIT_BAR` writes. Dumping that list at `vcn_start_queue`, plus the memory HWLibs allocates in `vcn_create_queue`, should say which allocation it is and in which VM it was meant to be mapped.

A freeze happened on the step 3 boot at about 21:21:40, 7 minutes after the last decode test. The unified log shows no VM fault, GPU error or timeout after the tests at 21:13–21:14, so it is not tied to VCN activity on the evidence there. The kext's own log of that boot was lost: the file had passed 32 MB and was truncated when the next boot opened it.

### Step 4b: patch 0062, tracing the buffer address

With `-rmbvcndecode`, kext `0062` logs `vcnmem: cgs_alloc #N size .. align .. type .. flags .. -> ret .. out0 .. out1 ..` for HWLibs' internal CGS allocator (first 40 calls) and `vcnmem: sram[i] reg=value ...` for the first two DPG SRAM submits. After a decode test: find `400010000` among the `cgs_alloc` outputs and among the SRAM values. The register addresses are byte addresses (VCN base `0x7800` dwords = `0x1e000` bytes); the `UVD_LMI_VCPU_CACHE1/2_64BIT_BAR_LOW/HIGH` pairs should hold `0x00010000`/`0x4` and `0x00030000`/`0x4`.

### Step 4b results (kext `0062`) and step 5 (`0063`, `-rmbvcnagp`)

HWLibs' internal CGS allocator made 6 buffers at init. All of them are mapped addresses:

| # | size | type | address | use |
|---|---|---|---|---|
| 1 | `0xa0000` | 0 (local) | `f4_0fb4_3000` | VCN buffer: stack `0x20000` + context `0x80000` |
| 2 | `0x200` | 2 | `ff_bfe1_0000` | |
| 3 | `0x58` | 2 | `ff_bfe1_1000` | `fw_shared` |
| 4 | `0x10000` | 2 | `ff_bfe1_2000` | |
| 5, 6 | `0x8000` | 0 | `f4_0fb2_e000`, `f4_0fb2_6000` | |

The DPG SRAM (256 bytes, 32 pairs; register names from `vcn_3_0_0_offset.h` with Linux's `SOC15_DPG_MODE_OFFSET`, video range = register − `0x80`, AON range = register + `0xc000`) is Linux's `vcn_v3_0_mc_resume_dpg_mode` for PSP loading in indirect mode:

- `CACHE_64BIT_BAR` (firmware window) is 0 and `CACHE_SIZE0` is 0; `CACHE1_64BIT_BAR` (stack, `SIZE1 0x20000`) is 0. The PSP fills these.
- `CACHE2_64BIT_BAR` (context) is `f4_0fb6_3000` = buffer #1 + `0x20000`, size `0x80000`.
- `NC0_64BIT_BAR` is `ff_bfe1_1000` = buffer #3, size `0x58` (`fw_shared`).
- Also `UVD_VCPU_CNTL`, `UVD_LMI_CTRL 0x307308`, `UVD_MPC_*`, `UVD_GFX10_ADDR_CONFIG 0x41` and `UVD_MASTINT_EN 2`.

So `0x4_0001_0000` comes from neither HWLibs nor a VM: the PSP writes it. The kext sends `SETUP_TMR` as Linux does for PSP 13.0.8 (`virt_phy_addr = 1`, `sys_pa 4_3f400000`, size `0xa00000`; MC `f4_7f400000`), so the PSP programs physical addresses. On an APU, Linux reaches those through the MM hub's **AGP aperture** (`mmhub_v2_3_init_system_aperture_regs`). Here AGP is off (`BOT 0xffffff > TOP 0`), so they went through VM context 0 and faulted. Apple's fault print may also not show the exact address. In the IH counts after a decode, the faults are client `0x12` (VMC, 1702 entries) and VCN is client `0x10` (244 entries).

Patch `0063`:
- ihFlush keeps the first 12 raw IVs of clients `0x12` and `0x10`, printed by `vcnVmProbe` (`iv: ... VMC #n src .. vmid .. addr ..`, address decoded as Linux `gmc_v10_0_process_interrupt`).
- `-rmbvcnagp`: once, before the first VCN queue starts, and only when AGP is off. `AGP_BOT = AGP_BASE = MMMC_VM_FB_OFFSET` (`0x3c0`) and `AGP_TOP = 0x43f`, so MC equals physical over the 2 GB carve-out `0x3_c000_0000`–`0x4_3fff_ffff` (the TMR is at its top). `SYSTEM_APERTURE_LOW` comes down to `0xf000`, then vmid 0 is invalidated on engine 17. The display reads through the FB aperture, which does not change.

```bash
bash installer/vcn-test.sh enable --step 5      # -rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbvcnagp, needs kext 0063
```

### Step 5 results (2026-12-15, kext `0063`, `-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbvcnagp`)

- The boot was normal. `vcnagp:` at the first `vcn_start_queue`: AGP `top/bot/base 0/ffffff/0 -> 43f/3c0/3c0`, system aperture low `3d0000 -> f000`, eng17 invalidate acked. The display was not disturbed.
- **The VCPU stack/context read faults (`0x400010000`, `0x400030000`) are gone.** No VMC IV was seen right after `vcn_start_queue`, and `POWER_STATUS` went `801 -> 905` (VCN powered up).
- **VCN now hangs instead of completing empty frames.** `VCN0Dec` completed 0 of 2 submits. About 5 s later Apple raised a GPU restart (`resetHardware(8000)`), `vcn_notify_tdr` hid video again, and `UVD_STATUS` read `0x26`.
- Faults left (raw IV, decoded as Linux `gmc_v10_0_process_interrupt`): one **write at MC `0xf1e000`, vmid 0** (`80a90012 8f736aa6 0 0 00000f1e 00000020 0 0`), plus Apple's print of a write at `0xfffffffff000`, vmid 15. The gpuRestart report also shows 11 RSMU security events on `UVD0` (register `0x1fd58`, read).
- **The restart did not end the hang.** Apple replayed the pending `VCN0Dec` job after each reset: a GPU restart about every 7 s for 100 s (14 reports in `/Library/Logs/DiagnosticReports`) until the machine froze and was switched off. Hiding video does not stop a job already queued.
- Next: (1) find what `0xf1e000` is (a VCPU write in vmid 0 below the FB and AGP ranges: a fence/rptr write-back or an address the PSP or firmware built relative to something else), and (2) a kext guard that, after the first VCN hang, stops the VCN queue from being restarted (so a hang costs one GPU restart, not a freeze). Steps 3 to 5 must not be used for everyday work until (2) exists; the installer was put back on step 2.

### Hang guard: patch 0064

Why the restart looped (AMDRadeonX6000, Tahoe 26.7.3): `AMDAccelChannel::resetHardwareAndReplay` resets the hardware (here `resetHardware(8000)` and HWLibs `vcn_stop_queue`), then `replayBuffers(guiltyTask)` sends every pending command buffer again; for the guilty task the IBs are emptied, but a fence is still sent. VCN's queue is not started again (`vcn_start_queue` ran once in 100 s), so nothing on VCN completes, the event times out, and the cycle repeats. `IOAccelEventMachineFast2::finishStamp` is no way out: it waits for the stamp.

`AMDHWChannel` fields used: `+0x80` last submitted HW timestamp (`getCommandSubmitTimestamp` returns it + 1), `+0x84` last read, `+0xc0` CPU pointer to the fence dword (`timestampUpdated` reads it), `+0xc8` its GPU address (`initializeFence`). After a reported VCN hang, the guard writes `+0x80` into `*(+0xc0)` for each VCN channel every 100 ms, which is what VCN's fence packet does. Log: `vcnguard: on`, `vcnguard: channel #n ...` (first submit), `vcnguard: ... arming`, `vcnguard: channel #n fence a -> b`.

Test plan: step 5 again, one decode with `gvaForceAMDKE`. Expected: one GPU restart, then `vcnguard: ... fence` lines and no further `GPURestartSignaled` for `VCN0Dec`.

### Step 5 again with the guard (2026-12-15, kext `0064`)

- Boot normal, `vcnguard: on (2/2 VCN channel commit hooks)`. The first submit logged `channel #0 VCN2Dec: submitted 1, read 0, fence at 0, fence GPU ffbfe401c0`: the field offsets read as expected (fence in GART, values 0/1).
- Two hardware decodes of the H.264 clip (`gvaForceAMDKE` on only during each run): **no hang, no GPU restart, no MM hub VM fault** (no VMC IV at all). The guard never armed. VCN raised its fence and trap interrupts (IH client `0x10`, src `0x7c` then `0x72`, `src_data[0]` 1, 2, 3 ... in step), so the VCPU runs, reads its rings and completes jobs.
- **Every frame is zero**: 120 of 120 decoded in 0.3 s, frame 30's luma plane is 100 % value 0 (software decode of the same clip: 0 frames differ). The output buffers are not written.
- So the hang of the first step 5 run (write fault at `0xf1e000`) does not happen every time. Keep the guard.
- Next questions: does the decode message reach the firmware with valid buffer addresses (the IBs are in the decode process VM, MM context 2); are VCLK/DCLK running (PMFW `PowerUpVcn` only powers the tile up; Linux also sets VCN clocks through the SMU); what the firmware reports in `fw_shared` and the message buffer's status fields.

### Guard and diag on the hardware (2026-12-16, kext `0067`, step 5)

- One H.264 decode: **VCN hung again, and the guard held.** One GPU restart (`resetHardware(8000)`, `vcn_stop_queue`), then `vcnguard: channel #0 fence 2 -> 4 (submitted)`, `4 -> 5`, and one job about every 5 s after that (the decoder process retrying) until the session ended at +31 s. No second restart, no freeze; the machine stayed usable.
- `vcndiag` (Apple's register set): right after `vcn_start_queue` every VCN register but `POWER_STATUS` (905) reads `0xdeadbeef`; 10 ms later `POWER_STATUS 906`, `UVD_STATUS 0x26`, decode ring `RBC_RB_RPTR 0` / `WPTR 0x80`. Before the stop (6 s later) the ring still has `RPTR 0`, `WPTR 0x80`: **the VCPU never fetched a command.** `NC0_BAR = ff_bfe1_1000` (`fw_shared`, as programmed). `GPCOM_DATA0 0x9dadfcc2`.
- Two MM hub faults in vmid 0 at low addresses: read at `0xb67000` (`src_data[1] 0x40`), write at `0x16e000` (`0x20`). The first step 5 hang wrote at `0xf1e000`. The run that completed its jobs (2026-12-15 23:55) had no fault.
- So there are two outcomes from the same boot-args: (a) the VCPU never reads its ring and touches small vmid-0 addresses, then hangs; (b) the VCPU runs every job but writes no picture. (a) looks like the VCPU running with wrong windows or before it finished booting (Linux waits for the firmware to report ready in `vcn_v3_0_start_dpg_mode` before it touches the ring).

### Step 6: hardware decode works (2026-12-16, kext `0069`, `-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbvcnagp -rmbmmhubcfg`)

- `0068` at boot: HWLibs' GART PTEs for the VCN buffers are `VALID|SYSTEM|SNOOPED`, MTYPE UC (fine). The MM hub's hub-wide setup was the power-on one (HWLibs writes it at MMHUB 2.1 offsets): no `ENABLE_ADVANCED_DRIVER_MODEL` in `MX_L1_TLB_CNTL`, no L2 fragment processing, BIGK fragment size 0, retry-fault interrupts on.
- `0069` copies those five registers from the GC hub before the first VCN queue starts: `L1_TLB 1d19->1d59 L2_CNTL c0601->c0603 L2_CNTL3 80100007->80120007 PF_CNTL 3ffffffc->1ffc PF_CNTL2 a0000->0`, then invalidates.
- **Result, three decodes in one boot (`vt-decode-test`, `gvaForceAMDKE` on only during the runs):**
  - H.264 1280x720, 120 frames: hardware decoder, **0 frames differ**, 0 errors, 0.47 s.
  - HEVC, same clip: hardware decoder, **0 frames differ**, 0 errors, 1.46 s.
  - H.264 again: 0 frames differ, 0.44 s.
  - MM hub VM faults 0, GPU restarts 0. The decode ring moves (`RBC_RB_RPTR` follows `WPTR` within 10 ms), 122 fence + 122 trap interrupts for 120 frames.
- Not yet tested: other boots (the earlier failures alternated between runs), real players (Safari, QuickTime, Chrome), long playback, sleep/wake, encode (`VCN0Enc`), 4K. Apps only use the AMD decoder on this SMBIOS with `gvaForceAMDKE`.
- Second boot on step 6 (same day): H.264, HEVC, H.264 again, each 120 of 120 frames correct, no VM fault, no GPU restart (366 fence/trap interrupts for 360 frames).

## H.264 encode: B-frames are wrong (2026-12-28, kext `0071`, patch `0072`)

Seen as purple blocks in macOS screen recordings. The first encode checks missed it: they sampled only grey luma.

- **Which frames.** Recording of 519 frames: 251 of 251 B-frames have wrong blocks, 0 of 259 P and 0 of 9 I. The pixels are the same (checksum per frame) from the hardware and the software decoder.
- **Which stage.** Drawn NV12 frames given straight to VideoToolbox show it too, so capture and colour conversion are not needed for it. Hardware encoder with frame reordering: B-frames wrong (luma and chroma), I and P right. Without reordering, or with the software encoder: all right.
- **What the driver sends.** `UveCommand::addPacket` / `addPatchedPacket` of `AMDRadeonVADriver2`, traced in a test process (interface version 1.15; field names from Mesa `ac_vcn_enc.h`, order from `radeon_vcn_enc_3_0.c`). For a B picture: `pic_type` 0 (B), but `l1_reference_picture0_index` `0xffffffff` (a constant in `Vcn3Encoder::setAvcEncodeParams`), `b_picture_enabled` 0 in the spec-misc packet, `colloc_buffer_offset` 0 in the context buffer (the first reconstructed picture is at 0 too). Mesa sets all three when it uses B-frames.
- **Who asks for B-frames.** AppleGVA `isEncModelSupported` reads `System Support` in its `Info.plist` by board-id. `allowFrameReordering` is false for `Mac-7BA5B2D9E42DDD94` (iMacPro1,1) and `Mac-27AD2F918AE68F61` (MacPro7,1), absent for all others, and the code's default is 1 (`movb $1,0x6(%rdi)`).
- **Fix.** `0072` makes that default 0. With the byte changed in the test process: 1 I and 39 P frames, all right. The cost is a little compression.
- **On the hardware** (kext `0072`, one boot, 2026-12-28): log `umd: AppleGVA: no H.264 B-frames from the hardware encoder, page off 0x2da`; `tools/vt-encode-test.swift` OK; a new screen recording has 12 I, 696 P and 0 B frames, and no wrong blocks.

To trace the encoder in a test process, VideoToolbox must not send it to `VTEncoderXPCService`: it reads `VTEncodeServer` (`com.apple.coremedia`) with `CFPreferencesCopyAppValue`, and an interposed `never` keeps the encoder in the process.
