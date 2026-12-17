# DMCUB capture: Radeon 610M (1002:1506, DCN 3.1.6), Lenovo V14 G4 AMN

Recorded on 2026-12-17 with `docs/porte-610m/tools/dmcub_capture.py` (see `LINUX-DMCUB-CAPTURE.md`). This folder keeps the
summary, the A1/A2 diff and, per scenario, `regs.txt`, `windows.txt` and `inbox1_cmds.txt`; the raw dumps (dmesg,
VRAM windows, VBIOS) stay outside the repository.

Status: **all captures done** (B1-B10, A1, A2). A1 was redone with the VRAM fix; the first run is kept as
`A1-gop-before-amdgpu-run1` (registers identical).

## Setup (different from LINUX-DMCUB-CAPTURE.md)
- Installed Fedora 45 on the internal NVMe, not a live USB. Kernel `7.2.11-300.fc45.x86_64`, boot line `rhgb quiet`.
- `drm.debug=0x1e` set at runtime (`/sys/module/drm/parameters/debug`), not on the boot line. Output was written to
  `~/hackintosh/dmcub-capture/` (no CAPTURE stick).
- `amdgpu_dm_dmub_trace_mask`: the write succeeds (rc 0). Reading it back gives `0x0`, then `0x1000100010001` after
  rewriting: that is the per-word GPINT reply, not the mask itself. The trace does get much busier (80 -> 4000+).
- `amdgpu_dm_dmub_fw_state`: `EPERM` from the debugfs entry itself (lockdown `none`, Secure Boot off). Workaround: the
  script now reads the windows straight from VRAM: `win_CW3_data.bin`, `win_CW4_mailbox.bin`, `win_CW5_trace.bin`
  (header `0x1042` = entry count, 16-byte entries = the debugfs trace), `win_CW6_fw_state.bin`, `win_CW7_cw7.bin`,
  `win_REGION4_region4.bin`. These exist from **B8** on (B1-B7 were taken before the fix).
- OUTBOX0 (0x10030) is now dumped as hex too (limit raised to 0x20000).
- `inbox1_cmds.txt` / `outbox1_cmds.txt`: inbox decoded per command (names from `dmub_cmd.h` master), oldest first.
  For B1-B7 they were generated offline from the existing `inbox1.hex`.
- Script fix during the session: the CW windows keep 28 bits (the driver uses `0x6n000000`, the registers read
  `0x0n000000`), and the REGION4/5 range was computed wrongly. Without the fix the inbox/outbox were never dumped.
  Also: `amdgpu_vram` only accepts lengths that are multiples of 4; CW TOP is exclusive (CW4 = exactly 0x4000),
  REGION4/5 TOP is inclusive. The copy in the .md is identical to the script.

## 0. A1 (GOP) vs A2 (amdgpu after modprobe): the key comparison
Full diff: `A1-vs-A2.txt` (59 lines). A1 = what the GOP leaves = what macOS sees.

**VRAM on this APU** is a carve-out of system RAM: `DCN_VM_FB_OFFSET 0x3c0` -> physical `0x3c0000000-0x43fffffff`
(`/proc/iomem`: `3be340000-43fffffff : Reserved`), MC `0xf400000000`. BAR0 shows only the first **256 MB**, so A1 could
not read the GOP inbox (VRAM +0x7fe00000) on the first run. Fixed: `--mmio` now reads above BAR0 with a read-only mmap
of `/dev/mem` (checked against A2: same bytes); A1 was redone and has the inbox and windows.

