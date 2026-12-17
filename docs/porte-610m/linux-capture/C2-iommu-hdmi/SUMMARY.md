# C2-iommu-hdmi: reference with the IOMMU ON, HDMI plugged in

Captured 2026-12-17 20:23 on Linux (Fedora 45, normal boot), following step 5 of `CHECK-IOMMU-OFF.md`.
The main test (C3, `amd_iommu=off`) has **not** been run yet: it needs a reboot with a GRUB edit.

## Boot
- Kernel `7.2.11-300.fc45.x86_64`
- cmdline: `root=UUID=... ro rhgb quiet` (no `amd_iommu=off`, IOMMU on)

## dmesg
- IOMMU: `iommu: Default domain type: Translated`, devices added to iommu groups 0..9+ (IOMMU active)
- `[drm] Loading DMUB firmware via PSP: version=0x06001800`
- `[drm] DMUB hardware initialized: version=0x06001800`
- 2x `REG_WAIT timeout 1us * 100 tries - dcn31_program_compbuf_size line:141` at about 16.4 s (with a
  WARN stack trace); known on Linux, the display works anyway

## DCHVM registers (debugfs amdgpu_regs, read only)
```
06ac3 DCHVM_CTRL0                                  00000000
06ac5 DCHVM_CLK_CTRL                               00000a00
06ac6 DCHVM_MEM_CTRL                               00000000
06ac7 DCHVM_RIOMMU_CTRL0                           00000002
06ac8 DCHVM_RIOMMU_STAT0                           00000003
03a1b DCN_VM_CONTEXT0_PAGE_TABLE_BASE_ADDR_LO32    3fc00001
03938 DCN_VM_AGP_BOT                               00ffffff
```
These match C1 (IOMMU on): the rIOMMU is up (RIOMMU_ACTIVE, HOSTVM_PREFETCH_DONE).

## HDMI
- `card1-HDMI-A-1`: connected, enabled, DPMS On, on crtc-1 (enable=1, active=1), mode 1920x1080
- Picture: the DRM state shows the output active (extended desktop); not checked by eye by Claude

## DMUB trace
- trace_code=33 (VBIOS command start): 15
- trace_code=34 (VBIOS command end): 15
- trace_code=22 (0x16, what macOS gets): 0

Last 40 trace lines:
```
trace_code=173 tick_count=668210432 param0=1 param1=3
trace_code=163 tick_count=668210592 param0=1 param1=15
trace_code=164 tick_count=668211016 param0=1 param1=1
trace_code=163 tick_count=668211116 param0=1 param1=15
trace_code=164 tick_count=668211208 param0=0 param1=1
trace_code=165 tick_count=668211220 param0=1 param1=0
trace_code=166 tick_count=668211360 param0=1 param1=0
trace_code=167 tick_count=668211780 param0=1 param1=0
trace_code=168 tick_count=668211936 param0=1 param1=0
trace_code=242 tick_count=668212876 param0=0 param1=4
trace_code=243 tick_count=668212904 param0=62 param1=0
trace_code=244 tick_count=668212912 param0=0 param1=0
trace_code=174 tick_count=668213120 param0=1 param1=0
trace_code=217 tick_count=668213132 param0=1 param1=22275
trace_code=34 tick_count=668213304 param0=2 param1=0
trace_code=33 tick_count=668593400 param0=0 param1=67309313
trace_code=34 tick_count=668593592 param0=0 param1=0
trace_code=33 tick_count=668595468 param0=1 param1=67305729
trace_code=286 tick_count=668595568 param0=0 param1=0
trace_code=294 tick_count=668595580 param0=1 param1=1
trace_code=295 tick_count=668595592 param0=3 param1=1
trace_code=296 tick_count=668595600 param0=4 param1=0
trace_code=297 tick_count=668595608 param0=22275 param1=0
trace_code=298 tick_count=668595620 param0=2 param1=1
trace_code=299 tick_count=668595628 param0=0 param1=0
trace_code=300 tick_count=668595640 param0=0 param1=2
trace_code=202 tick_count=668596312 param0=1 param1=22275
trace_code=175 tick_count=668596368 param0=1 param1=3
trace_code=327 tick_count=668596420 param0=4 param1=15
trace_code=246 tick_count=668596680 param0=0 param1=0
trace_code=245 tick_count=668597888 param0=5 param1=22275
trace_code=163 tick_count=668598308 param0=1 param1=15
trace_code=164 tick_count=668619336 param0=1 param1=1
trace_code=163 tick_count=668619440 param0=1 param1=15
trace_code=164 tick_count=668619532 param0=0 param1=1
trace_code=444 tick_count=668619688 param0=4 param1=0
trace_code=176 tick_count=668630260 param0=1 param1=0
trace_code=219 tick_count=668630272 param0=1 param1=0
trace_code=35 tick_count=668630432 param0=1 param1=0
trace_code=34 tick_count=668630444 param0=1 param1=0
```

## Anything wrong
Nothing new; only the two compbuf REG_WAIT timeouts that are also in earlier captures.
