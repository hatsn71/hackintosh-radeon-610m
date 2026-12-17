# C4-noiommu-mmhub: MMHUB 2.3 + full DCN capture, IOMMU off (Linux)

- Taken 2026-12-17 22:00, Fedora 45, kernel 7.2.11-300.fc45.x86_64, installed system (not a live USB).
- Cmdline: `... ro rhgb quiet amd_iommu=off` (one boot only, GRUB unchanged).
- State: GNOME desktop up, eDP-1 on, **HDMI unplugged** (HDMI-A-1 disconnected), amdgpu loaded.
  dmesg: `DMUB hardware initialized: version=0x06001800`. There were no VM faults or GMC errors in dmesg.
- Commands run, as CHECK-MMHUB.md step 2 gives them:
  `reg_capture.py mmhub230_regs_full.txt C4-noiommu-mmhub` and then `dmcub_capture.py C4-noiommu-mmhub --full`.

## MMHUB (regs_mmhub230_regs_full.txt)

- All 1154 registers were read. None failed. 598 read as zero and 170 as ffffffff.
- **Baseline, IOMMU on**: one boot earlier (IOMMU on, HDMI plugged in) the same capture was taken as
  `C4pre-iommu-mmhub/`. Only **2 of the 1154** registers differ from C4:

  | reg | addr | IOMMU on | IOMMU off (C4) |
  |---|---|---|---|
  | MMVM_IOMMU_CONTROL_REGISTER | 1a885 | 00000001 | 00000000 |
  | MMVM_PCIE_ATS_CNTL          | 1a887 | 80000000 | 00000000 (ATS off) |

  Everything else in MMHUB matches across the two boots: FB/AGP/system aperture, page tables and L2/L1 TLB
  setup. This includes both HDMI plugged and unplugged, so MMHUB does not depend on display state.
- Key values (C4):

  ```
  MMMC_VM_FB_LOCATION_BASE/TOP          0000f400 / 0000f47f
  MMMC_VM_FB_OFFSET                     000003c0
  MMMC_VM_AGP_TOP/BOT/BASE              00000000 / 00ffffff / 00000000   (AGP aperture disabled)
  MMMC_VM_SYSTEM_APERTURE_LOW/HIGH      003d0000 / 003d1fff
  MMMC_VM_SYSTEM_APERTURE_DEFAULT_LSB   003c07ef
  MMMC_VM_MX_L1_TLB_CNTL                00001d59
  MMVM_L2_CNTL / CNTL3 / CNTL4 / CNTL5  00080e01 / 80130009 / 00000001 / 00003fe0
  MMVM_L2_PROTECTION_FAULT_CNTL / CNTL2 3ffffffc / 000e0000
  MMVM_L2_PROTECTION_FAULT_STATUS       00000000   (no fault latched)
  MMVM_L2_PROTECTION_FAULT_DEFAULT_ADDR 00009dc1 (LO32)
  MMVM_CONTEXT0_CNTL / CONTEXT1_CNTL    007ffe01 / 007ffe07
  MMVM_CONTEXT0_PAGE_TABLE_BASE         00000004_3fc00001
  MMVM_CONTEXT0_PAGE_TABLE_START/END    00000000_00000000 / 00000000_0003ffff
  MMVM_INVALIDATE_ENG17_SEM/REQ/ACK     00000001 / 02f80000 / 00010000
  ```

## DCN (regs_full.txt etc., same boot)

- The DMUB is working: DMCUB_INBOX1_RPTR = WPTR = 0x0f80, so every inbox command has been consumed.
  DMCUB_SCRATCH0 = 3 and DMCUB_CNTL = 001900c6.
- Compared with C3 (also IOMMU off, but with HDMI active) about 337 values differ. Nearly all of them are in
  pipe 1 / the HDMI path (HUBPREQ1, MPCC, DCHUBBUB, OTG1, CM1, DIG1, DSCL1, HUBP1, ...), which is expected
  with HDMI unplugged.
- `dbg_amdgpu_dm_dmub_fw_state.txt` returned `Operation not permitted` again, the same as in C1-C3.

## Anything unusual

- Nothing. No faults latched in MMHUB and no errors in dmesg.
- C5 (ftrace of amdgpu's register writes while it loads) has **not** been done yet. It needs a separate
  text-console boot.
