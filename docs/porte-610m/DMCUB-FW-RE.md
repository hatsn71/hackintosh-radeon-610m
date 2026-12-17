# DMCUB firmware 0x06001800 (dcn_3_1_6_dmcub.bin): reverse-engineering notes

Purpose: find out why, on macOS, the Linux DMCUB firmware refuses inbox commands (trace `0x16`), logs `0x99`,
or hangs, while the same firmware runs the same commands on Linux. Notes from 2026-12-17; tools in
`docs/porte-610m/tools/dmcub-re/` (Python, Capstone 6 with Xtensa: `pip install --pre "capstone>=6.0.0a1"` in a
venv; run them with `-I`).

## Image and tools

- `load.py BIN OUT`: the firmware file has the AMD common header (`ucode_size` at +20, `ucode_array_offset` at
  +24 = 0x100). The ucode is 0x34910 bytes: a 0x100-byte PSP header (`$PS1` at +0x10), the code, a 0x100-byte
  footer. The code (0x34710 bytes) is what CW0 maps: **DMCUB address `0x60000000` = file offset `0x200`**.
- Xtensa with windowed ABI. `CALL8 . +off` targets `(PC & ~3) + off` (986 of 993 land on an `ENTRY`).
- `funcs2.py`: every 4-byte aligned `ENTRY a1, ...` (`0x36`, low nibble of the next byte 1) starts a function;
  941 functions, 31641 instructions. `funcs.py` (call-graph only) finds 415.
- `show.py PKL BIN ADDR...` prints a function with call targets and `L32R` literal values; `find.py PKL BIN V...`
  finds `MOVI` of given constants and the next call.
- Linear disassembly drifts where data sits between functions (`ill`, `break.n`, float ops): read only up to the
  first `RETW` you trust.

## Global state

- The literal at `0x60007dc0` holds `0x66000300`: the firmware's global state is at **CW6 + 0x300** (the
  "fw state" window, DMCUB `0x66000000`; Linux's `win_CW6_fw_state.bin` shows it). Literal `0x60007dbc` points at
  the trace control block.
- Trace function **`0x60008d0c(category, code, p0, p1)`** (callers pass a10..a13): logs only when bit `category`
  of the mask at `state + 0x170` is set; index at `state + 0x16c` (12 bits), format mode at `state + 0x174`
  (0 = `{code, tick, p0, p1}`, 1-3 other formats); entry at `trace_base + 0x10 + 16 * index`.
- 173 direct callers, codes as immediates. Codes found: 33/34 (VBIOS command start/end, in `0x60015878`),
  `0x99` (below), category 22 with codes `0x17d`-`0x17f` (queue full / overrun checks in `0x600095a8`,
  `0x600095f0`, `0x60020d14`). Codes 1, 17, 234-237 (start-up) are not among the decoded call sites yet: they
  sit in code the function scan does not reach (reset/init path, or `CALL0` code).

## Code `0x99` (p1 `0x58`)

`0x600201b8`, called from the main idle loop:

```
a11 = *(0x60007dc0)                ; state = 0x66000300
a12 = *(state + 0x1e84)
if (a12 != 1) { trace(0, 0x99, a12, 0x58); return; }
... (otherwise works on state + 0x1e08 .. + 0x1f00 and logs 0x9b)
```

`state + 0x1e08 .. + 0x1f00` is 0xf8 bytes, the size of CW7 (ABM's config, which Linux hands over with ABM
INIT_CONFIG; the kext never does). Linux's fw state has `CW6 + 0x2184` (= state + 0x1e84) = 1. So `0x99` most
likely means "ABM/backlight config not loaded" and is benign; p0 is the field's value (0 or 5 seen).

## Main idle loop (`0x60032f04`, not a direct call target)