| | A1: GOP | A2: amdgpu |
|---|---|---|
| DMCUB firmware (SCRATCH1) | **`0x06000940`** (GOP's own) | **`0x06001800`** (linux-firmware, via PSP) |
| DMCUB_CNTL / SEC_CNTL / RBBMIF_SEC_CNTL | `001900c6` / `2000` / `1` | same |
| SCRATCH0 / 7 / 10 / 14 | `2` / `1` / `1` / **`0`** | `3` / `0` / `2` / **`0x80`** |
| SCRATCH4 | `000a0012` | `02310062` |
| CW0 code | VRAM +0x7ffb0000, ..0x2608f | VRAM +0x7e300000 (TMR), ..0x3470f |
| CW1 | VRAM +0x7ffd6100, ..0x10d9f6f | VRAM +0x7e334800, ..0x10cb8ef |
| CW3 / CW4 / CW5 / CW6 | +0x7fe20000 (128K) / +0x7fe40000 / +0x7fe50000 / +0x7fe60000 (64K each) | +0x7fad4800 / +0x7fadf600 (16K) / +0x7fae3600 / +0x7faf3700 |
| CW7 | **off** | +0x7fafe500, 0xf8 (ABM config) |
| REGION4 | `80000000..8000ffff` -> +0x7fe00000 | same |
| REGION5 | **off** | = CW5 (trace) |
| **INBOX1** | **`0x80000000` (REGION4)**, size 0x2000, rptr=wptr `0x240` (9 cmds) | **`0x64000000` (CW4)**, rptr=wptr `0x980` |
| OUTBOX0 / OUTBOX1 | **not set up** (base 0; OUTBOX0_WPTR `0xd20`) | `0xa0000010` / `0x64002000` |
| DMCUB_INTERRUPT_ENABLE | **`0`** | **`0x800`** |
| DMCUB_INTERRUPT_STATUS / EXT_STATUS | `63` / `0` | `60` / `6e01` |
| DMU_CLK_CNTL | `0x70f` | `0x50f` |
| DC_IP_REQUEST_CNTL | `1` | `0` |
| DCCG_GATE_DISABLE_CNTL / CNTL2 | `744e1e5d` / `7f7f3f7f` | `0` / `0` |
| DOMAIN1/2/3/16/17/18_PG | all on (`10000000`) | gated (`80000000`) |
| DCN_VM_AGP_BOT | `0` | `00ffffff` |
| DCN_VM_CONTEXT0 / 15 page table | 0 | base `0x4_3fc00001`, end `0x3ffff` |
| HUBPREQ0 primary surface | `0` (scanout at VRAM 0) | `01800000` |
| DIO_MEM_PWR_CTRL | `0` | `1` |

The amdgpu init commands in A2 match B1 exactly (PANEL_CNTL, ENABLE_DISP_POWER_GATING x5, ABM SET_PWM_FRAC,
QUERY_FEATURE_CAPS, IDLE_OPT 3/1, QUERY_DP_ALT, ABM INIT_CONFIG -> CW7, then idle). A2 trace: codes 1, 17, 33/34,
234-237, 419-421, no 0x16.

**What this means for the kext (macOS sees A1):**
1. The DMCUB running under macOS is the **GOP's firmware 0x06000940**, with its inbox in **REGION4 (0x80000000)**, no
   outboxes, no interrupts, no boot options. Linux replaces it completely: new firmware through the PSP into the TMR,
   all windows redrawn, inbox moved to CW4 at `0x64000000`, outboxes and REGION5 trace set up, boot options 0x80,
   INTERRUPT_ENABLE 0x800.
2. When the kext loads `dcn_3_1_6_dmcub.bin` through the PSP, it must also do the rest of A2: CW3-CW7/REGION5 windows,
   INBOX1 at `0x64000000`-style (CW4) addressing, OUTBOX0/1, SCRATCH14 = 0x80, and then the init commands above,
   before the first VBIOS command. Any part left at the GOP value (for example INBOX1 still at REGION4 or CW7 off while
   ABM INIT_CONFIG points at it) is a candidate for the 0x16 / no-reply behaviour.
3. With the GOP firmware (0x06000940) the Linux-style VBIOS commands are ignored: see 0.1, the GOP uses other sub-types.

### 0.1 What the GOP sent to its DMCUB (A1 inbox1 in REGION4, 9 commands, all consumed)
All are **type 128 (VBIOS)**, but with sub-types that Linux's `dmub_cmd.h` does not define:
```
slot  sub  payload_bytes  payload (LE dwords)           trace between 33 (start, p0=sub) and 34 (end)
0000  12   0              -                             60, 316, 317, 106/107 (p1 0x4b0) x2, 61      init
0040  10   4              00005000                      56 (2, 0x100), 56 (0xa0), 57 x3
0080  14   12             000000ff 00000384             64 (0xff, 0x384), 65 (2)
00c0  10   4              00006000                      56 (8, 0x302), 57
0100  10   4              00006800                      56 (0x80, 0x403), 57
0140  10   4              00007000                      56 (0x200, 0x201), 57
0180  6    8              00000000 00000001             48 (1), 49 (0xf00, 0x870)
01c0  16   8              00004c00 00005000             the whole eDP mode set, see below
0200  6    8              00000000 00000000             48, 49
```
Raw headers: `80 0c 00 00`, `80 0a 00 04`, `80 0e 00 0c`, `80 06 00 08`, `80 10 00 08` (type, sub, flags, payload_bytes).

Inside **sub 16** the GOP firmware does the full eDP bring-up by itself: code 46 `p0 0x04380780` (1080 x 1920),
301 `p0 0x175250`, 50 `p0 2 p1 0x6978` (2 lanes, 270 MHz), 58, then link training (160-175, 192-218, 241-246 with
`242 p0 0x16`, 285-299 with 0x6978 and 0x15e), then 59, 51, 34. One command = what Linux does with
PANEL_CNTL + LVTMA + TRANSMITTER_CONTROL x6.

Trace codes 33/34 mean "VBIOS command start/end, p0 = sub-type" in **both** firmwares (Linux B1: `33 p0=3`,
`33 p0=26`), and 138/139 are inbox reads (p0 = rptr). The GOP trace (CW5, 210 entries) has **no code 22 (0x16)**.
Note: `242` carries `p0 = 0x16` in the GOP trace (Linux: `p0 = 0`); check that the kext's "trace code 0x16" is
really the code field and not p0.

Other GOP windows: **CW3 (128K) starts with a VBIOS image** (`55 AA`, size 0xae00, `MdnGenericVb`,
`ATOMBIOSBK-AMD VER032.020.000.006`, `09/26/22`), not byte-identical to `amdgpu_vbios` (31000 of 0xae00 bytes
differ); the GOP firmware reads its tables from there. The payloads 0x4c00/0x5000/0x6000/0x6800/0x7000 are zero
in that image, so they are not VBIOS offsets (meaning unknown). CW4/CW6 are empty.

**Consequence:** firmware 0x06000940 speaks a GOP-specific VBIOS sub-command set (6/10/12/14/16) and does
whole sequences itself; firmware 0x06001800 (Linux) speaks the `dmub_cmd.h` set (0/1/2/3/15/26...). The kext must
pair the command set with the firmware actually running: Linux commands only after Linux's firmware is loaded
**and** set up as in A2.

## 1. Firmware
- `[drm] Loading DMUB firmware via PSP: version=0x06001800` then `DMUB hardware initialized: version=0x06001800`.
- VRAM `0xF400000000 - 0xF47FFFFFFF` (2048M). PSP TMR at `0xf47e000000` (0xa00000).
- SCRATCH1 = `0x06001800` (fw version), SCRATCH0 = `0x3`.

## 2. DMCUB state set by Linux (same B1..B7; nothing changes between scenarios)
| Register | Value |
|---|---|
| DMCUB_CNTL | `0x001900c6` |
| DMCUB_CNTL2 | `0x00000000` |
| DMCUB_SEC_CNTL | `0x00002000` |
| DMCUB_MEM_CNTL | `0x00000000` |
| SCRATCH14 (boot options) | `0x00000080` |
| SCRATCH4 / 6 / 10 / 12 | changes (`0x0a85011a`, `0x0e850122`) / `0x4b0` / `0x2` / `0x80000000` |
| DMU_CLK_CNTL / DMU_MEM_PWR_CNTL | `0x50f` / `0x420` |
| DMU_INTERRUPT_DEST | `0x04000008` |

Windows (bit 31 of TOP = enable):

| Window | DMCUB address | MC address | Where |
|---|---|---|---|
| CW0 (inst) | `00000000..0003470f` | `0x4_3e30_0000` | carve-out phys, = VRAM +0x7e300000 (PSP TMR) |
| CW1 (stack/data) | `01000000..010cb8ef` | `0x4_3e33_4800` | carve-out phys, = VRAM +0x7e334800 (PSP TMR) |
| CW2 | disabled | 0 | - |
| CW3 (bss/data) | `03000000..0300ae00` | `0xf4_7fad_4800` | VRAM +0x7fad4800 |
| CW4 (mailbox) | `04000000..04004000` | `0xf4_7fad_f600` | VRAM +0x7fadf600 |
| CW5 (trace) | `05000000..05010040` | `0xf4_7fae_3600` | VRAM +0x7fae3600 |
| CW6 (fw state) | `06000000..0600ae00` | `0xf4_7faf_3700` | VRAM +0x7faf3700 |
| CW7 | `07000000..070000f8` | `0xf4_7faf_e500` | VRAM +0x7fafe500 |
| REGION4 | `80000000..8000ffff` | `0xf4_7fe0_0000` | VRAM +0x7fe00000 |
| REGION5 | `a0000000..a001003f` | `0xf4_7fae_3600` | = CW5 |
| REGION6/7 | 0 | 0 | not used |

Mailboxes:
- **INBOX1 base `0x64000000`** (CW4 + 0, uncached alias `0x6n`), size `0x2000`. RPTR = WPTR in every capture.
- OUTBOX1 base `0x64002000` (CW4 + 0x2000), size 0x2000, pointers 0.
- OUTBOX0 base `0xa0000010` (REGION5 + 0x10 = trace buffer), size `0x10030`.
- INBOX0: 0.

VM/SDPIF: FB_LOCATION `0xf400..0xf47f`, FB_OFFSET `0x3c0`, AGP_BOT `0xffffff` / TOP 0 (AGP off),
SDPIF_CFG0 `0x18008007`, CFG2 `0x00d30f00`, PIPE_SEC_LVL `0xffff`, VM_CONTEXT0_CNTL 0, VM_FAULT_STATUS 0.

## 3. Commands (inbox1, 64 bytes each; header: type:8 sub:8 ret_status:1 multi_cmd_pending:1 is_reg_based:1 rsvd:5 payload_bytes:6)

**amdgpu init sequence at boot** (B1, slot 0x0000 onward: the ring had not wrapped yet):
```
0000 PANEL_CNTL 1        0000000050d0000050d000c0050d0c00 04000000 03000000 02000000
0040 VBIOS ENABLE_DISP_POWER_GATING  00 07     \
0080 VBIOS ENABLE_DISP_POWER_GATING  00 00      |  pipes 0..3 (byte0 = pipe, byte1 = action)
00c0 VBIOS ENABLE_DISP_POWER_GATING  01 00      |
0100 VBIOS ENABLE_DISP_POWER_GATING  02 00      |
0140 VBIOS ENABLE_DISP_POWER_GATING  03 00     /
0180 PANEL_CNTL 0        (same, byte 0x14 = 00)
01c0 ABM SET_PWM_FRAC x4 01000000 0101
02c0 QUERY_FEATURE_CAPS  02001000
0300 IDLE_OPT 3          01
0340 IDLE_OPT 1
0380 PANEL_CNTL 1 x2
0400 VBIOS TRANSMITTER_QUERY_DP_ALT  02 01 01   (PHY 2)
0440 VBIOS TRANSMITTER_QUERY_DP_ALT  04 01 01   (PHY 4)
0480 ABM INIT_CONFIG x2  00e5af7ff4000000 f800 0101  -> buffer 0xf4_7faf_e500 = CW7, 0xf8 bytes
```

**eDP enable** (B7 ring, slots 0x0980-0x0bc0: when GNOME came back after B5):
```
PANEL_CNTL 1
VBIOS DIG1_TRANSMITTER_CONTROL 00 01 00 02 7869 0000 01 00 00 f4   PHY 0, action 1 ENABLE, DP, 2 lanes, 0x6978 = 270 MHz (HBR), HPD 1
VBIOS DIG1_TRANSMITTER_CONTROL 00 0b 00 02 7869 0000 01 00 14 f6   x4: action 0x0b SETUP_VSEMPH, lane_set 0x14 (link training)
PANEL_CNTL 1
VBIOS LVTMA_CONTROL 03                                             panel power on
VBIOS DIG1_TRANSMITTER_CONTROL 00 03 00 04 0000 0000 01 00 14 f4   action 3 = LCD_BLON (backlight on)
```
So Linux does run link training on the eDP (VSEMPH x4) through the DMCUB, plus panel power + backlight through
LVTMA/transmitter. Transmitter action numbers follow the ATOM convention (0 disable, 1 enable, 3 BLON, 0x0b VSEMPH).
Idle (B1, B2, B6): only **66 ABM** sub 1 `000001ff` / sub 3 `ff000000 0101`, sub 2 (SET_BACKLIGHT) occasionally, and
**73 CLK_MGR** sub 0 `c1660200 18580200 400d0300 xxxx`.

HDMI plugged (B5), in order:
1. 16 x **type 79 (EDID_CEA)**: the monitor's CEA block in 8-byte chunks (`02 03 27 ...`), sent twice.
2. **128 VBIOS / SET_PIXEL_CLOCK** `2cfd2100 15 1e 03 00 01 02`: 0x0021fd2c x 100 Hz = 222.75 MHz.
3. **128 VBIOS / DIG1_ENCODER_CONTROL** `01 0f 03 04 0357`: DIG 1, action 0x0f, mode 3 = HDMI, 4 lanes, 22275 x 10 kHz.
4. **128 VBIOS / DIG1_TRANSMITTER_CONTROL** `01 01 03 04 0357 0000 02 00 00 f6`: **PHY 1 (B)**, action 1 = enable,
   HDMI, 4 lanes, HPD sel 2, conn obj 0xf6.
5. Back to ABM / CLK_MGR.

HDMI unplugged (B7): **DIG1_TRANSMITTER_CONTROL** `01 00 03 00 ... 02 00 0c f6` (PHY 1 disable), then 3 x
**SET_PIXEL_CLOCK** `00000000 15 00 0f 01 ff` (PLL off).

The sub-type names come from the `dmub_cmd.h` enum (128 = VBIOS: 0 ENCODER, 1 TRANSMITTER, 2 SET_PIXEL_CLOCK);
confirm against the kernel headers.

## 4. Trace
**No trace code 0x16 (22) in any capture.** Entries: B1 80, B2 1616, B3 1632, B4 1648, B5 1885, B6 2606, B7 4062.
Hotplug adds codes 9, 10, 161, 162, 193, 196, 197, 212, 214, 215, 247, 444.

## 5. Console / panel off / panel on (B2-B4)
- B1 -> B2 (GNOME -> fbcon): OTG0_CONTROL `0x00011301` -> `0x00011201`, primary surface `0x0c000000` -> `0x12000000`.
- **B3/B4 changed nothing**: inbox WPTR stayed at 0x17c0, OTG0 did not change. `setterm --blank` did not reach
  DPMS. Replaced by **B9/B10** below.

### B8 -> B9 -> B10: panel off/on through GNOME (D-Bus `org.gnome.Mutter.DisplayConfig.PowerSaveMode` 3 then 0)
| Register | B8 on | B9 off | B10 on |
|---|---|---|---|
| OTG0_OTG_CONTROL | `00011201` | `00001200` | `00011201` |
| DIG0_DIG_BE_CNTL | `00000100` | `00000000` | `00000100` |
| DOMAIN0_PG_STATUS | `10000000` | `80000000` (gated) | `10000000` |
| HUBPREQ0 primary surface | `12000000` | `00000000` | `12000000` |
| DMCUB_CNTL / SCRATCH10 / SCRATCH12 | `001900c6` / 3 / `80000000` | unchanged | unchanged |

Inbox (rptr = wptr every time, no code 0x16). **Panel off** (0x0200-0x0480):
```
PANEL_CNTL 1
VBIOS LVTMA_CONTROL 02                                             backlight off
VBIOS DIG1_TRANSMITTER_CONTROL 00 02 00 04 ... 01 00 14 f4         PHY 0 action 2 = LCD_BLOFF
PANEL_CNTL 1
VBIOS DIG1_TRANSMITTER_CONTROL 00 00 00 00 ... 01 00 14 f4         PHY 0 action 0 = DISABLE
PANEL_CNTL 1
VBIOS LVTMA_CONTROL 0d                                             panel power off
VBIOS DIG1_TRANSMITTER_CONTROL 00 0d 02 04 ... 01 00 14 f6         action 0x0d = POWER_OFF
CLK_MGR NOTIFY_CLOCKS x2 (lower clocks: c8000000)
```
**Panel on** (0x04c0-0x0ac0):
```
CLK_MGR NOTIFY_CLOCKS
PANEL_CNTL 1
VBIOS LVTMA_CONTROL 0c                                             panel power on
VBIOS DIG1_TRANSMITTER_CONTROL 00 0c 02 04 ... 01 00 14 f6         action 0x0c = POWER_ON
CLK_MGR NOTIFY_CLOCKS
VBIOS DIG1_TRANSMITTER_CONTROL 00 01 00 02 7869 ... 01 00 00 f4    PHY 0 ENABLE, DP, 2 lanes, 270 MHz
VBIOS DIG1_TRANSMITTER_CONTROL 00 0b 00 02 7869 ... 01 00 14 f6    x4 SETUP_VSEMPH (link training)
PANEL_CNTL 1
VBIOS LVTMA_CONTROL 03                                             backlight on
VBIOS DIG1_TRANSMITTER_CONTROL 00 03 00 04 ... 01 00 14 f4         action 3 = LCD_BLON
CLK_MGR NOTIFY_CLOCKS (a0860100), ABM SET_PIPE/SET_BACKLIGHT x2, then back to idle (ABM SET_PIPE/SET_LEVEL)
```
No ENABLE_DISP_POWER_GATING on panel on: DOMAIN0 is un-gated without a DMUB command (at boot it is done through
DMUB). Note: debugfs `amdgpu_dm_dmub_tracebuffer` stops at 4096 entries (full); `win_CW5_trace.bin` is the raw copy.

## 6. HDMI (B5-B7)
| | B4 | B5 plugged | B6 desktop | B7 unplugged |
|---|---|---|---|---|
| HPD1_INT_STATUS | 0 | `2801f012` | `2801f012` | `280ff000` |
| DIG1_DIG_BE_CNTL | `00010000` | `10030200` | `10030200` | `10030000` |
| DOMAIN1_PG_STATUS | `80000000` (gated) | `10000000` (on) | `10000000` | `80000000` |

HDMI uses **DIG1 + PHY B**, through VBIOS commands to the DMCUB, the same path as the kext.

## 7. Power gating
DOMAIN0 = `0x10000000` (on) all the time; DOMAIN1 on only while HDMI is active; DOMAIN2/3/16/17/18 = `0x80000000`.

## 8. Preconditions that may matter for the kext (to confirm with A1 vs A2)
- INBOX1/OUTBOX1 are written as `0x64000000` / `0x64002000` (the `0x6` alias of CW4), not `0x04000000`.
- CW0/CW1 (firmware code) are addressed by **physical address** in the VRAM carve-out (`0x4_3e30_0000` = 0x3c0000000 +
  0x7e300000), inside the **PSP TMR** (`0xf47e000000`, 0xa00000): the PSP placed them. CW3-CW7 use MC addresses (0xf4...).
- SCRATCH14 boot options `0x80`, CNTL `0x001900c6`, SEC_CNTL `0x2000`.
- Right after the firmware starts, Linux sends PANEL_CNTL, ENABLE_DISP_POWER_GATING for pipes 0-3, QUERY_FEATURE_CAPS,
  IDLE_OPT, then ABM INIT_CONFIG pointing at CW7. Check whether the kext sends something like this before its first
  VBIOS command.
- Linux's command format = the kext's (VBIOS 128/0,1,2). Since Linux gets no code 0x16 with the same firmware
  0x06001800, the difference has to be in the setup (windows/boot options/firmware load), not in the commands.

## Not captured
- (A1/A2 were captured afterwards: section 0.)
- (fixed: fw_state via `win_CW6_fw_state.bin`, trace mask, DPMS through GNOME B9/B10.)
