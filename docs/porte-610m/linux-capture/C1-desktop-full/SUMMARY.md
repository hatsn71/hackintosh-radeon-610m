# C1-desktop-full: full DCN 3.1.6 register dump (Radeon 610M, Linux)

2026-12-17, Fedora 45 (kernel 7.2.11), GNOME desktop, amdgpu loaded, debugfs mode, eDP only (no HDMI plugged).
DMCUB firmware 0x06001800 (Linux). Command:

```
sudo python3 dmcub_capture.py C1-desktop-full --full
```

The script and `dcn316_regs_full.txt` came from the EFI (`rmb-capture/`). The original script is kept there as
`dmcub_capture.py.orig`. The `--full` output was extended on the Linux side (see "Script changes").

## Result in one line

All 6443 listed registers were read. Every `ffffffff` and every unreadable register is explained, and **none of
them points to a problem or matters for the display port**.

| Kind (distinct dwords) | Count | Meaning |
|---|---|---|
| nonzero | ~1320 | normal values |
| zero | ~5030 | normal values (unused pipes/blocks are mostly zero) |
| all-ones (real value) | 21 | real register values, reset defaults (table below) |
| unmapped alias | 9 | HD-audio alias addresses the GPU BAR does not decode |
| not readable | 24 | `AZCONTROLLER0_*`, outside the GPU BAR (HD-audio controller) |

6443 names map onto 6406 distinct dwords: 37 names share a dword with another one (`same-dword-as`), and each
dword is read once. The nonzero and zero counts move by a few between runs: live counters.

## The 21 real all-ones registers

Checked by reading the same addresses straight from BAR5 (`/sys/.../0000:04:00.0/resource5`, read-only): the
values are identical to debugfs, so they are real values and not read failures. Meaning checked against
`dcn_3_1_6_sh_mask.h` and the Linux DC sources (upstream master):

| Register | Count | Meaning |
|---|---|---|
| `OTG0..3_OTG_CRC_SIG_RED_GREEN_MASK` / `_BLUE_CONTROL_MASK`, `DWB_CRC_MASK_R_G` / `_B_A` | 10 | CRC masks. Reset default is all bits, so every bit of the pixel goes into the CRC. |
| `DCHUBBUB_ARB_SAT_LEVEL` | 1 | Reset default. `dcn31_hubbub.c` has the write commented out (TODO: "set maximum value to turn it off"), so the DCHub arbiter rate limit is effectively off. |
| `DP0..4_DP_MSO_CNTL1` | 5 | MSO secondary-packet enables, reset default. Ignored because `DP_MSO_CNTL.NUM_OF_SSTLINK = 0` (MSO off; `DP_MSO_CNTL` reads `fffffff0`). Same on all 5 DIGs, and Linux never writes it. |
| `DP0..4_DP_DPHY_CRC_RESULT` | 5 | `DP_DPHY_CRC_EN = 0`: no PHY CRC is running, so the value is not a CRC. |

**For the macOS kext:** none of these need programming. Leave them at their defaults, as Linux does.

## The 24 unreadable and 9 unmapped audio registers

Tested on 2026-12-17. Full data is in `az_hda_test.txt`.

- **Method.** `04:00.1` (GPU HDMI audio, `1002:1640`) was forced to D0, `snd_hda_intel` was unbound for about 1 s,
  and its BAR0 (`0xc04c8000`, 16 KB) was mmapped read-only. The driver was then bound again and
  `power/control` restored to `auto`. `/dev/mem` cannot be used, because `CONFIG_IO_STRICT_DEVMEM=y` blocks a region
  a driver holds.
- **24 `AZCONTROLLER0_*` (DCN `0x4c0000+`, BASE_IDX 3).** These are the HD-audio controller's own registers, found
  in its BAR0 at `(addr - 0x4c0000) * 4`. All values are sane:
  - `GCAP 01004001`: HDA 1.0, 4 output streams, 0 input streams, 64-bit OK.
  - `GCTL = 1`: the controller is running.
  - The wall clock is ticking.

  The GPU BAR5 (`0x20000` dwords) cannot reach them in any power state, which is expected.
- **9 `*_ALIAS` (GPU dwords `0x80c`, `0x821..0x859`).** In the HDA's own BAR the aliases work: `0x2030` tracks the
  wall clock at `0x30`, for example `01f935f0` / `01f93668`. Only the GPU BAR does not decode these addresses, so it
  returns `ffffffff`. This holds with the HDA in D3cold and in D0.
- **`AZSTREAM4..7` do not exist**, since GCAP reports 4 output streams. The values 2 and 0x800 at GPU dwords
  `0x51`/`0x59` do not come from audio.
- **The `AZ*_1` window in the GPU BAR is not a live copy of the HDA.** The CORB pointers read `000e000e` in the HDA
  but `0` in the GPU BAR, and this window stays 0 with the HDA awake as well.
- **Linux DC never touches `AZCONTROLLER*` / `AZSTREAM*`.** HDMI audio goes through the `AZF0` endpoint
  index/data ports (`dce_audio.c`). This is audio only and **not needed for the display port**.

**Side effects of the test:**
- During the rebind, dmesg printed `GPU sound probed, but not operational` once. In the HDA source this message
  comes from a failed first probe attempt. The driver then bound normally: card 0, codec `ATI R6xx HDMI` and HDMI
  0/1 PCMs are back. The message does not appear at boot, and a reboot clears it.
- One GPU BAR5 dword outside the list (`0xc`) was read once during the test. It was a read only, and dmesg showed
  no error.

## Script changes (`dmcub_capture.py`, `--full` only)

The first three columns of `regs_full.txt` are unchanged (`addr name value`), so existing parsers keep working.

- **Header:**
  - mode, BAR5 size, and the HD-audio function with its power state
  - counts per kind
  - a legend for the notes
  - a per-block table: `dwords zero all-ones unmapped unreadable`
- **A note on every line that needs one:**
  - `all-ones-real: <meaning>`: from the `ALL_ONES` table in the script. A new unexplained case shows
    `meaning not checked`, so it is easy to grep.
  - `unmapped-alias of <register> @<addr> = <value>`: names the register the alias mirrors. Streams 4..7 are also
    marked as not existing.
  - `outside-BAR5`: shown as `--------`. Debugfs would return a PCIE-indirect read that is not this register. AZ
    entries name the HDA BAR0 offset.
  - `same-dword-as <first name>`
- **Fixes:**
  - The audio function is picked by vendor `0x1002`, so the CPU's Ryzen HDA at `04:00.6` is no longer picked.
  - Each dword is read once.

## Open / not done

- `dcn316_regs_full.txt` says in its header that AZALIA was left out, but it still lists `AZCONTROLLER*` /
  `AZSTREAM*`. This is harmless.
- `dbg_amdgpu_dm_dmub_fw_state.txt` gives `EPERM`, as in all earlier captures. The raw copy is
  `win_CW6_fw_state.bin`.
- HDMI audio output was not tested after the rebind, because no HDMI sink was connected.
