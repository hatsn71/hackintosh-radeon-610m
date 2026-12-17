#!/usr/bin/env python3
"""Read-only capture of the DCN 3.1.6 / DMCUB state of the Radeon 610M for the macOS port.

  sudo python3 dmcub_capture.py LABEL [--mmio] [--full]

--full also reads every DCN register listed in dcn316_regs_full.txt (next to this script) into regs_full.txt,
with a header (counts, per-block table) and a note on every ffffffff / unreadable / shared-dword line.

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

# Why these registers read ffffffff (checked 2026-12-17 against dcn_3_1_6_sh_mask.h and the Linux DC sources).
ALL_ONES = [
    (r"CRC_SIG_.*_MASK$|^DWB_CRC_MASK_", "CRC mask, reset default (every bit of the pixel compared)"),
    (r"^DCHUBBUB_ARB_SAT_LEVEL$", "reset default; dcn31_hubbub.c leaves it unprogrammed (write commented out), "
                                  "so the arbiter rate limit is effectively off"),
    (r"_DP_MSO_CNTL1$", "MSO secondary-packet enables, reset default; ignored since DP_MSO_CNTL.NUM_OF_SSTLINK=0 "
                        "(MSO off); Linux never writes it"),
    (r"_DP_DPHY_CRC_RESULT$", "no PHY CRC running (DP_DPHY_CRC_EN=0): not a real CRC, ignore"),
]
# HD-audio alias registers (HDA 0x2030 WALCLKA, 0x2084+ SDnLPIBA): ffffffff in the GPU BAR with the HDA fn in D3cold
# and in D0 alike. Test 2026-12-17 (snd_hda_intel unbound, 04:00.1 BAR0 read): in the HDA's own BAR the aliases work
# (0x2030 tracks the running wall clock at 0x30), so it is only the GPU BAR that does not decode them. The AZ*_1
# window in the GPU BAR is no live copy of the HDA (CORB pointers 000e000e there, 0 in the GPU BAR). GCAP 01004001
# = HDA 1.0, 4 output / 0 input streams: AZSTREAM4..7 do not exist. Linux DC never uses AZCONTROLLER/AZSTREAM.
HDA_OSS = 4
ALIAS = re.compile(r"^AZ.*_ALIAS$")

def full_dump(src, mmio):
    """regs_full.txt: 'addr name value [note]'. value '--------' = not readable. Notes explain every ffffffff."""
    gpu = gpu_pci()
    bar5 = os.path.getsize(gpu + "/resource5") // 4 if gpu else None   # dwords reachable by direct MMIO
    audio = None
    if gpu:   # the GPU's own HD audio function: same slot, ATI vendor, class 0x0403 (not the Ryzen HDA on .6)
        for d in sorted(glob.glob(gpu[:-1] + "*")):
            try:
                if open(d + "/vendor").read().strip() == "0x1002" and open(d + "/class").read().startswith("0x0403"):
                    audio = "%s %s" % (os.path.basename(d), open(d + "/power_state").read().strip())
                    break
            except OSError:
                pass
    lst = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dcn316_regs_full.txt")
    cache, first, rows = {}, {}, []
    for l in open(lst):
        if not l.strip() or l.startswith("#"):
            continue
        a, n = l.split()
        a = int(a, 16)
        notes = []
        if bar5 is not None and a >= bar5:
            # Past BAR5. Debugfs would answer through the PCIE index/data path, which is not this register: drop it.
            v = None
            notes.append("outside-BAR5" + (": HD audio controller, PCI %s; real copy at its BAR0+%04x" % (
                audio, (a - 0x4c0000) * 4) if audio and n.startswith("AZCONTROLLER0") else ""))
        else:
            if a not in cache:
                cache[a] = src.reg(a)
            v = cache[a]
            if v == 0xFFFFFFFF and ALIAS.match(n):
                notes.append("unmapped-alias")    # target filled in below
            elif v == 0xFFFFFFFF:
                why = next((t for p, t in ALL_ONES if re.search(p, n)), "meaning not checked")
                notes.append("all-ones-real: " + why)
            elif v is None:
                notes.append("read-error")
        if a in first:
            notes.append("same-dword-as " + first[a])
        else:
            first[a] = n
        rows.append((a, n, v, notes))

    # point each unmapped alias at the register it mirrors (AZCONTROLLER1 has no plain WALL_CLOCK_COUNTER: use 0's)
    byname = {n: (a, v) for a, n, v, notes in rows}
    for a, n, v, notes in rows:
        if "unmapped-alias" in notes:
            t = n[:-len("_ALIAS")]
            t = t if t in byname else t.replace("AZCONTROLLER1", "AZCONTROLLER0")
            ta, tv = byname.get(t, (None, None))
            notes[notes.index("unmapped-alias")] = "unmapped-alias of %s" % (
                "%s @%05x = %s" % (t, ta, "--------" if tv is None else "%08x" % tv) if ta is not None else "?") + \
                " (address not decoded in the GPU BAR; works in the HDA's own BAR; audio only, ignore)" + \
                (" [stream does not exist: GCAP has %d output streams]" % HDA_OSS
                 if re.match(r"AZSTREAM(\d)_", n) and int(re.match(r"AZSTREAM(\d)_", n).group(1)) >= HDA_OSS else "")

    kind = lambda r: ("unreadable" if r[2] is None else "zero" if r[2] == 0 else
                      "unmapped" if any(x.startswith("unmapped-alias") for x in r[3]) else
                      "all-ones" if r[2] == 0xFFFFFFFF else "nonzero")
    uniq = [r for r in rows if r[1] == first[r[0]]]
    cols = ("zero", "all-ones", "unmapped", "unreadable")
    blocks = {}
    for r in uniq:
        b = blocks.setdefault(r[1].split("_")[0], dict.fromkeys(("dwords",) + cols, 0))
        b["dwords"] += 1
        if kind(r) in b:
            b[kind(r)] += 1
    cnt = lambda k: sum(1 for r in uniq if kind(r) == k)
    hdr = ["# regs_full.txt  mode %s  BAR5 %s dwords  audio fn %s\n" % ("mmio" if mmio else "debugfs",
           "%#x" % bar5 if bar5 else "?", audio or "-"),
           "# %d names, %d distinct dwords: %d nonzero, %d zero, %d all-ones (real value), %d unmapped alias, "
           "%d not readable\n" % ((len(rows), len(uniq)) + tuple(cnt(k) for k in ("nonzero",) + cols)),
           "# notes: all-ones-real = ffffffff read straight from MMIO (checked against BAR5 on 2026-12-17), not a failure\n",
           "#        outside-BAR5  = beyond the GPU MMIO BAR, shown as --------; the AZ* ones are the HDA controller\n",
           "#                        (BASE_IDX 3), unreachable through BAR5 in any power state. Same registers sit in\n",
           "#                        the HDA fn's BAR0 at (addr-0x4c0000)*4 (verified with snd_hda_intel unbound;\n",
           "#                        values in az_hda_test.txt). Audio only, not needed for display\n",
           "#        unmapped-alias = HDA alias address the GPU BAR does not decode (reads ffffffff); points at the\n",
           "#                        register it mirrors\n",
           "#        same-dword-as = several fields/registers share this dword; read once\n",
           "# per block (distinct dwords): block dwords zero all-ones unmapped unreadable\n"]
    hdr += ["#   %-14s %5d %5d %5d %5d %5d\n" % ((k, b["dwords"]) + tuple(b[c] for c in cols))
            for k, b in sorted(blocks.items())]
    body = ["%05x %-56s %s%s\n" % (a, n, "--------" if v is None else "%08x" % v,
            "  # " + "; ".join(notes) if notes else "") for a, n, v, notes in rows]
    return "".join(hdr + body)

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
    if "--full" in sys.argv:
        w("regs_full.txt", full_dump(src, mmio))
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