Reads a count at `state + 0x14` (`0x66000314`) and, for each queue, compares two 32-bit values (read pointer /
write pointer) at `CW6 + 0x11c + 0x200 + 12*i` and `-4`; when all are equal (nothing to do) it calls the `0x99`
check, then `WAITI 0` (sleeps until an interrupt), then `0x60020330`, and loops. So the firmware only wakes
up for work on an interrupt.

## VBIOS commands

- `0x6001595c`: dispatch on the command's byte 1 (sub-type), jump table for sub-types < 0x1b.
- `0x60015878`: handler with the 33/34 traces; sub-types 0, 1, 0xb handled, anything else logs category 2,
  code 0x23, p1 0x12.

## Decoder pitfalls (fixed in `lin.py` / `funcs4.py`)

- Capstone 6 decodes many `MOVI.N` (op0 `0xC`, bit 7 clear) as other things (`break.n`, ...): re-decode every
  2-byte instruction (`fixmovi.py`, built into `lin.py` and `funcs4.py`). Without it trace codes are missed.
- Capstone does not know the **cache instructions** (op0 `2`, r `7`: t = 4 `DHWB`, 5 `DHWBI`, 6 `DHI`, 7 `DII`,
  ...) and stops at them, so function bodies were cut short. `funcs4.py` decodes them as 3-byte ops: 34 `DHWBI`,
  8 `DHI`, 3 `DHWB`. **The DMCUB has a data cache**, maintained in software.
- `0x60008ca4(addr, size)` = `dcache_writeback_invalidate`, 64-byte lines.

## Register access

Through a pointer table at `0x600047c0` (literal `0x60007dd0`): each entry is a DCN register at DMCUB address
**`0x5ffc0000 + reg * 4`** (reg = the absolute dword index of `dcn_3_1_6_offset.h`). Inbox 1: `+0x40` SIZE
(`0x3695`), `+0x44` WPTR, `+0x48` RPTR, `+0x4c` BASE (`0x3694`); `+0xb8` the DMCUB timer (trace ticks). The main
init (`0x60032fbc`, trace codes 1 and 17) reads INBOX1_BASE/SIZE into the ring struct.

## Inbox

- Interrupt `0x6002102c` -> `0x6000967c`: reads INBOX1_WPTR, stores it in the ring struct (trace control block
  `*(0x60007dbc) + 0xc`: base, rptr, wptr, end), trace(13, `0x8b`, wptr).
- **Processor `0x600096c0`**: for each 64-byte command at `base + rptr` (up to 10 when multi_cmd_pending):
  `DHI` (invalidate, no writeback) on the command's line, read it, trace(.., `0x8c`, type, rptr); if
  `state + 4` is non-zero only VBIOS sub-type `0x19` is handled and everything else is dropped silently; else
  types `< 0x81` go through a jump table at `0x60001010`, and a type without a handler (or `>= 0x81`) gives
  **`trace(0, 0x16, type, sub_type)`**; then `0x60009648` advances RPTR by `0x40` and writes INBOX1_RPTR.
- **So `0x16` = "no handler for this command type", p0 = type, p1 = sub-type.** On macOS every `0x16` had p0 0
  and p1 0: the firmware read **type 0 (all zeros)** where the kext had written the command. It invalidates the
  line first, so this is what memory holds from the DMCUB's side, not a stale line of its own.
- Fits all runs: data in memory before the firmware starts (VBIOS in CW3, the REGION4 copy, preloaded
  commands) is read correctly; commands written after it started read as zeros; the firmware's own writes
  (replies, trace, fw state) mostly do not show up for the CPU. Linux's windows sit at VRAM +`0x7fad4800`..
  (top of the carve-out), the kext's at +`0xc00000`..; the GOP's REGION4 at +`0x7fe00000` works.

## Open

- Why the DMCUB and the CPU do not see the same memory at VRAM +`0xc10000` after the firmware starts (address
  translation, a buffer in the memory path, or CPU-side caching of the carve-out). Test: inbox/windows near the
  top of the carve-out (below the TMR at +`0x7f400000`), or a delay between writing a command and moving WPTR.

