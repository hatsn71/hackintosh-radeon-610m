# C5-modprobe-trace: amdgpu's register writes while it loads (Linux, ftrace)

- Taken 2026-12-17 22:04, Fedora 45, kernel 7.2.11-300.fc45.x86_64.
- Cmdline: `... ro rhgb quiet amd_iommu=off modprobe.blacklist=amdgpu 3`. This was a text console with no GNOME
  and amdgpu not yet loaded. GRUB is unchanged.
- The trace was armed as in CHECK-MMHUB.md step 3: `set_event` accepted both `:mod:` lines
  (`amdgpu:amdgpu_device_wreg` and `amdgpu_dm:amdgpu_dc_wreg`). Then one `modprobe amdgpu`, `sleep 15`, and
  tracing was stopped. No HDMI was plugged in; only eDP was active.
- **DMUB came up:** `[47.845541] DMUB hardware initialized: version=0x06001800` (dmesg.txt).

## Files

- `trace.txt`: the raw trace, 2.1 MB, 21451/21451 entries. None were lost because the buffer was big enough.
  It holds 12647 `amdgpu_device_wreg` and 8804 `amdgpu_dc_wreg` events. DC writes show up twice, as
  dc_wreg and as device_wreg.
- `writes_named.txt`: every device_wreg in order, with the register name from mmhub230_regs_full.txt or
  dcn316_regs_full.txt (`?` = in neither list, e.g. MP0/MP1/NBIO/GC).
- `dmesg.txt`, `set_event.txt`, `cmdline.txt`.

## Order (timestamps in seconds)

| t | what |
|---|---|
| 47.5817 | first write (modprobe starts) |
| 47.6784-47.6814 | **MMHUB setup** (gmc hw_init), followed by ~35 ENG17 TLB invalidations |
| 47.6794 | dmesg: `Loading DMUB firmware via PSP` |
| 47.7042 | dmesg: PSP TMR reserved at 0xf47e000000 (0xa00000) |
| 47.8433 | dmesg: SMU initialized |
| 47.8444 | **first DMCUB write** (dmub_srv hw_init) |
| 47.8455 | first inbox command (INBOX1_WPTR 0 -> 0x40), DMUB initialized at 47.845541 |
| 47.9635 | MMVM_CONTEXT0..15_CNTL rewritten, MM_ATC_L2_CGTT_CLK_CTRL = 0x80 |
| 62.98 | last write in the trace |

## MMHUB: what amdgpu writes (212 writes to 144 registers)

In this order, at 47.678362:
1. CONTEXT0 page table: BASE = 00000004_3fc00001, START = 0, END = 0003ffff.
2. AGP BASE/BOT/TOP = 0 / 00ffffff / 0, SYSTEM_APERTURE LOW/HIGH = 003d0000 / 003d1fff,
   APERTURE_DEFAULT = 003c07ef / 0.
3. L2_PROTECTION_FAULT_DEFAULT_ADDR = 00067aae / 0. This is the dummy page and differs per boot
   (C4 read 00009dc1). Then PROTECTION_FAULT_CNTL2 = 000e0000.
4. MX_L1_TLB_CNTL = 00001d59.
5. L2_CNTL = 00080e01, L2_CNTL2 = 00000003 (invalidate), CNTL3 = 80130009, CNTL4 = 1, CNTL5 = 00003fe0.
6. CONTEXT0_CNTL = 007ffe01. Then IDENTITY_APERTURE LOW = 0000000f_ffffffff, HIGH = 0, PHYS_OFFSET = 0.
7. CONTEXT1..15: CNTL = 007ffe07, PAGE_TABLE START = 0, END = 0000000f_ffffffff.
8. INVALIDATE_ENG0..17_ADDR_RANGE = 0000001f_ffffffff.
9. L2_PROTECTION_FAULT_CNTL = 3ffffffc.
10. Repeated ENG17 invalidations: REQ = 00f80001, then SEM = 0.

**amdgpu never writes these:** MMMC_VM_FB_LOCATION_BASE/TOP, MMMC_VM_FB_OFFSET, MMVM_IOMMU_CONTROL_REGISTER
and MMVM_PCIE_ATS_CNTL. FB location and offset therefore come from firmware (SBIOS/PSP) before the driver
loads. The two IOMMU/ATS registers are not touched by amdgpu with the IOMMU off.

## DMCUB: what amdgpu writes before the first command (47.844411 - 47.844452, 46 writes)

The firmware is loaded **by the PSP**. amdgpu never writes CW0/CW1/CW2 (instruction/data windows) or any
reset/SEC_CNTL register. Its only writes are:

```
INBOX1/OUTBOX1/OUTBOX0 RPTR+WPTR = 0, SCRATCH0 = 0, GPINT_DATAIN1 = 0      (twice)
CW3 OFFSET 000000f4_7fad4800  BASE 63000000  TOP 8300ae00
CW4 OFFSET 000000f4_7fadf600  BASE 64000000  TOP 84004000
CW5 OFFSET 000000f4_7fae3600  BASE 65000000  TOP 85010040
REGION5 OFFSET 000000f4_7fae3600  TOP 8001003f
CW6 OFFSET 000000f4_7faf3700  BASE 66000000  TOP 8600ae00
OUTBOX0 BASE a0000010 SIZE 00010030
INBOX1  BASE 64000000 SIZE 00002000
OUTBOX1 BASE 64002000 SIZE 00002000
SCRATCH14 = 00000080 (x2), SCRATCH15 = 0
DMCUB_CNTL = 000900c6      (C4 later reads 001900c6)
DMCUB_CNTL2 = 0
```

Then, 1.1 ms later, inbox commands begin (INBOX1_WPTR in steps of 0x40). A GPINT is sent at 47.983142
(DATAIN1 = 10080001). The full sequence is in `writes_named.txt`.

## Anything unusual

Nothing went wrong. Afterwards the system was rebooted normally (amdgpu stayed loaded until the reboot).
