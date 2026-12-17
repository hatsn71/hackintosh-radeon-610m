# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### DMCUB as Linux sets it up: the capture, and L redone after it (2026-12-17)

- Recorded on this laptop under Fedora 45 (kernel 7.2.11) with `docs/porte-610m/tools/dmcub_capture.py`; summary, A1/A2 register diff and per-scenario registers, windows and inbox commands in `docs/porte-610m/linux-capture/`. The GOP runs DMCUB firmware `0x06000940` with inbox 1 in REGION4, no outboxes, no boot options, and speaks its own VBIOS sub-commands (6/10/12/14/16; sub 16 is the whole eDP bring-up). amdgpu replaces it through the PSP with `0x06001800`, puts CW0/CW1 in the TMR (physical addresses), CW3 = the VBIOS from VFCT (byte for byte), CW4 `0x4000` with inbox 1 at `0x64000000` and outbox 1 at `0x64002000`, CW5 + REGION5 the trace (`0x10040`), CW6 `0xae00`, CW7 `0xf8` (ABM config), SCRATCH14 `0x80`, `DMCUB_INTERRUPT_ENABLE` `0x800`, and sends PANEL_CNTL, ENABLE_DISP_POWER_GATING for pipes 0-3, ABM, QUERY_FEATURE_CAPS, IDLE_OPT, TRANSMITTER_QUERY_DP_ALT, ABM INIT_CONFIG. On Linux every VBIOS command leaves trace 33/34 (p0 = sub type) and code `0x16` never appears; HDMI is SET_PIXEL_CLOCK + DIG1_ENCODER_CONTROL + DIG1_TRANSMITTER_CONTROL on PHY B; the eDP is link-trained through the DMCUB (SETUP_VSEMPH x4).
- The decisive difference: `L` (0080-0093) handed the Linux firmware the GOP's CW3 copy of the VBIOS, which differs from the VFCT image in 31000 of its 44544 bytes. `ATY,bin_image` is that VFCT image as `installer/radeon610m.py rom` changed it; undoing those changes gives the Linux CW3 byte for byte.
- Patch `0102` (kext label `0102`): `rmb-hdmi=L` puts the rebuilt VBIOS in its own CW3 and lays the windows out as amdgpu does (CW4 `0x4000`, inbox 1 at `0x64000000`, outbox 1 at `0x64002000`, CW5/REGION5 `0x10040`, outbox 0 at REGION5 + `0x10`, CW6 `0xae00`, CW7 `0xf8`, REGION4 left as the GOP has it), SCRATCH14 `0x80`; once the firmware is ready it sends QUERY_FEATURE_CAPS as amdgpu does and a VBIOS TRANSMITTER_QUERY_DP_ALT for PHY 2 (changes nothing), then logs the trace. Not copied yet: `DMCUB_INTERRUPT_ENABLE` `0x800`, amdgpu's init commands that act on the hardware, and the firmware version (`0x06001900` embedded). Branch `feat/dmcub-linux-setup` = `feat/hdmi-dmub` + `feat/hwcursor-daldry` + this. Kext staged in `~/Radeon610M-kexts/0102`, installed with `deploy-kext.sh`.
- `0102` run (2026-12-17 09:06): worse. `ATY,bin_image` was not found (the GPU nub `mmio.cpp` keeps from the PCI publish notifier was not set), so CW3 fell back to the GOP's copy; and the firmware reported ready (SCRATCH0 3) but never acked GPINT, never consumed QUERY_FEATURE_CAPS, and its 15 trace entries read zero. The older runs explain it: 0090/0091 also left REGION4 at the GOP's value (VRAM `+7fe00000`, inside the top 2 MB that read `ffffffff` from the CPU, 0087) and GPINT was not acked either; 0092/0093 moved REGION4 into our own memory and GPINT answered `06001900`. The firmware uses REGION4 itself when it starts; on Linux that memory is reachable, here it is not.
- Patch `0103` (kext label `0103`): REGION4 to our own zeroed 64 KB (VRAM `+0xC60000`) with inbox 1 still in CW4; `ATY,bin_image` looked up on the AMD `IOPCIDevice` in the registry. Kext staged in `~/Radeon610M-kexts/0103`, installed with `deploy-kext.sh`.
- `0103` run (2026-12-17 09:12): the clean VBIOS is rebuilt (`0xae00` bytes, PCIR `1506`, checksum `0x34` as on Linux) and in CW3; **the firmware lives**: GPINT acked (`06001900`), QUERY_FEATURE_CAPS and the VBIOS TRANSMITTER_QUERY_DP_ALT consumed within 1 ms. But both still left trace code `0x16` (the entries show up a few seconds later), no reply in the slot, and the start trace says why: `237` with p0 0 p1 0 and no `234`-`236` entries, where Linux logs `237` p0 23 p1 5 and `234`-`236` for PHYs 0, 1, 2 and 4. The firmware found no PHY. Linux never touches REGION4: its 64 KB are what the GOP left (the GOP's inbox ring, then data from `+0x2000`; A1 = A2 byte for byte), and 0103 gave the firmware a zeroed one.
- Patch `0104` (kext label `0104`): the GOP's REGION4 (VRAM `+7fe00000`, 64 KB) is copied into our REGION4 before the release, and the copy is logged. Kext staged in `~/Radeon610M-kexts/0104`, installed with `deploy-kext.sh`.
- `0104` run (2026-12-17 09:19): the copy read fine (5033 zero dwords, no `ffffffff`, 11351 other). With it **the Linux firmware runs its PHY init as on Linux**: 15 trace entries, the visible ones (3-6) the same as Linux's at the same places (`235`; `236` p0 `0xa`; `234` p0 1 p1 4; `235`), so REGION4 carries what it needs to find the PHYs. Then it stops answering: GPINT not acked, QUERY_FEATURE_CAPS not consumed, `CNTL` `900c6` (`1900c6` while idle in 0103), inbox and GPINT interrupts pending, no fault address, VBIOSSMC untouched; the rest of the trace stays in its cache.
- Patch `0105` (kext label `0105`): NVRAM `rmb-hdmi-bootopt="<hex>"` replaces SCRATCH14's `0x80` for `L` (logged), to try boot option bits without a rebuild; first try `c0` (+ `z10_disable`, which 0080-0093 set). Kext staged in `~/Radeon610M-kexts/0105`, installed with `deploy-kext.sh`.
- `0105` run with `rmb-hdmi-bootopt=c0` (2026-12-17 09:27): **the firmware stays alive after its PHY init**: GPINT acked (`06001900`), QUERY_FEATURE_CAPS and the VBIOS TRANSMITTER_QUERY_DP_ALT consumed within 1 ms, `CNTL` `1900c6` (idle), inbox `rptr` = `wptr` = `0x80`. The trace grew from 15 to 16 entries for the two commands (on Linux QUERY_FEATURE_CAPS leaves none and the DP alt query five), but neither the entries nor the slots' replies reach memory: with `z10_disable` nothing makes the firmware write its cache back (in 0103, with Z10 allowed, the entries showed up seconds later). So the trace no longer tells whether a command ran; the test is a command with a visible effect: HDMI (`rmb-hdmi=h`) with a monitor connected.
- `rmb-hdmi=h` in the same boot, with a monitor plugged in (HPD1 up, EDID XMI P24FBA-RAGL, 1920x1080 at 148.5 MHz): the four VBIOS commands (DIG1_TRANSMITTER_CONTROL INIT, SET_PIXEL_CLOCK, DIGX_ENCODER_CONTROL STREAM_SETUP, DIG1_TRANSMITTER_CONTROL ENABLE) are consumed within 1 ms each and the firmware stays alive, but this time the trace was written back (header 20) and **all four left `0x16`**, not `33`/`34`; QUERY_FEATURE_CAPS before them left no entry, as on Linux. The hardware shows no effect of them, as in 0082/0083: no PHY PLL routed to OTG1 (`PHYPLL 0`), OTG1 at 1200 MHz (2200x1125 at 485 Hz) once the DP DTO is off, only the DIG1 FE/BE bits the kext writes itself. So with the clean VBIOS, the GOP's REGION4 and `z10_disable` the Linux firmware lives, finds the PHYs and takes non-VBIOS commands, but still refuses VBIOS commands. Left to compare with Linux: the firmware version (`0x06001900` embedded, `0x06001800` on Linux) and amdgpu's init commands before the first VBIOS command (PANEL_CNTL, ...).
- Firmware-version test (no code change): the Fedora 45 install's own `/usr/lib/firmware/amdgpu/dcn_3_1_6_dmcub.bin.xz` (read off its ext4 root partition from macOS; ucode_version `0x06001800`, same size `0x34910` as the embedded `0x06001900`, 310 bytes differ; sha256 of the unpacked file `3e1568a9...`) built into kext 0105 with `FWSRC` pointing at a copy of `fw-host` with that one file swapped. Kext staged in `~/Radeon610M-kexts/0105-fedorafw`, installed. To run: `rmb-hdmi=L` (bootopt `c0`), then `rmb-hdmi=h` with the monitor plugged in.
- Run (2026-12-17 14:28, bootopt `c0`, HDMI monitor plugged in): the `0x06001800` firmware starts (GPINT GET_FW_VERSION acked, `06001800`) but writes only 4 trace entries (the `0x06001900` blob: 15, with the PHY init) and then hangs: QUERY_FEATURE_CAPS not consumed after 500 ms, GPINT not acked 10 ms later, `CNTL` `900c6` (busy), `INT_ENABLE` 0, no fault. So with this setup the newer `0x06001900` blob gets further than Linux's own version; `h` not run. Next: the same firmware with bootopt `80`, the exact value Linux uses with it.
- `0x06001800` with bootopt `80` (2026-12-17 14:35): the firmware lives (15 start entries, as Linux: PHY init; GPINT acked; QUERY_FEATURE_CAPS and QUERY_DP_ALT consumed; idle `CNTL 1900c6`). So `z10_disable` is what `0x06001900` needs and `0x06001800` must not have. `h` (monitor plugged in): the four VBIOS commands again leave **`0x16`** each, no hardware effect. The firmware version is not the cause.
- Injected through `rmb-hdmi=x` in the same boot: PANEL_CNTL QUERY_BACKLIGHT_INFO (`2000014a`, Linux's first command; on Linux it leaves no trace entry and gets its reply written into the slot) leaves `0x16` (then code `0x99`, p1 `0x58`) and no reply; a **NULL command (type 0) also leaves `0x16`**. So `0x16` is what the firmware logs for every inbox command it does not act on, whatever the type: it does not see or does not accept the slot contents. Related: the firmware state window (CW6) holds 1 non-zero dword (`+0x21f4` = `0x15`) where Linux's holds 63, and trace entries 0-15 read back as zero while 16+ (written later) are visible, so most of the firmware's writes to its region-3 windows never reach memory either.
- Register comparison with Linux A2 (`docs/porte-610m/linux-capture/macos-0105-vs-A2.txt`, 136 x 8 registers read with `rmb-hdmi=r`): the DMCUB registers match except the window addresses (ours in the console reservation at VRAM +`0xc00000`.., Linux at +`0x7fad4800`..). Other differences: DCN VM context 0/15 page tables (set on Linux, 0 here), `DCN_VM_AGP_BOT` (0 vs `0xffffff`), power gating (DOMAIN1-3/16-18 on here, gated on Linux), `DC_IP_REQUEST_CNTL` 1, `DCCG_GATE_DISABLE_CNTL/2` (the GOP's clock-gate disables), `DIO_MEM_PWR_CTRL` 0 vs 1, `DCHUBBUB_ARB_DRAM_STATE_CNTL` `1002` vs `1000`, `DMU_CLK_CNTL` `70f` vs `50f` (`DISPCLK_G_DMCU_CLOCK_ON`, a status bit).
- `0106`: NVRAM `rmb-hdmi-inbox="80000000"` makes step `L` put inbox 1 at REGION4 + 0 (DMCUB `0x80000000`, where the GOP ran its inbox and its commands worked; 0104 showed the firmware reads our REGION4), zeroing the GOP's old ring there (its data from + `0x2000` stays). Default unchanged (CW4, `0x64000000`, as amdgpu). Kext built with Linux's firmware `0x06001800` (`FWSRC=~/fzdrv/src/fw-host-fedora`, a copy of `fw-host` with Fedora's `dcn_3_1_6_dmcub.bin`), staged in `~/Radeon610M-kexts/0106-fedorafw`, installed; `rmb-hdmi-bootopt=80`, `rmb-hdmi-inbox=80000000` set. Patch checked against the series build (`fw-host`, `0x06001900`).
- Run (2026-12-17 15:00, `0x06001800`, bootopt `80`, inbox at DMCUB `0x80000000` = VRAM +`0xc60000`): no change. The firmware lives (15 start entries, GPINT acked), consumes QUERY_FEATURE_CAPS, QUERY_DP_ALT and an injected PANEL_CNTL QUERY_BACKLIGHT_INFO, and logs **`0x16` for each** (entries 15-17), with no reply in any slot (the `0x99` entry after PANEL_CNTL in the CW4 run does not come back). So the window the inbox sits in (cached CW4 or REGION4) is not the cause. Same as before: the 15 start entries and most firmware-state writes are not in memory when the CPU reads them, though the firmware reads our VBIOS (CW3) and REGION4 copy. Next: the windows at Linux's own VRAM offsets (+`0x7fad4800`..), after checking that memory is unused here, or DCN VM / power-gating state as Linux sets it.
- `0107`: NVRAM `rmb-hdmi-layout="1"` makes step `L` put CW3-CW7 and REGION5 at amdgpu's own VRAM offsets on this laptop (CW3 +`0x7fad4800`, CW4 +`0x7fadf600`, CW5/REGION5 +`0x7fae3600`, CW6 +`0x7faf3700`, CW7 +`0x7fafe500`), but only if `+0x7fad4800..+0x7fafe700` holds nothing but zeros right then; otherwise it logs the area as in use and keeps the console-reservation layout. `rmb-hdmi=k` reports what that area holds (read only, per 16 KB). REGION4 stays our copy of the GOP's (0104). Kext built with `0x06001800` (`fw-host-fedora`), staged in `~/Radeon610M-kexts/0107-fedorafw`, installed; NVRAM `rmb-hdmi-layout=1`, `rmb-hdmi-bootopt=80`, `rmb-hdmi-inbox` removed (CW4 inbox, as amdgpu).
- `rmb-hdmi=k` with 0107 (2026-12-17 15:25): amdgpu's DMUB area here reads **`ffffffff` throughout** (42944 dwords, every 16 KB block), so `rmb-hdmi-layout` would refuse it. The reason is in the boot log: the PSP TMR HWLibs builds under macOS sits at MC `f4_7f400000`, size `0xa00000` (VRAM +`0x7f400000..+0x7fe00000`), which covers Linux's DMUB windows; Linux's TMR is at +`0x7e000000`. The CPU cannot read TMR memory, and the firmware's own code (CW0/CW1 at +`0x7f700000`) lives there. Option dropped unless the TMR moves.
- `0108`: NVRAM `rmb-hdmi-preload="1"` makes step `L` write three commands into inbox 1 **before** the firmware is released (PANEL_CNTL QUERY_BACKLIGHT_INFO, QUERY_FEATURE_CAPS, VBIOS TRANSMITTER_QUERY_DP_ALT PHY 2) and move WPTR past them once it is up, then log the three slots and the trace, then send the usual commands. If the preloaded ones run (replies, trace 33/34) and the later ones still trace `0x16`, the firmware reads a stale copy of the ring. Kext built with `0x06001800`, staged in `~/Radeon610M-kexts/0108-fedorafw`, installed; NVRAM `rmb-hdmi-preload=1`, `rmb-hdmi-bootopt=80`, `rmb-hdmi-layout` removed.
- Run (2026-12-17 16:38): the three preloaded commands are consumed within 1 ms (OUTBOX0 WPTR `f0` -> `120`: one trace entry each, not readable yet) and then **the firmware hangs**: the next command (QUERY_FEATURE_CAPS at `[c0]`) is not consumed, GPINT not acked, `CNTL` `900c6`, `INT_ENABLE` 0, no fault; no reply in the three slots. Every command sent after the start in 0102-0107 left `0x16` and the firmware stayed alive, so the preloaded ones were read differently: they likely ran, and one of them hangs the firmware.
- `0109`: `rmb-hdmi-preload` is a mask (bit 0 PANEL_CNTL query, bit 1 QUERY_FEATURE_CAPS, bit 2 QUERY_DP_ALT PHY 2, bit 3 NULL; `1` still means the first three), followed by a GPINT version query to see whether the firmware survived them. Kext `~/Radeon610M-kexts/0109-fedorafw` installed; `rmb-hdmi-preload=2` (QUERY_FEATURE_CAPS alone: Linux gets `00100002` back in the slot).
- Run (2026-12-17 16:49, preload `2`): the preloaded QUERY_FEATURE_CAPS is consumed within 1 ms and leaves **no trace entry** (OUTBOX0 WPTR stays `f0`), exactly as on Linux, where every QUERY_FEATURE_CAPS sent after the start left `0x16`; GPINT is acked 100 ms later (alive). No reply in the slot (`0e000006 0 ...`, Linux: `00100002`). The next command, the same QUERY_FEATURE_CAPS written after the start, is **not consumed** within 500 ms, and from then on GPINT is not acked (`CNTL` `900c6`, no fault). Together with 0108: commands that are in the ring before the release are read and executed; commands written after the start are seen as something else (trace `0x16`, nothing done); once the firmware has executed a real command it hangs, apparently when it has to get its result out (the reply never reaches memory, like the start-up trace and most of the firmware state). Points at the DMCUB's memory path for data that changes after the start (stale reads, writes that never complete), not at the commands or the firmware version.
- `0110`: `rmb-hdmi=H` (instead of `L`, HDMI monitor plugged in) runs `h`'s pipe-1 set-up (OTG1 timing on DP DTO1, OPP1/DPG colour squares, OTG1 on, DIG1 FE/BE, HDMI packets) while `cmd()` only records the four VBIOS commands (TRANSMITTER INIT, SET_PIXEL_CLOCK, STREAM_SETUP, TRANSMITTER ENABLE), then `L` with those four written into inbox 1 before the release; once consumed, OTG1 leaves DTO1 for PHY PLL B and the clocks, OTG1's rate and DIG1 are logged. A test of whether the PHY path works when the firmware does see the commands; the firmware is expected to hang afterwards (0108/0109), so `0` and a second mode cannot follow. Kext `~/Radeon610M-kexts/0110-fedorafw` (sha `09e05664`) installed; `rmb-hdmi-preload` removed.
- Run (2026-12-17 18:42, HDMI monitor XMI P24FBA-RAGL plugged in): pipe 1 set up as in `h` (OTG1 on DTO1 at 148.48 MHz, 60 frames/s; DIG1 FE `111`, BE `10030200`), the four commands kept and preloaded at CW4 slots 0-0xc0, firmware `0x06001800` started (15 start entries). The four are consumed within 1 ms, OUTBOX0 WPTR moves `f0` -> `110` (**two** trace entries for four commands, still not readable), and the firmware **stays alive** (GPINT acked right after and 10 s later, `CNTL` `1900c6`, inbox `rptr` = `wptr` = `0x100`). No hardware effect: `PHYPLL` 0, no PHY PLL B routed to OTG1 (once DTO1 is off OTG1 runs at 1200 MHz = no pixel clock), DIG1 `BE_EN` `100` unchanged, all as after `h` with commands written after the start. So preloading changes what the firmware logs (2 entries instead of 4 x `0x16`; 0109's QUERY_FEATURE_CAPS: none) but does not make the VBIOS commands act. The preload results (0108: hang after 3, 0109: hang after QUERY_FEATURE_CAPS, 0110: alive after 4) do not fit a simple stale-ring picture either. Next: the full-register Linux capture (`--full`, section 6 of `LINUX-DMCUB-CAPTURE.md`).
- Capture tool: `dmcub_capture.py --full` reads every DCN register of segments 0-3 (`docs/porte-610m/tools/dcn316_regs_full.txt`, 6443 registers, index/data ports left out) for a Linux-side comparison of the DMCUB memory path (MMHUBBUB/DMUIF, DCHVM, DCHUBBUB); steps in `LINUX-DMCUB-CAPTURE.md` section 6; both files copied to the OpenCore EFI partition (`rmb-capture/`).

### DAL dry run, step 5: the plane and the flip path (2026-12-17)

- Why the `0100` mode set programmed no surface: `AmdDalHelper::prepareDalDisplaySurfaceParameters` (vt `0x1b8`) skips the plane while the path's bits per pixel (`+0x754`) is 0. The path's surface is `+0x740` (offset from `AmdAsicInfo::getFbLocationBase`, `[ctrl+0x7900]` vt `0x178`), `+0x750` (bytes per row), `+0x754` (bits per pixel), `+0xc` (depth mode, `translateDepthMode`). The flip path is `AmdDalHelper::updateSurfaceInfo(AmdFalconUpdatePlane *, path)` = DAL interface vt `0x180`; the plane is what `prepareDalDisplaySurfaceParameters` builds (`+0` fb, `+1` valid, `+8` MC address, `+0x18` format, `+0x20` pitch in pixels, `+0x24`/`+0x78` rectangles, `+0x88` viewport).
- Patch `0101` (kext label `0101`): `sudo nvram rmb-dal=f` = `s` with the surface HUBP0 shows now (address and pitch read from `DCSURF_PRIMARY_SURFACE_ADDRESS(_HIGH)` / `DCSURF_SURFACE_PITCH`, 32 bpp) in the path, then `updateSurfaceInfo` with a plane built by `prepareDalDisplaySurfaceParameters`, in trail mode. Kext staged in `~/Radeon610M-kexts/0101` (sha256 `555dbd40d49ba09934b5fe59ac439f1c24f5adac44109275944939fa1ce325c9`), installed with `deploy-kext.sh`.
- `0101` run (2026-12-17 05:28): no panic, no freeze; afterwards IH drained, no time-out, no GPU restart, no extra display reconfiguration. The surface: HUBP0 showed `f4_11925000`, pitch 1920 px; `getFbLocationBase` = `f4_00000000`, so the path offset was `11925000`; the plane `prepareDalDisplaySurfaceParameters` built carries that address, format 4, pitch 1920, 1920x1080 rectangles and viewport.
  - `setDisplayMode` = 0 after 1279 ms, 624 writes (281 without a plane), 5 DMUB commands (the `0100` three plus ABM sub 1 `ff01` and ABM sub 3), deepest stack 5104 bytes. With the plane the DAL also programs, for pipe 0: **the surface itself unchanged** (`DCSURF_PRIMARY_SURFACE_ADDRESS(_HIGH)` = `f4_11925000`, `SURFACE_PITCH` `77f`, `SURFACE_CONFIG` 8, `TILING_CONFIG` `80`, primary/secondary viewport 1920x1080 at 0, `FLIP_CONTROL`, `HUBPRET_CONTROL`), `DCSURF_ADDR_CONFIG` `1001` -> 0, the chroma viewports, its own request / DLG / TTU parameters (`DCHUBP_REQ_SIZE_CONFIG`, `BLANK_OFFSET_0/1`, `DST_DIMENSIONS`, `DST_AFTER_SCALER`, `REF_FREQ_TO_PIX_FREQ`, `VBLANK_PARAMETERS_*`, `NOM_PARAMETERS_*`, `PER_LINE_DELIVERY(_PRE)`, `PREFETCH_SETTINGS`, `DCN_*_TTU_CNTL*`, `DCN_GLOBAL_TTU_CNTL`, `DCN_TTU_QOS_WM`, `DCN_EXPANSION_MODE`), the DPP input (`CNVC_CFG0_FORMAT_CONTROL` to `24000101`, pixel format 8 unchanged), scaler bypass (`DSCL0_SCL_MODE` 1 -> 0, `LB_MEMORY_CTRL`), `CM0_CM_CONTROL` 1 -> 0, `CM_3DLUT_MODE`, `MPCC0_MPCC_CONTROL`, the output CSC (`MPC_OUT0_CSC_MODE` 1, identity coefficients) and a linear output gamma (`MPCC_OGAM0` regions and `OGAM_LUT_DATA`, 172 MPCC writes). Per block: DCHUBBUB 55, HUBPREQ0 23, OTG0 26, DP 23, VPG0 12 changed writes.
  - `updateSurfaceInfo` (the flip, same surface) = 0 after 10 ms with **no write**: nothing changed for the DAL.
  Logs: `~/Radeon610M-kexts/0101/daldry-f1-{raw,named}.txt`.

### DAL dry run, step 4: AmdDalHelper::setDisplayMode (2026-12-17)

- How Apple builds what `setDisplayMode` needs (Tahoe 26.7.3): `AmdTimingUtilities::initializeDisplayPath(fb, path)` zeroes the `0x7c8`-byte `AmdFbDisplayPath` and resets its 4 display slots (`+0xd8`, stride `0x190`); `AmdRadeonFramebuffer::initializeFixedDisplayBinding` binds one display to the internal link (`+0xd0` = 1, `+0xec` = link index, `+0x719` = `AmdLink::isConnected`); `updateDisplayPathTiming` copies an `AmdDetailedTimingInformation` into the path and every display slot. `AmdDetailedTimingInformation` is IOKit's `IODetailedTimingInformationV2` (`AmdLogger::logTiming`). `setDisplayMode` sends `AmdRadeonController::notify(8)` before and `notify(9)` after: framebuffer events `'updi'`/`'dpti'`, pipe interrupts, `setupHdcp`.
- Patch `0098` (kext label `0098`): `sudo nvram rmb-dal=s` does everything `m` does, then builds that path for fb 0 / link 0 with the EDID's preferred timing (the EDID the DAL just read through AUX0; RGB 4:4:4, 8 bpc, SDR), and calls `AmdDalHelper::setDisplayMode(path, zeroed gamma)` in the window. `AmdRadeonController::notify` is routed with `-rmbdaldry`: logged and answered 0 for the dry thread, unchanged for everyone else. Kext staged in `~/Radeon610M-kexts/0098`, installed with `deploy-kext.sh`.
- First run (2026-12-17 00:21): **the machine froze.** Nothing after `calling AmdDalHelper::powerUp` (137.12 s) reached the disk, no heartbeat, no panic report; the user powered it off. The disk log is flushed every 0.5 s and the whole run (power-up ~300 ms, detection ~13 ms, then `setDisplayMode`) fits in that, so the log does not say where it stopped (`p` and `m` always finished before; the new step is the mode set). Boot log kept in `~/Radeon610M-kexts/0098/freeze-boot.log`.
- Patch `0099` (kext label `0099`): with `rmb-dal=s` the run writes the log out and waits 2 s after detection, then runs `setDisplayMode` in trail mode: every write, the first read of each register and every AUX/DMUB/VBIOS/PowerPlay/`notify` event is logged at once and written out (`diskLogSync`) every 8 lines or at once for events, only when the thread may sleep (`preemption_enabled`, `ml_get_interrupts_enabled`, resolved through Lilu); the deepest stack below the dry run's frame is logged. Kext staged in `~/Radeon610M-kexts/0099`, installed with `deploy-kext.sh`.
- `0099` run (2026-12-17 00:38): this time a **kernel panic**, which named the cause. Page fault in the DAL's gamma setup under `AmdDalHelper::setDisplayMode` (`IDal` vt `0x150`), and GZAlloc: out-of-bounds read 25 bytes past a 16384-byte `kalloc` element, the zeroed 16 KB gamma buffer `0098` passed. Before it, power-up, detection and about 270 writes of the mode set (DCHUBBUB watermarks) went through; the trail shows them. `AmdFbGamma` as the faulting code (`0xbfcf6d0`) reads it: byte `+0x01` != 0 = a linear ramp the DAL builds itself; else `+0x10` shift, `+0x14` entry count, three `u32[0x1000]` tables at `+0x18`/`+0x4018`/`+0x8018` (`0xc018` bytes). The zeroed buffer took the table path and read the green table past its end; the 00:21 freeze was most likely the same read without the guard. Boot log in `~/Radeon610M-kexts/0099/panic-boot.log`.
- Patch `0100` (kext label `0100`): a 64 KB gamma buffer with `+0x01` = 1 (linear, no table read). Kext staged in `~/Radeon610M-kexts/0100` (sha256 `33524e67fcf8fff2762168e073ddbc9482076ee5e69575865c4f8d01e811c8b7`), installed with `deploy-kext.sh`.
- `0100` run (2026-12-17 05:18): **`AmdDalHelper::setDisplayMode` = 0 after 774 ms**, no panic, no freeze; deepest stack 4528 bytes below the dry run's frame. 281 writes, 3 DMUB commands, 2 AUX reads, no VBIOS table, no PowerPlay call; `notify(8)` and `notify(9)` answered here. Afterwards: IH drained, no time-out, no GPU restart, no extra display reconfiguration. What the DAL would do for 1920x1080 on link 0:
  - **Timing identical to the GOP's**: it writes `OTG0_H_TOTAL`, `H_BLANK_START_END`, `H_SYNC_A(_CNTL)`, `V_TOTAL`, `V_BLANK_START_END`, `V_SYNC_A(_CNTL)`, `PIXEL_RATE_CNTL`, `DP_DTO0_PHASE`, `ODM0_OPTC_DATA_SOURCE_SELECT`/`DATA_FORMAT_CONTROL`, `OPP_PIPE0`/`OPPBUF0`, `DIG0_DIG_BE_CNTL`, `DP0_DP_PIXEL_FORMAT`, `DP0_DP_MSA_TIMING_PARAM1-4`, `DP_MSA_MISC`/`COLORIMETRY` with the values already there.
  - **No link training**: it read the sink's power state (`600` = D0) and lane status (`200-205`: `01 00 77 00 01 01`, both lanes CR/EQ/symbol lock, interlane aligned) and kept the link the GOP trained; no transmitter or VBIOS command.
  - **Pipe 0 torn down first**: OTG0 update lock, `MPCC0_MPCC_TOP_SEL`/`OPP_ID` = `0xf`, `MPC_OUT0_MUX` `4000` -> `a500f`, DPG0 on (`DPG_CONTROL` `41`, 1920x1080), HUBP0 blank (`DCHUBP_CNTL` `f1002` -> `f0003`), DPP0 off, power gating of pipes 0-3 and DSC (`DOMAIN0-3`, `16-18` `PG_CONFIG` = `0x100`, plus 3.0.2 domains that do not exist on 3.1.6). No surface is programmed (no `DCSURF_*` address/pitch/viewport): the plane comes with the next flip, so a real mode set would leave the panel black until then.
  - **Differs from the GOP**: `DP_DTO0_MODULO` `23c34600` -> `2b82ea80` (Navi's DTO reference; the stage-0 code rescales it), `OTG0_OTG_CLOCK_CONTROL`, `ODM0_OPTC_INPUT_CLOCK_CONTROL`, `VSTARTUP`/`VUPDATE`/`VREADY` params, `V_TOTAL_MIN/MAX` = `46b` + `V_TOTAL_CONTROL` 3, `OTG_TRIGA_CNTL`, `STATIC_SCREEN_CONTROL`, `VERTICAL_INTERRUPT2_POSITION`, FMT dither / bit depth / clamp, VSC SDP through `VPG0` + `DP0_DP_SEC_CNTL`, `DIG0_DIG_FE_CNTL` bit 8, DCHUBBUB watermarks A-D (urgency `6c006c`, SR enter/exit `a4e0a4e`/`2a602a6`, DRAM clock change `264c264c`), `DRAM_STATE_CNTL` (self-refresh allowed), `DCHUBBUB_ARB_SAT_LEVEL`/`DF_REQ_OUTSTAND`, `DC_GPIO_GENERIC`, an Azalia stream.
  - **DMUB**: type `0x4c` twice with the pixel clock in 100 Hz units (`175250` = 152.84 MHz), ABM type `0x42` sub 1 with `ffff` (backlight), and GPINT `10080001`.
  Logs: `~/Radeon610M-kexts/0100/daldry-s1-{raw,named}.txt`.

### DAL dry run, step 3: the panel's DPCD and EDID over AUX0 (2026-12-17)

- Patch `0097` (kext label `0097`): with `rmb-dal=m`, AUX0 (the eDP's channel) is emulated for the DAL and served by the kext. Arbitration reads as granted while requested; on `AUX_SW_GO` the kext decodes the DAL's request (`AUX_SW_DATA`, Linux `dce_aux.c` layout) and runs only native reads (DPCD, <= 16 bytes), I2C reads of `0x50` (EDID) and I2C writes of at most one byte to `0x50`/`0x30` on AUX0 itself, with Linux's acquire/submit/status/reply/release sequence (not while the DMCUB holds the engine or `AUX_EN` is off). Native writes and other I2C addresses are answered here (ACK; I2C reads elsewhere: NACK) and logged, never sent. Pad/GPIO setup stays in the shadow, `AUX_CONTROL` is never written; `mmio.cpp` lets the four AUX0 registers through only during the kext's own transaction. `-rmbdalnoaux`: as `0096`. Kext staged in `~/Radeon610M-kexts/0097` (sha256 `9096455081c8e60dca256e131a301cd7033334de3e3c2d33130853c369380ac8`), installed with `deploy-kext.sh`.
- First run (2026-12-17 00:09): `detectAllDisplays` = 0 after 13 ms; the DAL made 39 AUX0 requests, all reads, all sent to the panel and answered (no DPCD write was asked for): LTTPR caps `f0000` (none), `600` power state D0, receiver caps `0-f` (`11 0a 82 41 00 00 01 40 02 00 00 00 00 03 00 00`: DPCD 1.1, HBR 2.7 Gb/s, 2 lanes + enhanced framing, 0.5 % down-spread, eDP config `02`), `500`, `200` sink count 1, `400-40b`, `317`, `702` (eDP backlight caps 0: PWM), `101`/`100` = `82`/`0a` (the GOP trained HBR x2), the 128-byte EDID over I2C `0x50` in 16-byte reads (CMN `14d4` N140HCA-EAC, EDID 1.4, 31x17 cm, no extension, checksum good; preferred 1920x1080 at 152.84 MHz, total 2250x1132, 60.008 Hz, h front porch 80 / sync 60, v 6 / 8, as OTG0 runs), `201`, `218` and HDCP 2.2 `6921d` (none). Link 0 status now `0 1 80 80` + the EDID's first bytes: the sink is detected. `establishBootDisplay` still `e00002f0` (no EFI start-up mode). After the run: IH drained, no time-out, no GPU restart, no extra display reconfiguration. Logs and `panel-edid.bin` in `~/Radeon610M-kexts/0097`.

### DAL dry run, step 2: links, display detection, boot display (2026-12-16)

- `establishBootDisplay` is not a mode set: it takes the EFI start-up mode from `AmdBootModeParser` (`getStartUpMode` copies `0x7c8` bytes from `+0x330` when `+0x328` bit 0 is set) and checks it against the links. The mode set is `AmdRadeonFramebuffer::setDisplayMode` -> `AmdDalHelper::setDisplayMode(AmdFbDisplayPath *, AmdFbGamma *)` (needs the DAL powered, a display path, a detected sink; afterwards `AmdRadeonController::notify(9)` sets up HDCP); `gopfb` routes the framebuffer side.
- Patch `0096` (kext label `0096`): `sudo nvram rmb-dal=m` runs, after `AmdDalHelper::powerUp` and in the same window, `setupLinks` (`AmdLink::initializeLink`), `detectAllDisplays` (`detectLink` + `commitLinkStatus`) and `establishBootDisplay`. `DP_AUXn_AUX_SW_STATUS` reads return `DONE | RX_TIMEOUT`, so no AUX transaction reaches the panel. Logged: each step's result, time and write range, each link's status, and whether there is an EFI start-up mode (its display path is dumped if so). Kext staged in `~/Radeon610M-kexts/0096` (sha256 `3639e87b57da3e1e7e0cd512e004a01db501927afeec63bf5ee56ab6484cf413`), installed with `deploy-kext.sh`.
- First run (2026-12-16 23:58): power-up 304 ms as before; `setupLinks` = 0, no writes; `detectAllDisplays` = 0 after 123 ms, 408 writes, no DMUB command, no VBIOS table, no AUX transaction; `establishBootDisplay` = `e00002f0`: there is no EFI start-up mode (`AmdBootModeParser` `+0x328` bit 0 clear), so no display path to set. Detection never reached the panel: for AUX0 (eDP) the DAL tried 39 times to take the AUX engine (`DC_GPIO_DDC1` pad to AUX, `DC_GPIO_AUX_CTRL_5`, `DP_AUX0_AUX_ARB_CONTROL` = `0x10000` = `AUX_SW_USE_AUX_REG_REQ`) and gave up, because in the window the read-back is the shadow and `AUX_REG_RW_CNTL_STATUS` never says granted. Link status: link 0 `0 1 80 0 ...`, links 1 and 2 only their index. After the run: IH ring drained, no transaction time-out, no GPU restart, no extra display reconfiguration. Logs: `~/Radeon610M-kexts/0096/daldry-m1-{raw,named}.txt`.

### DAL dry run: what Apple's Navi 23 DAL would program on the 610M (2026-12-16)

- Apple's DAL (DCN 3.0.2) has never run on the 610M: since `0023` stage 3 drops every DAL write, raw `AmdRegisterAccess` write and VBIOS command table, and `gopfb` serves the GOP's mode. Read from the Tahoe 26.7.3 `AMDRadeonX6000Framebuffer`: `AmdRadeonController::powerUp` runs BiosParser (`+0x7908`), AsicInfo (`+0x7900`), PowerPlay (`+0x7928`), then `AmdDalHelper::powerUp` (`[ctrl+0x7938]` vt `0x118`), then cursors, links, HDCP, interrupts, message 6, `detectAllDisplays`, `establishBootDisplay` and `createAgdc`. `AmdDalHelper::powerUp` needs only `getFeatures`/`getBootModeParser` and the DAL interface `[+0x48]` that `createDalHelper` already made at controller start, so it can be called on its own.
- Patch `0095` (kext label `0095`, `-rmbdaldry`, `features.sh on daldry`): `sudo nvram rmb-dal=p` calls `AmdDalHelper::powerUp` once in a dry window. The stage-3 drops stay in front of every write; the window adds a shadow of what the DAL wrote (so its read-backs see its own values; 3.0.2 PG status mirrors PG_CONFIG; inbox-1 RPTR = its WPTR), records every DAL write and raw display write (DAL register, DCN 3.1.6 register, value now, value written, value after the field remap, caller) and prints them after the call with the end state, logs VBIOS command tables and DMUB inbox-1 commands as they come, and does no CPU read of the PHY block at all (the eDP is on PHY A; `phyvalid.hpp` is the 3.1.2 table). A value present at boot is ignored for that boot.
- First request (kext `9d81e7b5`, 2026-12-16 22:40): refused, PowerPlay has an IRI (ready byte 0). The DAL already holds it: `instantiateDalInterface` puts `AmdPowerPlayHelper::getIri()` into the DAL init data (`+0x68`) at controller start, and the IRI's Call is HWLibs' `_PP_IRI_Call` (filled in by `_PP_IRI_Obtain`), so the DAL's clock requests (`SetHardMinDcefclkByFreq`, `setActivateDisplayCount`, watermarks, ...) would reach the SMU with Navi 23 message numbers. `0095` now also routes `_PP_IRI_Call` with `-rmbdaldry`: in the window the dry thread's calls are logged (function, input) and answered 1, as PPLib answers when it is not initialized; other threads' calls pass. `rmb-dal=p` refuses only if that hook is missing (`P` overrides). Kext sha256 `7601f7df6a6a965893ea7770423dcc4fed79333f6b90973094b6c5be8b36e456`, installed with `deploy-kext.sh`.
- First run (kext `7601f7df`, 2026-12-16 23:02): `AmdDalHelper::powerUp` = 0 after 3.1 s, DAL state 3, no panic; 348 writes (207 change a register), 10 DMUB commands, 0 VBIOS tables, 0 PowerPlay calls. What the DAL would do: restart the GOP's DMCUB (`DMCUB_CNTL` reset/enable) with its own CW3-6, region 5, inbox 1 at `0x64000000` and outboxes, then send five VBIOS `ENABLE_DISP_POWER_GATING` (type `0x80` sub 3; on the 680M these killed PHY A), ABM init for 4 pipes, `QUERY_FEATURE_CAPS` and GPINT commands; write `UNIPHY0/1/2/4 MACRO_CNTL_RESERVED6/8/21` (PHY registers that do not exist on 3.1.6); tear pipe 0 down (OTG0 update lock, MPCC0 `TOP_SEL`/`OPP_ID` = `0xf`, `MPC_OUT0_MUX` = `0xf`, HUBP0 blank, DPP0 off, DPG0 on) and power-gate every pipe and DSC, including 3.0.2 domains 3.1.6 does not have: no seamless boot, the eDP would go dark until a DAL mode set. Also AUX0-3, HPD and GPIO DDC init, Azalia endpoints, DCCG gating, DRAM self-refresh allowed.
- That run broke the machine: from 2 s after it, `IOAccelDisplayPipe (fbindex=0) transaction stamp index 40 time out` every second, GPU restarts, WindowServer reconfigured the display every ~100 s (the screen blanked and came back) and its watchdog killed it after 21 min. Cause: the window also caught Apple's IH handler on another thread. Its `IH_RB_RPTR` write (`0x1123`, inside the `0xc0`-`0x1260` range the kext treats as display) was shadowed instead of written; the IH ring stopped being drained (`rptr` stuck at `8020`). Fixed in `0095`: only the dry run's own thread is in the window, and IH/GC registers never are. The Navi SMU mailbox response is no longer shadowed (the DAL waited 2.85 s on it). Kext sha256 `07c93fe584eb4c3bbec3340d7fb0e5541ba40f857e283e1605b7ced247242bdf`. Reboot after a dry run: the DAL stays "powered up".
- Second run (kext `07c93fe5`, 2026-12-16 23:46): `AmdDalHelper::powerUp` = 0 after 276 ms (no SMU wait), DAL state 3, 347 writes: the same as the first run without the IH write, except `HUBP0_DCHUBP_CNTL` (`f1002` -> `f0003` instead of `e0001`). Two minutes later the IH ring was still drained (`rptr` = `wptr`, `ihflush` counts rising), no transaction time-outs, no GPU restart, no extra display reconfiguration.
- The remap table 3.0.2 -> 3.1.6 (`docs/porte-610m/generated/dcnremap-302-to-316.hpp`) is identical to the 3.0.2 -> 3.1.2 one in the tree (298 registers).
- Built on `0093` + `0094` + `0095`, staged in `~/Radeon610M-kexts/0095`; `features.sh on daldry` adds the boot-arg. Also applies to and builds on `0001`-`0076` + `0094`.

### Hardware cursor drawn slanted while it grows (2026-12-16)

- Seen with `-rmbhwcursor` (kext `0093`): after "shake mouse pointer to locate" enlarges the cursor, moving it draws the cursor slanted left or right. macOS sends a new, larger image every frame then. `0071` rewrote its one image in VRAM in place while HUBP0 was fetching it, and wrote `CURSOR_SURFACE_ADDRESS`, `CURSOR_SIZE` and `CURSOR_CONTROL` (pitch) one at a time, so a frame could read the new rows with the old pitch, or show half the old and half the new image; a move could also land in the middle of a frame. IOGraphics' `convertCursorImage` itself is consistent with the copy (rows of `cursorWidth` pixels, a power of two), checked against the IOGraphics source.
- Patch `0094` (kext label `0094`): 4 image slots at VRAM +15 MB .. +16 MB, a new image goes to the slot after the live one; every cursor register write (image and position) sits inside the MPC cursor lock `CUR_VUPDATE_LOCK_SET0` (OPP0, `0x9513`), so the whole set is taken at one VUPDATE, as Linux `dcn10_cursor_lock`; `CURSOR_WIDTH` = pitch and lines per chunk from the pitch (Linux: width == pitch); a refused image (inverting pixels) turns the hardware cursor off instead of leaving the old image on screen. Every new image size is logged (first 64) with the registers read back. `-rmbhwcurnolock` leaves the lock out; `-rmbhwcur64` keeps images wider than 64 px in software.
- Numbered `0094` so it does not clash with `0077`-`0093` on `feat/hdmi-dmub`; it applies to and builds on both this series (`0001`-`0076`) and `feat/hdmi-dmub`. The test kext was built on `0093` + `0094` (sha256 `d3c0cb6ce4ed94cbbbac43ae359ccc996926d4fabcc3ddc18fbe61866054d094`), staged in `~/Radeon610M-kexts/0094`. Tested 2026-12-16 (kext `0095`): shake-to-locate images up to 256x256 (pitch 256), registers read back as written, the cursor no longer slants.
### HDMI bring-up: paused (2026-12-16)

- First run of `0093`: firmware loaded and answering GPINT on the first `L`. Its state window (CW6, VRAM `+12 MB + 0x20100`) held no non-zero dword at all, before and after a `QUERY_FEATURE_CAPS` that was again consumed without a reply. The firmware either does not use that window on this build or its writes there do not show. No new lead.
- HDMI output stays out of reach for now: the Linux DMCUB firmware runs, but none of its inbox commands takes effect, and nothing readable from macOS says why. The most efficient next step is a one-time comparison on the same laptop under Linux (amdgpu with the same firmware): DMCUB windows and mailbox registers, `SCRATCH14`, the trace buffer for working commands. The `rmb-hdmi` requests (`L`, `h`, `f`, `m`, `x`, `r`, `w`, `s`) stay in the kext for that work; they do nothing unless asked.

### HDMI bring-up: firmware state dump; the DMCUB is an Xtensa core (2026-12-16)

- Patch `0093` (kext label `0093`): `sudo nvram rmb-hdmi=w` logs every non-zero dword of the firmware state window (CW6, `0xae00` bytes; Linux keeps a debug view at `+0x300`, its struct is not public). Read only. `features.sh on hdmiout` now needs `0093`. sha256 `3466eef7f2cacf75acf8780282eed1636310fd6220704ed0d3a3dba157148fb7`.
- Static look at `dcn_3_1_6_dmcub.bin`: the code (file offset `0x200`, DMCUB `0x60000000`) is **Tensilica Xtensa** with the windowed ABI. It starts with the window overflow/underflow vectors 0x40 apart (`s32e` x4, `rfwo`/`rfwu`), followed by literal pools of `0x6100xxxx` (CW1) addresses. Capstone 6 (Xtensa, ESP32-S3 mode) decodes about 97% of the bytes, but parts come out as ESP32-S3 SIMD (`ee.*`) instructions, so the DMCUB's core configuration differs (FLIX or custom options), and there are no symbols. The function that writes the trace buffer (`0xa0000000` literal at `0x600080c4`) is found, but the meaning of trace code `0x16` is not; getting there needs a decoder for this core's configuration.

### HDMI bring-up: REGION4 changes nothing, where this stands (2026-12-16)

- First run of `0092` (inbox 1 at DMCUB `0x80000000` through REGION4, VRAM `+12 MB`): the firmware ran (GPINT answered) and consumed `QUERY_FEATURE_CAPS` in 1 ms, but again wrote one trace entry `0x16` (params 0) and no reply (slot `[0]` unchanged 5 s later). The cache-window explanation of `0091` does not hold either.
- Where this stands. The PSP loads Linux's `dcn_3_1_6_dmcub.bin` at run time and it starts (`SCRATCH0 3`, version `06001900` over GPINT, PHY init traced). Its mailbox no longer sits in memory that HWLibs overwrites. Yet it acts on none of our inbox commands: each one is consumed, traced as `0x16`, and answered with nothing; 0091's pre-placed command even hung it. Something the Linux driver does around the firmware is still missing, and guessing it costs a reboot per try.
- Suggested next step: boot a Linux live USB on this laptop once and read, with amdgpu running the same firmware, the DMCUB window/mailbox registers, `SCRATCH14`, and the trace buffer (`/sys/kernel/debug/dri/*/amdgpu_dm_dmub_tracebuffer`) for commands that work. That turns the guessing into a comparison.

### HDMI bring-up: the cache window is the problem, inbox moves to REGION4 (2026-12-16)

- First run of `0091` (`QUERY_FEATURE_CAPS` in slot 0 before the release), six reloads out of six: the firmware consumed it at once (`rptr 0x40`), never wrote the reply, and stopped answering GPINT right after. In `0090`, commands written after the start read as empty (trace `0x16`) and the firmware lived. So the firmware sees inbox 1 as it was when it first read it and cannot write a reply back. Inbox 1 was in cache window CW4 (REGION3), whereas the trace, which reaches VRAM, goes through REGION5, a plain data region. The GOP keeps its own inbox 1 in REGION4.
- Patch `0092` (kext label `0092`): inbox 1 at DMCUB `0x80000000` and outbox 1 at `0x80002000`, through REGION4, on the same memory (VRAM `+12 MB`). `0091`'s test is dropped. `features.sh on hdmiout` now needs `0092`. sha256 `2252e58bcd0ff2cc7797016645cb515b7827c4d5d11dc18e324c111d155c801d`.

### HDMI bring-up: clean mailbox, still no reply (2026-12-16)

- First run of `0090` (mailbox at VRAM `+12 MB`): the mailbox is no longer overwritten (slot `[40]` kept `10010006 0 0 0`), the firmware answers GPINT and consumes each command in 1 ms, but still writes one trace entry `0x16` with both params 0 per command and never a reply. `QUERY_FEATURE_CAPS` from `L` was unchanged 21 s later, and the 16-byte one sent with `x` unchanged after 100 ms. It behaves as if it read empty (NULL) slots. Its trace writes do reach VRAM.
- Patch `0091` (kext label `0091`): before the release, `QUERY_FEATURE_CAPS` is put in slot 0 and `INBOX1_WPTR` set to `0x40`, so the command is in memory before the firmware ever reads the mailbox; the slot is logged once the firmware has consumed it. sha256 `45cde5e89c4be748724789fa70fbdedbb520bf6ad6497a97bf5c017c578c8612`. `features.sh on hdmiout` now needs `0091`.

### HDMI bring-up: someone else writes the DMUB mailbox (2026-12-16)

- First run of `0089`: with the firmware answering GPINT, `QUERY_FEATURE_CAPS`'s reply was still not in slot `[0]` 7.5 s later. Then `rmb-hdmi=x` wrote `10010006 0 0 0` to slot `[40]` of the mailbox (the PSP staging buffer since `0087`), and the slot read, right after: `0000024e 040c2040 00000250 040c2040 00000252 00000088 000003bc 0` (register/value pairs). Slot `[80]` later held other foreign data. **HWLibs writes that buffer**, so the firmware read garbage instead of our commands (one `0x16` trace entry each, no effect, random hangs) and its replies were overwritten. The VBIOS-reserved 2 MB used in `0080`-`0086` is most likely shared the same way.
- Patch `0090` (kext label `0090`): CW4 (mailbox), CW5/REGION5 (trace) and CW6 (firmware state) move to VRAM `+12 MB`, inside the 16 MB console reservation (`fbrs`) that only the 8 MB console and the hardware cursor (`+15 MB`) use. `features.sh on hdmiout` now needs `0090`. sha256 `d49df5b3a605ca65e9e6055aec2e43e880175a62eafe2c75e1c7899916befff7`.

### HDMI bring-up: the firmware traces each command with code 0x16 and does nothing (2026-12-16)

- First run of `0088`: `DCN_VM_FB_LOCATION f400-f47f`, `FB_OFFSET 3c0`, the same as the MMHUB, and no DCN VM fault. The VRAM search found the firmware's start-up trace exactly where `L` put the trace buffer (`+fc10010`), so the address translation is right. In that boot the firmware ran and its whole trace was readable: 15 start-up entries (main begin; `ed` `17`/`5`; PHY init for PHY 0, 1, 2 and 4; `11`), then **one entry with code `0x16` and both params 0 for each command sent** (`QUERY_FEATURE_CAPS`, `INIT`, `SET_PIXEL_CLOCK`, `STREAM_SETUP`, `ENABLE`). None of them had any effect: the reply was not there 1 ms later, PHYPLL routing stayed 0, `BE_EN 100`. In the `0087` boot the trace never became visible at all; whether the firmware's writes show up varies by boot.
- Patch `0089` (kext label `0089`) adds probes that need no reboot: `rmb-hdmi=m` dumps the mailbox slots as they are now (a late reply would show), `rmb-hdmi=x` sends the command in `rmb-hdmi-cmd="<hex dwords>"` and shows its slot 1 ms and 100 ms later, `rmb-hdmi=r` reads `rmb-hdmi-reg="<register> [count]"`. `features.sh on hdmiout` now needs `0089`. sha256 `a40240111503d79dd62283e5831e2840eb7ca50d1cf1f7f69b4042e5b4801bf6`.

### HDMI bring-up: the firmware's writes do not land where the CPU looks (2026-12-16)

- First run of `0087` (CW4-6 in the PSP staging buffer, VRAM `+0fc00000`): the firmware started and kept running (GPINT answered; `DMCUB_CNTL` back to `1900c6`, i.e. waiting, 24 s later), counting 16 then 17 trace entries. Its trace buffer still read all zero through the carve-out's physical address, both at 13 ms and at 24 s, and `QUERY_FEATURE_CAPS`'s reply never appeared. So the cause is not the VBIOS-reserved 2 MB. The firmware's writes land somewhere other than where the CPU looks, and what it reads from the mailbox may not be our commands either. That would explain every VBIOS command consumed in 1 ms with no effect. The MMHUB is as at boot.
- Patch `0088` (kext label `0088`), read only: `dcnVm` logs DCN's own aperture (`DCN_VM_FB_LOCATION`/`FB_OFFSET`/`AGP`, context 0, default address, fault status and address), which the GOP set and nothing here read before. `sudo nvram rmb-hdmi=s` searches the whole 2 GB carve-out for the firmware's start-up trace entries and logs where they are. `features.sh on hdmiout` now needs `0088`. sha256 `c2658e2712bd0d3e801978ef3451eb32e5ed033bd631e103f75d8267f9f6c530`.

### HDMI bring-up: the firmware's writes to the top 2 MB do not land (2026-12-16)

- First run of `0086`: `L` at 905 s hung at once (GPINT not acked 13 ms after ready; `INT_STATUS 840`). Reloaded with `L` at 1082 s, the firmware answered every watchdog GPINT for 150 s, but its trace buffer read all zero although `OUTBOX0 WPTR` said 15 entries (in `0084` the same entries had data). `QUERY_FEATURE_CAPS`'s reply has never appeared since `0080`. `h`'s first command, `TRANSMITTER_CONTROL INIT`, was not consumed (`INT_STATUS 70`): the firmware's main loop had stopped taking inbox commands while its GPINT interrupt still ran. No fault address, no MMHUB fault, `OUTBOX1` empty.
- Reading: the firmware's writes to the 2 MB the VBIOS reserves at the top of VRAM (CW4-6 since `0080`, the GOP's buffers) do not land, and a write that never completes would stop the main loop. Part of the same 2 MB reads `ffffffff` from the CPU, so it is a protected range.
- Patch `0087` (kext label `0087`): CW4 (mailbox), CW5/REGION5 (trace, outbox 0) and CW6 (firmware state) move to HWLibs' PSP staging buffer (the address of the PSP load, VRAM `+0fc00000`; at least `0x41300` bytes and free once the image is in the TMR). CW3 (VBIOS, read only) stays. `features.sh on hdmiout` now needs `0087`. sha256 `cd0365377ad4dd56d91fe83ac500974946bc571fb859b837323e809978d2185d`.

### HDMI bring-up: a watchdog on the Linux firmware (2026-12-16)

- `0085`'s hang decoded: `DMCUB_INTERRUPT_STATUS 70` = inbox 1 ready/done and outbox 0 ready pending, so the firmware had stopped serving its inbox.
- Patch `0086` (kext label `0086`): while the Linux firmware runs, every 500 ms the driver drains `OUTBOX1` (the firmware's notifications, which Linux reads from its outbox interrupt and we never read; they are logged) and pings the firmware with GPINT `GET_FW_VERSION` (2 ms limit). The first time the ping is not answered, the log gets how long after `L` it happened, the HPD sense of HPD0-4, `fwDiag` and the trace buffer; the firmware is then marked stuck. `fwDiag` now decodes `INTERRUPT_STATUS` and shows `OUTBOX1`. `features.sh on hdmiout` now needs `0086`. sha256 `d61fce81100fa0379f1544f10c8dabd70f0364b60ead45d9227d3c2722b47376`.

### HDMI bring-up: without the VBIOSSMC messages the firmware still hangs (2026-12-16)

- First run of `0085` (`L` 133 s after boot, no VBIOSSMC messages, boot options `0xc0`): GPINT `GET_FW_VERSION` acked (`06001900`) and `QUERY_FEATURE_CAPS` consumed in 1 ms. Its reply came back unchanged, `ret_status` still 1 (Linux takes the reply only once the firmware has cleared it), so the firmware did not answer it. One more trace entry (code `16`) followed about 4 ms later. Five seconds later `TRANSMITTER_CONTROL INIT` was not consumed and GPINT was no longer acked: the firmware had hung on its own, so the mailbox collision was not the cause.
- `fwDiag` at the hang: no fault address (undefined address, instruction fetch and data write all 0), `SEC_CNTL 2000`, `DMCUB_INTERRUPT_STATUS` 40 after `L`, then 70; `SCRATCH4` moving (`20e001d` -> `20f001f` -> `30f001f`); VBIOSSMC idle (response 1). `DMCUB_CNTL 900c6` while the firmware still answered, so that bit says nothing about a hang.
- The firmware runs, but nothing shows it carrying out a command, and it stops answering within seconds to minutes. Linux brings up the rest of DC (DCCG, DIO, clock manager, HPD/outbox handling) around it. That is the next thing to compare.

### HDMI bring-up: L as Linux brings the firmware up, firmware diagnostics (2026-12-16)

- Patch `0085` (kext label `0085`), against Linux `amdgpu_dm_dmub.c` (`dm_dmub_hw_init`) and `dmub_dcn31.c`:
  - no VBIOSSMC messages after the release any more. `0080`-`0084` sent `DisallowZstatesEntry` (answered `0xfe`) and `SetDisplayIdleOptimizations(0)` 5 ms after it, while the firmware starts and may use the same mailbox; `vbiosSmcSend` clears the response register first. Linux sends neither at that point. This is a candidate for the random hangs;
  - boot options as Linux gives DCN 3.1.6: `enable_dpia` (bit 7), plus `z10_disable` (bit 6) kept for the eDP; no `skip_phy_init_panel_sequence` (bit 5);
  - `fwDiag`, as `dmub_dcn31_get_diagnostic_data`: CNTL/CNTL2, SEC_CNTL, INTERRUPT_STATUS, TIMER, GPINT, the three fault addresses, inbox 1, SCRATCH0-15 and the VBIOSSMC mailbox. Logged after `L`, on `rmb-hdmi=f` and whenever a command is not consumed.
- `features.sh on hdmiout` now needs `0085`. sha256 `58383d8d6741858a4cd1d367c52812b1b6b62d4cf1b6db5480ec7d6b401637da`.

### HDMI bring-up: the Linux firmware hangs at random points (2026-12-16)

- First run of `0084` (`L` 97 s after boot): PSP load and release as before (`SCRATCH0 3` at once), but the firmware stopped answering right after it started. GPINT `GET_FW_VERSION` was not acked, `QUERY_FEATURE_CAPS` and later `TRANSMITTER_CONTROL INIT` were not consumed, and `DMCUB_CNTL` read `900c6` (busy). Its trace buffer held 15 start-up entries and nothing after: code `1` (main begin), `ed` (`17`, `5`), then four `ea`/`eb`/`ec` groups with `p0` = 0, 1, 2, 4 (PHY A, B, C, E; `ec` `p0` = `a`, `0`, `6`, `6`), then `11`.
- Across runs the same firmware hung in `SET_PIXEL_CLOCK` (`0081`), right after start (`0084`), or not at all (`0080`, `0082`, `0083`). It waits on something that is sometimes not there; the next step is to read the DMCUB fault addresses and program counter when it stops.

### HDMI bring-up: the Linux firmware answers, its SET_PIXEL_CLOCK touches no DCCG register (2026-12-16)

- First run of `0083` (`L`, `h`, `f`): GPINT `GET_FW_VERSION` answers `06001900`, so the Linux firmware is alive and answers GPINT. After `SET_PIXEL_CLOCK`, `OTG0/1_PHYPLL_PIXEL_RATE_CNTL` and `PHYPLLA/B_PIXCLK_RESYNC_CNTL` are all still 0. With DP DTO1 off, OTG1 runs at 1200.35 MHz (485 frames/s). `DIG_CLOCK_PATTERN 0x1F` and the `DIG_START` pulse took (`CLKPAT 1f`); `BE_EN` stays 100. `OUTBOX0 WPTR` grows by one 16-byte trace entry per VBIOS command.
- Patch `0084` (kext label `0084`): logs the firmware's trace buffer (header, then the last 48 entries up to `OUTBOX0 WPTR`) after `L`, after the enable and on `rmb-hdmi=f`. Read only. sha256 `da0577034e2fa44a2171cd02519ef5a0897aa9c6b856c744a01389dc0cd882d7`. `features.sh on hdmiout` now needs `0084`.

### HDMI bring-up: checked against Linux source, clock and DIG diagnostics (2026-12-16)

- Read from Linux master (`command_table2.c`, `dce_clock_source.c`, `dcn31_dccg.c`, `dcn30_dio_stream_encoder.c`, `dcn10_link_encoder.c`, `link_hwss_dio.c`, `dcn316_resource.c`, `dcn_3_1_6` registers): every field of `SET_PIXEL_CLOCK`, `DIGX_ENCODER_CONTROL` and `DIG1_TRANSMITTER_CONTROL` now matches what Linux sends. The 610M VBIOS has no DIG or pixel-clock ATOM tables, so Linux takes the fallback paths (encoder v1.5, transmitter v1.7, pixel clock v1.7) with `dmub_command_table`, which `dcn316` sets. `dcn31_program_pix_clk` only clears `PIPE_DTO_SRC_SEL` for TMDS. Linux never writes `OTGn_PHYPLL_PIXEL_RATE_CNTL`, `DIG_ENABLE` or `DIG_SYMCLK_FE_ON`: the firmware's commands own them.
- `PIXEL_RATE 8000c000` after `0082`'s enable had `OTG1_DIO_FIFO_ERROR` (bits 14-15) set.
- Patch `0083` (kext label `0083`): logs OTG1 `PIXEL_RATE_CNTL`, OTG0/1 `PHYPLL_PIXEL_RATE_CNTL` (`0x143`/`0x147`), `PHYPLLA/B_PIXCLK_RESYNC_CNTL` (`0x100`/`0x101`), DIG1 FE/BE/BE_EN/CLOCK_PATTERN, `OUTBOX0` and `SCRATCH0/7` after each firmware step. After `STREAM_SETUP` it does what Linux's `enc3_stream_encoder_hdmi_set_stream_attribute` does itself under `avoid_vbios_exec_table` (`DIG_CLOCK_PATTERN 0x1F`, `DIG_START` pulse). It measures OTG1's pixel clock over 1 s after the enable and asks the firmware's version over GPINT after `L`. `sudo nvram rmb-hdmi=f` gives the same on request. `features.sh on hdmiout` now needs `0083`. sha256 `19175d86b47fcae63a76355d424f25aece97859e3c83de3c6b86fb0845aa04a9`.

### HDMI bring-up: PHY B INIT and SET_PIXEL_CLOCK taken, OTG1 on the wrong clock (2026-12-16)

- First run of `0082` (`L`, then `h` 6 s later): `TRANSMITTER_CONTROL INIT` and then `SET_PIXEL_CLOCK` were each consumed in 1 ms, with no hang this time. `STREAM_SETUP` (8 bpc) and `TRANSMITTER_CONTROL ENABLE` (DIGB, connector `0x0c`) were also consumed in 1 ms. DIG1 still shows `BE_EN 100` (no `DIG_ENABLE`), `FIFO 0`, and FE without `SYMCLK_FE_ON`. The Xiaomi's HPD keeps cycling (no signal).
- With DP DTO1 off (`PIXEL_RATE 8000c000`), OTG1 counts **484.8 frames/s** (two read-only censuses 4.0 s apart, 1940 frames), which at 2200x1125 is a 1200 MHz pixel clock: twice DPREFCLK, not the 148.5 MHz of PHY PLL B. OTG1's pixel source with the DTO off is therefore not PHY PLL B; how DCN 3.1 routes a PHY PLL to an OTG for TMDS has to be read from Linux (`dcn31_program_pix_clk`, the DCCG) before the next patch.

### HDMI bring-up: the Linux firmware now acts on SET_PIXEL_CLOCK, and hangs in it (2026-12-16)

- First run of `0081` (`L`, then `h` 5 s later): the same `SET_PIXEL_CLOCK` as in `0080`'s run was **not consumed**. `rptr` stayed at `0x40` for over 20 s and `DMCUB_CNTL` went from `1900c6` to `900c6` (bit 20 clear: the DMCUB is no longer waiting). The firmware is executing the command and stuck in it, most likely waiting for PHY PLL B on a PHY nobody initialised. The eDP kept running.
- Patch `0082` (kext label `0082`): step 0 sends `DIG1_TRANSMITTER_CONTROL INIT` (action 7) to UNIPHY B, as Linux `dcn10_link_encoder_hw_init` does for every link encoder at load (engine unknown, signal none, 4 lanes, HPD2, connector `0x0c`), and stops if it is not consumed. `rmb-hdmi=L` can now run again after a hang (stop, PSP reload; `rmb-hdmi=0` first if pipe 1 was touched). `features.sh on hdmiout` now needs `0082`. sha256 `9ff8004d653424b030d28e3d229ce55d62be6dbe604ee16c7f27a7c348c9421c`, staged in `~/Radeon610M-kexts/0082`.

### HDMI bring-up: TMDS parameters as Linux sends them (2026-12-16)

- First `rmb-hdmi=h` on the Linux firmware (after `L`): all seven steps, each VBIOS command consumed in 1 ms, OTG1 at 1080p on DP DTO1 (6 frames in 100 ms), DIG1 `BE_EN 100`; the Xiaomi stayed without signal and its HPD kept dropping every ~6.5 s, as it does with no signal at all.
- Patch `0081` (kext label `0081`), against Linux `command_table2.c` and `dccg31`:
  - after `SET_PIXEL_CLOCK` the driver, not the firmware, takes the OTG off its DP DTO for a TMDS signal (`DP_DTO_ENABLE 0`, `PIPE_DTO_SRC_SEL 0`), so OTG1 runs on PHY PLL B. `0075`-`0080` left the DTO on, so the unchanged `PIXEL_RATE` was not proof the firmware ignored the command. Step 2b now does it, and step 5's frame count shows whether the PLL runs;
  - `DIGX_ENCODER_CONTROL STREAM_SETUP`: `bitpercolor` = `PANEL_8BIT_PER_COLOR` (2), was 0;
  - `DIG1_TRANSMITTER_CONTROL`: `digfe_sel` = DIGB (2) and `connobj_id` = HDMI type A (`0x0c`; VBIOS path 1 is connector `0x330c` on encoder `0x221e`, UNIPHY link B), both were 0.
- `features.sh on hdmiout` now needs `0081`. Built from the full series (sha256 `c1c321fcaf5b5ffb31b79865837d44405c3cbe44639c1097d2538081a1df4c12`), staged in `~/Radeon610M-kexts/0081`. Test: reboot, `rmb-hdmi=L`, then `rmb-hdmi=h`.

### HDMI bring-up: Linux's DMCUB firmware runs (2026-12-16)

- First run of `0080` (`rmb-hdmi=L`, 185 s after boot): the GOP's DMCUB stopped (`STOP_FW` answered `deaddead` in 15 us). The PSP took `LOAD_IP_FW` type 35 (`dcn_3_1_6_dmcub`, `0x34910` bytes through the staging buffer `f4_0fc00000`): TOS status 0. The PSP set CW0 itself to the new code in our TMR (physical `43f700000`, top `3470f` = Linux's `0x34710` bytes of code) and CW1 to `43f734800` (`0xcb8f0`). After the windows, mailboxes and boot options (`SCRATCH14 = 0x60`) and the release, `SCRATCH0` read **3** (`dal_fw` + `mailbox_rdy`) within 5 ms: the Linux firmware runs. Inbox 1 now sits in CW4 (`64000000`).
- `QUERY_FEATURE_CAPS` with `ret_status` was consumed in 1 ms, but the reply came back unchanged (all zero after the header); not conclusive.
- VBIOSSMC `DisallowZstatesEntry` (`0x16`) answered `0xfe` (unknown command, so the message number differs on this SMU); `SetDisplayIdleOptimizations(0)` answered 1. Z10 is still off through the boot option.
- The eDP kept running (OTG0 unchanged), and no errors appeared in the log afterwards.

### HDMI bring-up: Linux's DMCUB firmware on request (2026-12-16)

- **First build of `0080` did not boot** (13:17 and 13:18, both `[PPLIB] Failed to send PPLIB IRI to Accelerator` in `AmdPowerPlayHelper::powerUp` from `enableController`): `pspLoadIpFw` sat inside `firmware.cpp`'s anonymous namespace, so the kext had an undefined symbol, did not load, and the AMD framebuffer ran without the `gopfb` hooks. `ld -kext` accepts undefined symbols, so the build looked clean. Fixed (the function is outside the namespace; the kext's undefined symbols are again exactly `0079`'s), and `build-mac.sh` now fails when the kext has an undefined symbol not listed in `setup/kext-undefined.txt`. The user booted from the USB EFI meanwhile.
- Patch `0080` (kext label `0080`): `sudo nvram rmb-hdmi=L` (once per boot) stops the GOP's DMCUB, has the PSP load the Linux `dcn_3_1_6_dmcub.bin` the kext embeds (`LOAD_IP_FW`, HWLibs type 35, sent through HWLibs' own `_psp_cmd_km_submit` with the request laid out as its `_psp_np_fw_load` does), sets up the windows and mailboxes as Linux `dmub_srv_hw_init` does in the 2 MB the VBIOS reserves at the top of VRAM (CW3 VBIOS, CW4 mailbox, CW5/REGION5 trace buffer, CW6 firmware state), sets boot options `z10_disable` + `skip_phy_init_panel_sequence`, releases the DMCUB, sends the VBIOSSMC Z-state messages, waits for `dal_fw` + `mailbox_rdy` and asks `QUERY_FEATURE_CAPS`. Every step is logged (`hdmiout: L`); it stops at the first failure. Then `rmb-hdmi=h` uses the new inbox.
- **Writes to the DMCUB and the PSP.** If something goes wrong the eDP may flicker, go black or freeze until a reboot; if the PSP refuses the image the DMCUB stays in reset (the eDP's scanout does not need it, but this is untested). A reboot brings the GOP's firmware back. `features.sh on hdmiout` now needs `0080`. Built from the full series (sha256 `73e99398285705606ba034e762ed13ac4bdea217878567ba5c52e8b24bc7afc2`, rebuilt after two fixes: the symbol above, and the image check, which looked for `$PS1` at offset 0 when AMD's PSP header has a 16-byte id first and `$PS1` at `+0x10` (the second build refused `L` there, before writing anything)), staged in `~/Radeon610M-kexts/0080`. **Not run on the hardware yet.**

### HDMI bring-up: the GOP's DMCUB firmware cannot be read by the CPU (2026-12-16)

- First run of `0079`: CW0 (code, DMCUB `60000000-6002608f`) and CW1 (data, `61000000-610d9f6f`) point at physical `43ffb0000` / `43ffd6100`, the last ~320 KB of the carve-out (VRAM `+7ffb0000`), above the TMR this driver gives the PSP (`43f400000`, `0xa00000`) and above inbox 1 (`43fe00000`, readable). Every CW0 dword reads `ffffffff`, and no `DMUB` metadata block is found in CW0 or CW1: the region is closed to the CPU (likely protected by the PSP), so the running firmware cannot be compared with the Linux blob.
- `DMCUB_SCRATCH0-15`: `2 6000940 0 0 d0018 0 4b0 1 0 0 1 0 80000000 0 0 0`. `SCRATCH14` (boot options) is 0, where Linux sets bits such as `0x680`. `SCRATCH1 = 06000940` has the format of a DMUB version (Linux's blob is `06001900`), which would make the GOP's firmware an older build, but that reading of `SCRATCH1` is not confirmed.
- `0079` bug: the kext embeds the DMCUB blob without its 0x100-byte amdgpu header (it starts at the PSP header `$PS1`), so the header fields were read wrong and the CW0 comparison was skipped. The comparison could not have run anyway (CW0 unreadable); the Linux blob's metadata was still found (`fw_version 06001900`, `dal_fw 1`).
- Next step proposed: let the PSP load the Linux `dcn_3_1_6_dmcub.bin` at stage 3 (today `firmware.cpp` skips firmware type 35 at stage 3 on purpose) and bring the DMCUB up as `dmub_srv` does, then send the VBIOS commands again.

### HDMI bring-up: the GOP lights the eDP without DMUB, which firmware runs? (2026-12-16)

- First run of `0078` (start of boot, before any request): the GOP left 15 commands in inbox 1, all VBIOS (type 128) with sub types Linux does not define: 12 (no payload), 10 (`0x5000`, then `0x6000`/`0x6800`/`0x7000` three times), 14 (`0xff`, `900`), 6 (`0,1` then `0,0`), 16 (`0x4c00`, `0x5000`). No `SET_PIXEL_CLOCK`, `DIGX_ENCODER_CONTROL` or `TRANSMITTER_CONTROL`. The VBIOS (`102-MENDOCINO-006`) has only 8 ATOM command tables, none of them for the DIG or the pixel clock. So the GOP programs the eDP's PHY itself, and the firmware it started takes Linux-format commands and ignores them (`0077`: consumed in 1 ms, no effect; `QUERY_FEATURE_CAPS` came back as sent).
- DIG0 (eDP, lit) against DIG1: `FE_CNTL` `1000000` (OTG0, `SYMCLK_FE_ON`) / `0`, `BE_CNTL` `100` / `10000`, `BE_EN` `101` (`DIG_ENABLE`, `SYMCLK_BE_ON`) / `100`, FIFO `22098000` / `0`, `CLOCK_PATTERN` `1f` / `63`. LINKA and PHYASYMCLK read 0 with the eDP lit: those addresses say nothing here, and `PHYBSYMCLK 0` was no sign of PHY B being off.
- Patch `0079` (kext label `0079`), read only, at start and on `sudo nvram rmb-hdmi=v`: maps the running DMCUB's CW0 (code, `0x26090` bytes) and CW1 (data), looks for the `DMUB` metadata block (`fw_version`, `dal_fw`, region sizes), compares CW0 with the code of the Linux `dcn_3_1_6_dmcub.bin` the kext embeds (`ucode_version 06001900`, `0x34710` bytes), and logs `DMCUB_SCRATCH0-15`. `features.sh on hdmiout` now needs `0079`. Built from the full series (sha256 `e036179b26028b1a35617375070b52dfe67a6a4fae72e146a62a08eba412efd3`), staged in `~/Radeon610M-kexts/0079`.

### HDMI bring-up: the firmware takes our VBIOS commands but does nothing (2026-12-16)

- First run of `0077` (`rmb-hdmi=h`, Xiaomi P24FBA-RAGL, 1920x1080 at 148.5 MHz): all seven steps logged. OTG1 ran on DP DTO1 (7 frames in 100 ms), OPP1 + DPG and ODM1 -> OPP1 were set, DIG1 FE was on OTG1. `SET_PIXEL_CLOCK`, `DIGX_ENCODER_CONTROL STREAM_SETUP` and `DIG1_TRANSMITTER_CONTROL ENABLE` were each consumed in 1 ms, but nothing changed: OTG1 `PIXEL_RATE` stayed `8000c090` (still on the DTO), DIG1 `BE_EN 100`, `CLKPAT 63`, `PHYBSYMCLK 0`. The monitor said "no signal"; its HPD dropped and came back every ~6.5 s and the EDID stopped answering after ~50 s.
- The kernel panics that day (11:27 and 11:47, and one the evening before, before any HDMI code) are all the same NULL dereference in `AirportMtkBtPatcher` 2.4.3 (`newHostDeviceRequest + 0x2d4`, `CR2 0x1f8`, from `bluetoothd`); the 11:47 one came in a boot where pipe 1 was never touched. Not this driver.
- Patch `0078` (kext label `0078`), read only: at the first poll it keeps `INBOX1_WPTR` and logs the GOP's own inbox-1 commands (slots `[0, WPTR)`: 12 or 15 in recent boots) with their headers decoded, then the DIG0 (eDP) and DIG1 blocks and LINKA/B, PHYA/B SYMCLK. Again on `sudo nvram rmb-hdmi=g`. `features.sh on hdmiout` now needs `0078`. Built from the full series (sha256 `8341023d821f47a59f1e643bcbe8714d7390d714beb167b13290129aa24c1616`), staged in `~/Radeon610M-kexts/0078`.

### HDMI bring-up: the DMUB ping is let through (2026-12-16)

- First run of `0076` (`rmb-hdmi=p`): inbox 1 found in DMCUB region 4 (region size `0x10000`, MC `f47fe00000` = VRAM `+7fe00000`, physical `43fe00000`) and mapped; `QUERY_FEATURE_CAPS` written at `[3c0]`. The stage-3 filter then dropped the `INBOX1_WPTR` write (`dropped write 3696 = 400`): the ping never opened the filter (enable and disable do). The firmware never saw the command; the 500 ms wait marked DMUB as stuck for that boot. A driver bug, not a firmware answer.
- Patch `0077` (kext label `0077`): the ping opens the filter for its two commands; every command reads `WPTR` back and, if the write did not land, says so instead of blocking DMUB for the boot. `features.sh on hdmiout` now needs `0077`. sha256 `0932aa028b805948e193c37101b7a65eef9a9db3fd17e40fd1f141d25258e97d`, staged in `~/Radeon610M-kexts/0077`.
- HPD1 was 0 for the whole boot (no HDMI sink seen).

### HDMI bring-up: the DMUB inbox is where the GOP left it (2026-12-16)

- First run of `0075` on the V14 G4 AMN (`rmb-hdmi=p`): kext `0075` loaded, `hdmiout` armed. The firmware the GOP started keeps inbox 1 at DMCUB `0x80000000`, size `0x2000`, `rptr = wptr = 0x3c0` (15 commands sent by the GOP, all consumed), so the ring is in use. That address is DMCUB **region 4**, not CW4 where Linux puts it, so `0075` found no window and sent nothing (no write).
- Patch `0076` (kext label `0076`): the ring lookup also checks regions 4 and 5 (fixed bases `0x80000000` / `0xA0000000`, `REGION4/5_OFFSET` = MC address, `TOP` = size - 1), and puts back the `0x60000000` that the 29-bit CW registers leave out. `features.sh on hdmiout` now needs `0076`. Built from the full series (sha256 `e4ce3ce57447a676e04d56c1c34f9db181db9444aa3ad3f982f5c35b3248ae8a`), staged in `~/Radeon610M-kexts/0076`.
- Also seen: HPD1 went down 2 s after `hdmiout` was armed and stayed down (the monitor is in standby or unplugged); `h`/`d` refuse while HPD1 is 0.

### HDMI bring-up: pipe 1 and PHY B on request, test pattern (2026-12-16)

- Patch `0075` (kext label `0075`), boot-arg `-rmbhdmiout` (`installer/features.sh on hdmiout`; it also runs the `0073`/`0074` log): nothing is written at boot. Requests come at run time through NVRAM, read every 500 ms; each new value runs once, a value already there at boot is ignored:
  - `sudo nvram rmb-hdmi=c`: census, read only (DMCUB state and inbox 1, OTG0/OTG1, ODM1, VTG1, OPP1, DIG1);
  - `sudo nvram rmb-hdmi=p`: census plus two DMUB queries (`QUERY_FEATURE_CAPS`, VBIOS `QUERY_DP_ALT` phy 2), to see whether the firmware the GOP started answers us;
  - `sudo nvram rmb-hdmi=h`: lights the HDMI port at the EDID's preferred timing (up to 165 MHz, progressive) with the DPG's colour squares; `=d` does the same in DVI mode;
  - `sudo nvram rmb-hdmi=0`: turns it off again.
- The DMCUB the GOP started is still running at stage 3 (`DMCUB_CNTL 1900c6`, `SCRATCH0 2` = mailbox ready). Its inbox 1 ring is found through the cache window that holds `INBOX1_BASE` and written through an uncached mapping of the carve-out's physical address.
- The enable follows Linux for a new TMDS stream without a plane (`dcn20_enable_stream_timing`, `optc31_enable_crtc`, `link_set_dpms_on`, `enable_link_hdmi`) on OTG1 -> ODM1 -> OPP1 -> DIG1 -> UNIPHY B: OTG1 first on DP DTO1 (on the 680M the firmware hung on an HDMI pixel clock for an OTG with no running clock), VBIOS `SET_PIXEL_CLOCK` (PLL 21, CRTC2), OTG1 timing, OPP1 + DPG, OTG1 on, DIG1 FE/BE + VBIOS `DIGX_ENCODER_CONTROL` + HDMI packets, VBIOS `DIG1_TRANSMITTER_CONTROL ENABLE` (UNIPHY B, HPD2). It logs every step (`hdmiout:` in `/private/var/log/rmb-msgbuf.log`) and stops at the first failure.
- The stage-3 write filter lets through only pipe 1's registers, and only while a request runs; PHY B's own registers stay untouched (the firmware owns them).
- Built from the full series (`build-mac.sh`, sha256 `6aeedcdf1b8ee067b6c30cc601f0514dbcaebd602695ad44f15fe7e15d9609e0`), staged in `~/Radeon610M-kexts/0075`. **Not tested on the hardware yet.**

### HDMI research: hotplug and EDID work on the HDMI port (2026-12-16)

- The external HDMI port is not driven yet (fb1/fb2 stay offline stubs); these two patches only find out what the hardware gives us. Both need `-rmbhdmidiag` (`installer/features.sh on hdmidiag`).
- VBIOS display object table (ATOM `displayobjectinfo` v1.4, from the `ATY,bin_image` in the config): eDP on UNIPHY A (HPD pin 1, DDC `0x90`), **HDMI type A on UNIPHY B (HPD pin 2 = HPD1, DDC `0x91` = `DC_GPIO_DDC2`)**, DisplayPort on UNIPHY C (HPD 3) and UNIPHY E (HPD 4).
- Patch `0073` (kext label `0073`), read only: logs HPD0-4 `INT_STATUS`/`CONTROL`, `DC_GPIO_HPD`, `DC_GPIO_DDC2`, DIG0-4 `FE/BE_CNTL`, `DIO_LINKA-F_CNTL` and the PHY symclk controls once, then every 500 ms the HPD sense bits. On the V14 G4 AMN: all HPD blocks enabled by the firmware, **HPD1 goes 0 -> 1 when the HDMI cable is plugged in and back on unplug**, DIG0 drives the eDP from OTG0, DIG1-4 are free, PHY B is off.
- Patch `0074` (kext label `0074`): when HPD1 is up at start or comes up, the EDID is read 1 s later over `DC_GPIO_DDC2` with a software I2C master (Linux `dce_i2c_sw.c`; the stage-3 filter lets only `0x5d94-0x5d96` through, restored afterwards) and logged as hex plus vendor, name and preferred timing. Tested with a Xiaomi P24FBA-RAGL: `header ok, checksum ok, vendor XMI product b016, "P24FBA-RAGL", 1 extension(s); preferred 1920x1080, total 2200x1125, pixel clock 148500 kHz (60.00 Hz)`, read at boot and after each of two re-plugs.
- `installer/features.sh`: new feature `hdmidiag` (`-rmbhdmidiag`, kext 0074).
- Next: drive PHY B / DIG1 in TMDS mode with OTG1 and a second pipe, first with a solid colour, then fb1.

### CPU power: CPPC + EPP profile at every boot (2026-12-16)

- `power-mendocino.sh cppc-on --epp N`: any EPP value 0..255 instead of one of the four profiles (the runner uses `mendocino-pmctl --cppc-epp N`). Test laptop now on **EPP 224**, between `balanced-efficiency` (192) and `efficiency` (255, too sluggish to open apps): `EPP profile EPP 224 (224) applied`, 8/8 threads.
- MendocinoPowerManagement leaves the P-states alone; without CPPC the processor runs the firmware's policy (boost on). Its CPPC user client (`-rmbcppc-epp`) can switch the 7520U to CPPC autonomous mode (write-once `ENABLE`, min 16, max 166, desired 0) and set the energy/performance preference (EPP).
- `installer/power-mendocino.sh cppc-on [--profile efficiency|balanced-efficiency|balanced|performance]` adds `-rmbcppc-epp` (`features.sh on cppc`) and a LaunchDaemon (`com.local.mendocino-cppc`, log `/var/log/mendocino-cppc.log`) that runs `mendocino-pmctl --cppc-auto` and `--cppc-profile P` at boot and re-applies P when the CPU reports another EPP (firmware restores it on a wake). `cppc-off` removes both; `cppc-status` shows what the CPU reports.
- `installer/features.sh`: new feature `cppc` (`-rmbcppc-epp`).
- `--cppc-auto` only acts with a root-owned opt-in marker (`/Library/PrivilegedHelperTools/com.hkvm.mendocino-telemetry/enable-cppc-auto`) and only on the exact values seen on the HP the module comes from; `cppc-on` writes the marker, `cppc-off` removes it.
- **On the Lenovo V14 G4 AMN (Tahoe 26.7.3):** the same capabilities as the HP (highest 166, nominal 106, lowest-nonlinear 42, lowest 16; disabled request `0xfff0`). `cppc-auto: verified 8/8 ENABLE=1 min=16 max=166 desired=0 EPP=128`, then `balanced-efficiency` applied: EPP 192 on all 8 threads, C2 idle still on.

### Hardware video on by default (2026-12-16)

- Patch `0072` (kext label `0072`): with none of the step boot-args (`-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbvcnagp -rmbmmhubcfg`) and no `-rmbnovcn`, the kext runs step 6: H.264/HEVC decode and H.264 encode on VCN. Giving any step boot-arg explicitly makes the boot-args choose, as before. **`-rmbnovcn` turns hardware video off.** Boot log: `vcnfw: hardware video on by default ...`.
- `installer/install-610m.sh` (`--apply` and `--update`) sets `gvaForceAMDKE` in `/Library/Preferences/com.apple.AppleGVA` for all users, so apps use the AMD decoder/encoder on a MacBookPro SMBIOS (checked: decode stays on the hardware with only this system-wide preference).
- `installer/vcn-test.sh default` removes the step boot-args (kext default); `disable` now adds `-rmbnovcn`.
- Test laptop: kext `0072` installed, boot-args back to the default (no VCN step boot-args).

### Hardware video: H.264/HEVC decode and H.264 encode work, no longer experimental (2026-12-16)

- On the Tahoe 26.7.3 test laptop (Lenovo V14 G4 AMN, kext `0071`, `installer/vcn-test.sh` step 6), VideoToolbox uses the 610M's VCN 3.1.1 for:
  - **decode, H.264 and HEVC**: 120 of 120 frames of the 1280x720 test clips identical to the drawn picture, on several boots;
  - **encode, H.264**: 120 of 120 frames, read back correctly (3 frames with a slight difference next to the moving bar, encoder quality at a very low bitrate).
- No MM hub VM fault and no GPU restart in any of those runs. If VCN ever hangs, the hang guard (`0064`, `0070`) completes the leftover decode and encode jobs, so it costs one GPU restart, and video falls back to software until the next boot.
- Still opt-in, like every boot-arg of this driver: `bash installer/vcn-test.sh enable --step 6`, and on a MacBookPro SMBIOS `defaults write com.apple.AppleGVA gvaForceAMDKE -bool YES`. VP9 and AV1 stay in software (Apple's VCN path has no decoder for them). Not measured yet: long playback, sleep/wake with video playing, 4K.

### Hardware video encode works (2026-12-16)

- One H.264 encode of the 1280x720 test clip with the hardware encoder required (`vt-decode-test encode`, kext `0071`): VideoToolbox used VCN (`VCN2Enc` channel, fence GPU `ffbfe40240`), 120 of 120 frames in 0.71 s, 0 errors, no GPU restart. Decoding the result back: 117 frames match the drawn picture; frames 23, 55 and 87 (every 32nd) differ in one column of sample points next to the moving bar, which looks like encoder quality on this very compressible clip (28 KB for 2 s; the software-encoded clip is 60 KB), not corruption.
- `vt-decode-test`: `VTLIST=1` lists the frames that differ.

### Hardware cursor, quieter disk log, VCN probes on demand; feature switch (2026-12-16)

- Research first: on Tahoe x86 the display pipe advertises only `DisplayPipeSupported` and `TransactionsSupported` (`IOAccelDisplayPipeCapabilities`, the only two keys in the whole kernel collection). WindowServer always sends one composited full-screen surface per transaction, as on real Intel Macs with AMD GPUs, so video overlay planes are not reachable through the driver. The hardware cursor is: `IOFBCursorInfo` was empty, so every mouse move made WindowServer recomposite.
- Patch `0071` (kext label `0071`):
  - **`-rmbhwcursor`**, off by default: hardware cursor on fb0. IOGraphics' `IOFramebuffer::convertCursorImage` (resolved from IOGraphicsFamily, which is only read) fills a 256x256 un-premultiplied ARGB image in VRAM at +15 MB (inside the 16 MB console reservation); the HUBP0 cursor block and DPP0 `CNVC_CUR0_CURSOR0_CONTROL` are programmed as Linux `hubp2_cursor_set_attributes` / `_set_position`. Cursors with inverting pixels stay in software. Log: `hwcursor:` (the first images read back CONTROL, SIZE, ADDR and the cursor memory power state).
  - disklog leaves out Wi-Fi lines (about 3/4 of the 308 KB/min) unless they also carry this kext's or a panic's text; `-rmbwifilog` keeps them. The heartbeat counts what was left out.
  - The VCN probes of `0061`-`0068` run only with `-rmbvcndiag`.
- `installer/features.sh status|on|off|restore` turns `hwcursor`, `vcndiag`, `wifilog`, `hibernate` and `gopflip` on or off in the boot-args, with a backup, and installs a newer staged kext first when a feature needs it.
- `tools/morning-check.sh [--encode]`: kext, boot-args, cursor, disk log, CPU idle module, decode test (and optionally one encode), power draw on battery.
- **On the hardware** (Tahoe 26.7.3, Lenovo V14 G4 AMN): `convertCursorImage` found, `IOFBCursorInfo` filled, cursor images converted (8x8, 32x64), registers read back as written (`CONTROL 4000301`, `SIZE 200040`, DPP `CUR0_MODE 3`); the cursor looks and moves normally. The disk log left out 557 KB of Wi-Fi lines in the first minute. The CPU idle module ran in C2 on the same boots (`mode=c2-systemio`, no fallback).

### CPU power module: MendocinoPowerManagement (2026-12-16)

- Imported from [RLuf/hackintosh-radeon-610m-sequoia](https://github.com/RLuf/hackintosh-radeon-610m-sequoia) commit `9221a35`: the GPL-2.0 source of HarveyYasuo's MendocinoPowerManagement 0.4.2 (CPU idle C1 MWAIT / C2 SystemIO and manual CPPC/EPP for the Ryzen 5 7520U) in `third_party/mendocino/`, unchanged.
- That commit's installer pins the kext to Darwin 24.6.0 (Sequoia). XNU's `pmDispatch` ABI header (`osfmk/i386/pmCPU.h`, `PM_DISPATCH_VERSION 102`) is identical in xnu-11417.140.69 and xnu-12377.121.6 (Tahoe), so here it loads from 24.6.0 up.
- It and AMDRyzenCPUPowerManagement both call `pmKextRegister` with a dispatch table; XNU panics on the second ("Attempt to re-register power management interface"). New `installer/power-mendocino.sh enable|disable|restore` switches between them: MendocinoPowerManagement after Lilu, AMDRyzenCPUPowerManagement and SMCAMDProcessor disabled, idle boot-arg `-rmbpmidle-c1` (or `--mode c2|hlt`); config backup in `~/Radeon610M-backup/power-*`.
- On the Tahoe test laptop (26.7.3, C1, together with kext `0070`): the first boot showed `state=pending`, because the plugin's Lilu configuration allowed Sequoia only; with the maximum kernel set to Tahoe (the one local change), `mendocino-pmctl` reports `state=registered mode=c1-mwait ABI=102 dispatch=1 owns=1 CPUs=8`, MWAIT entries rising on all 8 threads, no fallback, no panic.
- Kext `0070` on the same boot: `vcnguard: on (3/3 VCN channel commit hooks: decode, unified, encode)`.

### Hang guard covers video encode (2026-12-16)

- With `gvaForceAMDKE` VideoToolbox also offers the VCN H.264 encoder (Chrome lists hardware encode), but encode has not been tested and the `0064` guard only knew the decode channels.
- Patch `0070` (kext label `0070`):
  - `AMDVCN2EncChannel::commitIndirectCommandBuffer` is hooked too (`VCN0Enc`, and `VCN0EncLLQ` through its subclass), so an encode hang also costs one GPU restart instead of a restart loop.
  - Second trigger: Apple's `resetHardware` mask is `1 << HW channel`, and `VCN0Dec` / `VCN0Enc` / `VCN0EncLLQ` are channels 15 / 16 / 17. A reset with any of `0x38000` marks VCN hung (video back to software) and arms the guard, even when neither `vcn_notify_tdr` nor `dumpEngineHangState` runs.
- `tools/vt-decode-test.swift encode out.mov [h264|hevc]`: encode the test clip with the hardware encoder required; `decode out.mov sw` then checks the picture.
- **Not yet booted on the hardware; encode not yet run.**

### Hardware video decode works on the 610M (2026-12-16, step 6, kext `0069`)

- With `-rmbmmhubcfg` (patch `0069`) on top of step 5, VideoToolbox decoded the H.264 and HEVC 1280x720 test clips **on VCN with every frame correct** (`tools/vt-decode-test.swift`: 120 of 120 frames, 0 differ, 0 errors). No MM hub VM fault and no GPU restart. The missing piece was the MM hub's hub-wide TLB/L2/fault setup, which HWLibs writes at MMHUB 2.1 offsets.
- First boot with it; later boots and encode are confirmed in the entry "H.264/HEVC decode and H.264 encode work" above. On the `MacBookPro16,2` SMBIOS apps use the AMD decoder only with `defaults write com.apple.AppleGVA gvaForceAMDKE -bool YES`.
- `installer/vcn-test.sh enable --step 6`.
- On the test laptop `gvaForceAMDKE` is now left on for daily use (2026-12-16); undo with `defaults delete com.apple.AppleGVA gvaForceAMDKE`.

### VCN: MM hub TLB/L2 setup and GART PTEs logged (2026-12-16)

- Linux's DPG start (`vcn_v3_0_start_dpg_mode`) does not wait for the VCN firmware, and in `0067`'s hang run `UVD_STATUS` already read `0x26` 10 ms after the queue started, so a firmware wait would not explain it.
- Patch `0068` (kext label `0068`), **measurement only**:
  - `mmhub:` logs the MM hub's TLB and L2 setup (`MMMC_VM_MX_L1_TLB_CNTL`, `MMVM_L2_CNTL`..`CNTL5`, fault controls; MMHUB 2.3 offsets) next to the GC hub's. HWLibs programs the MM hub as MMHUB 2.1 on other offsets, so its hub-wide writes never reached MMHUB 2.3; the AGP aperture was found off that way.
  - `vcndiag:` logs the GART PTEs of HWLibs' system buffers and of the decode channel's fence (Linux sets `VALID|SYSTEM|SNOOPED` for cached system pages).
  - Both are logged once at boot ("mmhub23 +60 s"); no decode is needed.
- **Boot result:** the GART PTEs of HWLibs' VCN buffers are `VALID|SYSTEM|SNOOPED`, MTYPE UC, so snooping is fine there. The MM hub's hub-wide setup is still the power-on one, unlike the GC hub's: `MX_L1_TLB_CNTL` 1d19 vs 1d59 (no `ENABLE_ADVANCED_DRIVER_MODEL`), `L2_CNTL` c0601 vs c0603 (no fragment processing), `L2_CNTL3` BIGK fragment size 0 vs 4, and retry-fault interrupts on for every client (`PF_CNTL` 3ffffffc / `PF_CNTL2` a0000 vs 1ffc / 0).
- Patch `0069` (kext label `0069`), `-rmbmmhubcfg` (part of step 6): once, before the first VCN queue starts, those five MM registers get the GC hub's values, then all L1 TLBs, the L2 cache and vmid 0 are invalidated. `installer/vcn-test.sh enable --step 6` = step 5 + `-rmbmmhubcfg`.
- Installed with step 6 on; see the entry above for the result.

### VCN diag: the freeze and panic were the diag's own buffer read (2026-12-16)

- `0066` booted cleanly: `disklog: Data volume mounted at 5567 ms`, which is when the earlier boot panicked in `namei`, so the race is confirmed and avoided.
- The decode test on `0066` **panicked in `vcnDiag`**: a read one byte past a 256-byte kalloc element (GZAlloc, out-of-bounds). `_internal_cgs_alloc_memory`'s second output is a pointer to a small object, not a CPU mapping of the buffer, and the diag read the buffer's size from it. `0065`'s freeze was most likely the same.
- Patch `0067` (kext label `0067`): no buffer dumps. `vcndiag` keeps Apple's register set, the ring sampler and the interrupt totals.
- **Run on the hardware:** VCN hung on the first decode, and the `0064` guard held: one GPU restart, then the CPU completed the leftover jobs; no freeze. The VCPU never fetched a command (decode ring read pointer 0, write pointer `0x80`) and touched small vmid-0 addresses. Details in `docs/vcn/RESEARCH.md`.

### Boot panic in disklog fixed; VCN diag made safe (2026-12-16)

- **First decode with `0065` froze the machine** within 0.5 s (the log ends as the test starts, before any `vcn_start_queue` line reached the disk). The likely cause is `0065` itself: it read 62 VCN registers directly, some in DPG-gated blocks, and VRAM buffers through the BAR.
- **The boot after the forced restart panicked at 5.5 s** in `diskLogThread` → `vnode_open` → `namei` ("Taking non-sleepable RW lock with preemption enabled"), the panic of 2026-10-30 the 5 s wait was meant to avoid.
- Patch `0066` (kext label `0066`):
  - disklog opens its file only once `/System/Volumes/Data` is in the mount list (`vfs_iterate`, no path lookup) and 2 s have passed; after 40 s it opens anyway. Log: `disklog: Data volume mounted at N ms`.
  - `vcndiag` reads only the VCN registers Apple's own VCN hang report reads, and dumps only system (GART) buffers.
- **Not yet booted on the hardware.**

### Hardware video: decode diagnostics (2026-12-15)

- Patch `0065` (kext label `0065`), **measurement only**, with `-rmbvcndecode`. Step 5 with `0064` decoded every frame as zero while VCN fenced its jobs without a fault. At `after vcn_start_queue` and `before vcn_stop_queue` the kext now logs (`vcndiag:`):
  - 62 VCN registers (Linux `vcn_3_0_0_offset.h` offsets on base `0x7e00`): status, power and clock gating, LMI, interrupts, decode and encode ring pointers, ring/IB address and VMID, VCPU cache windows.
  - The first 8 HWLibs CGS buffers (`fw_shared` is #3): non-zero dword count and their first dwords.
  - VCN interrupts counted by source and the last one, and the number of MM hub VM faults.
  - Between the two, the decode ring pointers and status sampled every 10 ms (each change logged).
- **Not yet booted on the hardware.**

### Hardware video: VCN hang guard (2026-12-15)

- Patch `0064` (kext label `0064`), with `-rmbvcndecode`. After step 5's freeze: Apple's GPU restart stops the VCN queue, never starts it again, and replays the hung job into it (`AMDAccelChannel::resetHardwareAndReplay`), so its fence never lands and the restart repeats until the machine freezes.
  - The VCN channels are learned from `AMDVCN2DecChannel` / `AMDVCN3UnifiedChannel::commitIndirectCommandBuffer` (log `vcnguard: channel #n`).
  - Once `vcn_notify_tdr` or `AMDVCN3HWEngine::dumpEngineHangState` reports a hang, a thread writes each VCN channel's last submitted HW timestamp into its fence memory every 100 ms, as VCN's fence packet would. Apple's own polling then sees the jobs done. A VCN hang should cost one GPU restart.
  - `-rmbvcnnoguard` turns it off.
- `installer/vcn-test.sh`: steps 3 to 5 now need kext `0064`.
- Step 5 run again with `0064`: no hang this time, so the guard did not have to act. Its channel bookkeeping read sane values. VCN completed its jobs (fence and trap interrupts, no VM fault), but every decoded frame is all zero. Details in `docs/vcn/RESEARCH.md`.
- `tools/vt-decode-test.swift`: `VTPGM=path` writes frame 30's luma plane as a PGM picture and prints simple statistics.

### Hardware video: the VCPU windows the PSP fills point at physical memory (2026-12-15)

- Results of patch `0062` on the hardware:
  - HWLibs' own VCN buffers are all mapped. Its DPG SRAM leaves the firmware and stack windows (`UVD_LMI_VCPU_CACHE_64BIT_BAR`, `CACHE1`) at 0 for the PSP to fill, as Linux does in indirect mode. The context window (VRAM) and `fw_shared` (GART) are correct.
  - The faulting `0x4_0001_0000` / `0x4_0003_0000` come from the PSP. It got the TMR as a physical address (`SETUP_TMR`, `virt_phy_addr = 1`, as Linux for PSP 13.0.8). On an APU, Linux reaches such addresses through the MM hub's AGP aperture, which is off here.
  - The disklog tail fix did not trigger: the log was under 32 MB.
- Patch `0063` (kext label `0063`):
  - Raw IVs of MM hub VM faults (client `0x12`) and VCN (`0x10`) are logged with `-rmbvcndecode`.
  - **`-rmbvcnagp`** turns on the MM hub's AGP aperture over the VRAM carve-out's physical range (identity, Linux-style), once, before the first VCN queue starts.
  - `installer/vcn-test.sh enable --step 5`.
- **Step 5 run on the hardware:** the VCPU stack/context faults are gone and VCN powers up, but the first decode job hangs. Apple's GPU restart replays the job, so it hung again every ~7 s until the machine froze. One write fault is left (MC `0xf1e000`, vmid 0). Steps 3 to 5 are not safe for everyday use; the test is back on step 2. Details in `docs/vcn/RESEARCH.md`, step 5 results.
- The freeze at 21:22 the same day (on step 3) was not the GPU: `Kernel-2026-12-15-212249.panic` is a NULL dereference in `AirportMtkBtPatcher` (Bluetooth, in `bluetoothd`).

### Tracing the VCN buffer address; kernel log keeps its tail past 32 MB (2026-12-15)

- Patch `0062` (kext label `0062`), **measurement only**, with `-rmbvcndecode`. It logs the first 40 calls of HWLibs' internal CGS allocator `_internal_cgs_alloc_memory` (size, alignment, type, flags, both outputs) and dumps the DPG indirect SRAM given to `_internal_cgs_submit_sram` (register and value pairs, first 2 submits). The aim is to find which allocation the VCPU's unmapped stack and context address `0x4_0001_0000` comes from, and how the `UVD_LMI_VCPU_CACHE*_64BIT_BAR` writes are made.
- disklog: a log file over 32 MB at open is cut to its last 8 MB, no longer emptied. A frozen boot's log was lost that way on 2026-12-15.
- **Not yet booted on the hardware.**

### Hardware video, step 3 run and step 4 (`0061`): decode reaches VCN, frames still empty (2026-12-15)

- **Step 3 on the hardware** (kext `0060`): the gate gave video back at +1 s, and VideoToolbox reports hardware H.264 and HEVC decode. AppleGVA then refused the AMD renderer on the `MacBookPro16,2` SMBIOS; outside Mac Pro and iMac Pro board-ids it only uses an Intel renderer. With the user preference `defaults write com.apple.AppleGVA gvaForceAMDKE -bool YES`, decode reached VCN: 366 `VCN0Dec` commands, VCN in DPG mode, no hang. The frames came back empty, with MM hub VM faults on the VCPU's stack and context windows (`0x400010000`, `0x400030000`, vmid 0) and writes at `0xfffffffff000` (vmid 15). Details in `docs/vcn/RESEARCH.md`, step 3 results.
- Patch `0061` (kext label `0061`): `vcnVmProbe` logs the GC and MM VM contexts around `vcn_start_queue` / `vcn_stop_queue`, and which VMID maps the faulting addresses. With `-rmbmmctx0`, MM hub context 0 is copied from the GC hub's before a VCN queue starts, but only when GC context 0 maps the stack window and MM context 0 does not.
- `installer/vcn-test.sh enable --step 4` adds `-rmbmmctx0`.
- New `tools/vt-decode-test.swift`: `check`, `gen` (H.264/HEVC test clips), and `decode`, which can require the hardware decoder and compares every frame with the picture that was drawn.
- **Step 4 run on the hardware:** frames still empty. GC and MM context 0 are both GART-only, so `-rmbmmctx0` copied nothing. The VCPU stack and context windows (`0x400010000`, `0x400030000`) are mapped in no VMID. Apple does program the decode process VM on the MM hub (context 2, the same table as GC vmid 6), which confirms `0056`. Next step: trace where HWLibs gets the VCN buffer address (`docs/vcn/RESEARCH.md`, step 4 results).

### Hardware video, step 3: video back to VideoToolbox behind `-rmbvcndecode` (2026-12-15)

- Patch `0060` (kext label `0060`, log `vcndecode:`), off by default (step 3 and later of `vcn-test.sh`). `noVideoEngine` still hides the 8 video properties when the accelerator appears, and now keeps a copy. With `-rmbvcndecode` it gives them back once the boot shows every piece steps 1 and 2 proved: VCN firmware served, `vcn_hw_init` 0, `PowerUpVcn` accepted, and the MM hub table on MMHUB 2.3. If that is not the case after 120 s, video stays hidden.
- HWLibs `_vcn_notify_tdr` and `AMDVCN3HWEngine::dumpEngineHangState` are watched. Either one hides video again for the rest of the boot.
- `vcn_create_queue`, `vcn_start_queue` and `vcn_stop_queue` are logged with the VCN power and status registers.
- Only one `noVideoEngine` thread runs (two call sites start it).
- `installer/vcn-test.sh enable --step 3` sets all three boot-args and needs kext `0060`. `disable` also removes `-rmbvcndecode`.
- All symbols were checked on Tahoe 26.7.3 (`check-binaries.py --source`). The one failure there is patch `0051`'s `AppleBacklightParameterHandler` symbol, which lives in AppleBacklightExpert; that kext is not scanned in this mode, and brightness works on the hardware. **Not yet run on hardware**; see `docs/vcn/RESEARCH.md` section 12.

### Kernel log writer: fewer wakeups and NVMe flushes (2026-12-15)

On the Lenovo V14 G4 AMN at idle, `kernel_task` had about 300 idle wakeups a second. About 100 of those came from the disklog writer polling every 10 ms. The writer also issued `fsync` and `F_FULLFSYNC` every 0.5 s, which is 2 full NVMe cache flushes a second, for about 214 KB a minute that was 97% Wi-Fi and TCP lines.

- Patch `0059`: the writer waits on an event (`diskLogSync`/`diskLogSleep` wake it at once) with a 250 ms deadline, so `system_inshutdown` is still seen within 250 ms and the file is closed before the Data volume unmounts.
- It flushes every 0.5 s for 10 min after boot and 2 min after a wake, where hangs have happened, and every 5 s otherwise. Every flush still uses `F_FULLFSYNC`.
- `-rmbdisklogfast` keeps 0.5 s, and `-rmbnodisklog` still turns the log off.
- The heartbeat line is now `disklog: alive <uptime> s`.
- **Verified on the hardware** (kext `0060`): `kernel_task` idle wakeups dropped from about 300 a second to 212–220 a second at idle, measured over 10 s windows. The heartbeat came every 10 s, and the log kept every line.

### Refresh rate measured to the mHz, vblank tick locked to the panel (2026-12-15)

The internal panel scans at 60 Hz (2250×1132 total, 152.82 MHz in the earlier boots), yet on the boot of 2026-12-15 on the Lenovo V14 G4 AMN macOS ran it at **61.87 Hz**: `CVDisplayLink` reported that nominal rate and fired 61.9 times a second.

- **Measurement:** `gopfb` counted OTG0 frames over `IOSleep(500)` and doubled the count, so it could only give even numbers. The same boot logged 60 Hz in one sample and 62 Hz in the next, and the 62 was published as `refreshRate` and in the AGDC timing (pixel clock 157.9 MHz). Two earlier boots happened to measure 60.
- **Tick:** the `'vbl '`/`'fstr'` interrupts WindowServer paces from came from a free-running `IOSleep(1000 / hz)`, which is `IOSleep(16)` at 60 Hz: about 61.7 Hz, never in phase with the scan. So even the boots that measured 60 Hz drew about 2 frames a second that the panel never showed.
- **Patch `0058`, refresh:** the rate is measured in mHz from `OTG_STATUS_POSITION` (`OTG_VERT_COUNT`, bits 14:0, read about every 2 ms for 500 ms) and published as is (`refreshRate` in 16.16, AGDC pixel clock = total × rate). If the scan position is unusable, the frame counter is timed over 1 s instead.
- **Patch `0058`, tick:** the tick thread sleeps to an absolute deadline at OTG0's vblank start (line 1126 of 1132), computed from the scan position, and fires once per real frame. A wake up to half a frame late still fires for that frame. A missed tick fires late, once, without holding back the next one. With OTG0 off, a drift-free timer runs at the measured rate. If 120 ticks take more than 1.25× their period, the timer also takes over for the rest of the boot. `-rmbvbltimer` keeps the old tick.
- Checked in a userspace model of the same loop: 36,003 ticks for 36,003 frames over 10 simulated minutes with sleeps up to 1.5 ms late, and never 2 ticks in one frame. With 12 ms stalls on 1% of the sleeps, 1 frame lost.
- New `tools/displaylink-rate.swift`: nominal rate and display-link callback spacing. Before `0058`: 61.872 Hz, 61.9 callbacks/s, median 16.16 ms.
- **First boot (82X5, Tahoe 26.7.3), with `0057`:**
  - `0057` works: the boot log shows `umd: HwlComputePipeBankXor patched -> pipeBankXor 0`, and `metal-textest` without `x` prints `RESULT: all paths agree`.
  - `0058` in its first build read bits 30:16 of `OTG_STATUS_POSITION`. That field is `OTG_HORZ_COUNT` (Linux `dcn_3_1_6_sh_mask.h`: `OTG_VERT_COUNT` is bits 14:0). The measurement then fell back to the frame counter and still came out right (59.992 Hz, pixel clock 152.80 MHz). The tick, though, ran mostly on the timer (553 of 600 ticks) and sometimes slept nearly two frames: `CVDisplayLink` dropped to 33.7 callbacks/s, nominal 30.1 Hz.
  - Fixed in the same patch: the vertical count is read from bits 14:0, and the rate guard above was added. In the userspace model the guard switches the buggy read to the timer after about 2.7 s (60 ticks/s afterwards). It never trips with the right read, even with 5% stalls.
- **Fixed build not yet booted.** After the reboot, check:
  - the boot log shows `gopfb: refresh 59.99x Hz, measured ... (OTG0 scan position, N lines)` and `vbl tick locked to OTG0's vblank start`, and later `gopfb: vbl ... on the scan` with almost all ticks on the scan and no `not trusted` line;
  - `displaylink-rate` shows about 60.0 Hz and about 60 callbacks/s.

### Striped Finder icons and broken text: pipeBankXor fix on in stage 3 (2026-12-15)

On the Lenovo V14 G4 AMN (Tahoe 26.7.3, `0055` kext), some Finder icons came out striped (Desktop, Documents, Downloads, Music in icon view). Text in Chrome and Electron apps lost pieces of glyphs and kept leftovers of older text. Both come from textures that the CPU uploads: Finder's composited icons and Chrome's glyph atlas.

- Cause: Apple's Metal driver gives every 64KB-swizzled texture a pipe/bank XOR (addrlib `HwlComputePipeBankXor`), and its CPU upload path for managed textures disagrees with the GPU about it. The 680M fix (patch the XOR to 0 in the Metal driver's pages as they are paged in) was in the kext from the start. `umdRoute` skipped it in every probe stage, though, and that includes stage 3, so the 610M never had it. The boot log had no `umd: HwlComputePipeBankXor patched` line.
- Measured with the new `tools/metal-textest.swift`: 25 of 46 managed-texture cases read back XOR-shifted (texel (0,0) held the data of (16,0) or (32,32)), at sizes from 64 px to 2048 px. GPU-only paths (shader write, blit from a buffer) were fine. With the same 8 bytes patched in the test process only (`metal-textest x`): 46 of 46 ok.
- Patch `0057`: `HwlComputePipeBankXor` returns 0 in stage 3 as well. Stages 1 and 2 still leave the Metal driver alone, and `-rmbnoxor0` still keeps Apple's code.
- `check-binaries.py` accepts the patched bytes for this pattern too ("already patched"), as it already did for `-rmbpcalloc7e`.
- Built from the full series (`build-mac.sh`, `0001`–`0057`). **Verified on the hardware** (82X5, Tahoe 26.7.3, booted together with `0058`): the boot log shows `umd: HwlComputePipeBankXor patched -> pipeBankXor 0 (whole, page off 0xee9, #1)`, and `metal-textest` without `x` prints `RESULT: all paths agree` (46 of 46).

### `check-binaries.py` on a machine already running the driver (2026-12-15)

Running the installer again on the Lenovo V14 G4 AMN (Tahoe 26.7.3, driver `0054` active) stopped at the binary check with `Bus error: 10`, before anything was written to the EFI.

- The Metal driver check read the dyld shared cache (in the Preboot cryptex) through `mmap`; touching the subcache pages killed Python with SIGBUS. It now reads with `pread`, which returns the same bytes.
- With the driver running, the kext patches the Metal driver's pages as they are paged in, so the cache file reads back patched and the `-rmbpcalloc7e` pattern was found 0 times (a false FAIL). The check now also accepts the patched bytes: "already patched".
- Result on that machine: 0 failures, 4 warnings, as documented for 26.7.3.
- `install-610m.sh --apply` then stopped at GPU detection: with the driver running, the GPU is spoofed to `0x73ff` and the VFCT is not published, so the first-install path can't rebuild the video BIOS. New `--update`: macOS check, full EFI backup, then only `RembrandtGfx.kext` is replaced. `config.plist` is untouched; it refuses an EFI without the driver and does nothing when the same kext is already there. Tested on a stand-in EFI.

### Hardware video, step 2: MM hub registers on MMHUB 2.3 behind `-rmbmmhub23` (2026-12-15)

Step 1 passed on the Lenovo V14 G4 AMN (Tahoe 26.7.3): PSP accepted the VCN image (`LOAD_IP_FW type=14 … size 0x8c550 ret=0 tos=0`), `PowerUpVcn resp 1`, and `ioreg` shows `"VCN Version"=0x04121022` (was 0). Desktop boot unchanged; see `docs/vcn/RESEARCH.md` section 10.

- Patch `0056` (kext label `0056`, log `mmhub23:`), off by default (step 2 and later of `vcn-test.sh`). The accelerator programs VM contexts and sends TLB invalidations for the MM hub, which VCN uses, from a table that `AMDMMHub_2_1_1::fillVMRegisters` fills with Navi MMHUB 2.0/2.1 offsets. The 610M's MMHUB (2.4.0, driven by Linux as 2.3) has those registers elsewhere, so an MM-hub invalidate never gets its ACK: the VMPT/SDMA hang behind the old VCN panic. With `-rmbmmhub23`, contexts 1–15 and the 18 invalidate engines move to MMHUB 2.3 offsets on discovery base 1 (`0x1a000`). The header (L1 TLB, L2, fault registers) and context 0 (GART, display) keep Apple's values.
- The table is only changed when every moved field matches the measured Navi layout. All 195 new offsets were checked against `mmhub_2_3_0_offset.h`.
- Video stays hidden from VideoToolbox. **Passed on the hardware** (with kext `0060`): the table moved to exactly the expected offsets, with no GPU hang or VM fault during 10+ minutes of desktop use (`docs/vcn/RESEARCH.md` section 11, results).
- `installer/vcn-test.sh enable` now takes `--step 1|2` (default 2: `-rmbvcnfw -rmbmmhub23`), refuses a kext older than the step needs, and `disable` removes every test boot-arg.

### Hardware video, step 1: VCN firmware and power-up behind `-rmbvcnfw` (2026-12-15)

Chrome, Safari and QuickTime decode video on the CPU: `VTIsHardwareDecodeSupported` says no for H.264, HEVC, VP9 and AV1. Three things keep the 610M's video engine (VCN 3.1.1) off; the research is in [`docs/vcn/RESEARCH.md`](docs/vcn/RESEARCH.md). Patch `0055` (kext label `0055`, log `vcnfw:`) addresses the first two. **Off by default** (step 1 and later of `vcn-test.sh`): without `-rmbvcnfw` the kext behaves as `0054`.

- **Firmware:** HWLibs asks its firmware directory for `ativvaxy_vcn3_1.dat`, which Apple registers for no device ("AMD Error: Firmware ativvaxy_vcn3_1.dat not found in directory, for deviceId 0x000073ff"; `SWIP_Firmware_Info` "VCN Version"=0). `AMDFirmwareDirectory::getFirmware` is wrapped to answer that name with the embedded Linux `yellow_carp_vcn.bin` payload. Apple's `.dat` images have the same PSP-signed layout (`$PS1` at `+0x10`), and `vcn_3_1_2.bin` is the same file. The build downloads it with the other firmware.
- **Power:** `smu_hw_init` sends `PowerUpVcn` (`0x07`) and `PowerUpJpeg` (`0x22`), as Linux does on every APU. The PMFW keeps VCN power gated otherwise.
- **Measurement:** `_vcn_sw_init`, `_vcn_hw_init`, `_engine_vcn_submit_sram` and `_engine_wait_vcn_fw_loaded` log their result and the VCN power/status registers.
- Hardware video **stays hidden from VideoToolbox** (`noVideoEngine`), so no decode work reaches the engine yet. The next step fixes the accelerator's MMHUB register table (`AMDMMHub_2_1_1::fillVMRegisters` uses Navi 23 offsets; MMHUB 2.3 has others), which caused the old VCN hang.
- Symbols checked on Tahoe 26.7.3 (`25G342`). **Not yet run on hardware.**
- New `installer/vcn-test.sh`: `enable` / `disable` / `status` / `restore` for `-rmbvcnfw` in `config.plist`, with a backup before every write. `disable` is the fallback after a failed test boot: it works from the rescue USB stick too, because it finds the internal EFI from the backup's partition UUID.

### System Information names the GPU "AMD Radeon 610M" (2026-12-14)

- The installer's `config` step writes the GPU `model` as `AMD Radeon 610M` instead of `AMD Radeon RX 6600`. `model` is only the name System Information shows; nothing reads it. The `device-id` spoof (`0x73ff`, Navi 23) that Apple's driver matches is unchanged. Rerunning the installer renames the GPU on an existing install too.
- Verified on the Lenovo V14 G4 AMN (Tahoe 26.7.3): System Information shows `Chipset Model: AMD Radeon 610M`, `Device ID: 0x73ff`, `Metal: Supported`.

### GPU clock shown live, and GPU power-off at idle tried (2026-12-14)

The 610M looked stuck at one clock. It isn't: with `-rmbsmuclkwatch`, 23 minutes of desktop use on the Lenovo V14 G4 AMN (Tahoe 26.7.3) logged `GFXCLK` at 400 MHz 74% of the time, 533 MHz 13%, 200 MHz 1%, and short bursts up to 1900 MHz (about 10%). The PMFW already runs GFX DPM on its own (feature mask `f9fffdff`: `GFX_DPM` and `DS_GFXCLK` on). What looked stuck was the reporting: the kext gives Metal a fixed 2200 MHz in `updateHWInfoClocks`, and `Core Clock(MHz)` in `PerformanceStatistics` was always 0.

- Patch `0054` (kext label `0054`, log `clkstats:`): `AMDHardware::samplePMStatistics` is wrapped. After Apple's sample (PowerPlay, stubbed, answers nothing), the core clock field gets the PMFW's `GFXCLK` and the memory clock field its `FCLK` (the memory runs off the fabric clock on this APU). `GetGfxclkFrequency`/`GetFclkFrequency` are read-only and sent at most once a second. On by default in stage 3; `-rmbnoclkstats` turns it off. Verified on the hardware: `ioreg` shows `Core Clock(MHz)` moving between 400 and 1900 and `Memory Clock(MHz)` between 800 and 1200.
- Patch `0053` (kext label `0053`), boot-arg `-rmbgfxoff`, **experimental, off by default**: stage 3 sends `DisallowGfxOff` at init and never takes it back, so the GPU never powers off at idle (0 of 700 clock samples at 0 MHz). With `-rmbgfxoff` the kext sends `AllowGfxOff` (`0x19`) 30 s after `smu_hw_init`, as Linux does once init is done, and `DisallowGfxOff` again before shutdown, restart and sleep. **On the hardware it froze the boot before the login window**, and nothing from that boot reached the log. Don't use it.
- Patch `0053` also extends `-rmbsmuclkwatch`: it logs the PMFW feature mask at start, and its 60 s summary counts clock changes and samples at 0 MHz.

### Brightness slider and keys on the internal panel (2026-12-14)

With `rmbstage=3 -rmbfbstubs -rmbgopfb` the panel had no brightness control: a plain `AppleDisplay` attached instead of `AppleBacklightDisplay`, and `AppleIntelPanelA` (PNLF `_UID 19`) published only `commit`. Patch `0051` (kext log `gopfb: panel brightness on`), measured on a Lenovo V14 G4 AMN under Tahoe 26.7.3:

- `getAppleSense(fb0, 0)` answers a TFT panel, so `AppleBacklightDisplay::probe` takes the eDP. `'sns '` stays unsupported, so the display keeps its generic vendor/product IDs.
- `get`/`setAttributeForConnection(fb0, 0, 'bklt')` drive the backlight with the stage 0 code (now `bkltGet`/`bkltSet`), and the `AppleIntelPanel::setDisplay` panel-table hook also runs in stage 3.
- `setBacklight` only writes the `BL_PWM` duty the firmware left running: no `PWRSEQ0` soft reset and eDP retrain, no DMUB `PANEL_CNTL`/ABM. `mmioWrite` lets exactly `BL_PWM_CNTL` and `BL_PWM_GRP1_REG_LOCK` through in stage 3 for it; before, it dropped them.
- `AppleBacklightParameterHandler::isLinearBrightnessSupported` (AppleBacklightExpert, routed by symbol) returns true. AppleBacklightExpert enables linear brightness only from the `IODisplayEDID` year byte, and the gopfb panel has no EDID, so `linear-brightness` was never published and CoreBrightness (Control Center slider, brightness keys) only wrote the `*-probe` keys.
- `-rmbgopnobl` turns all of it off.
- Verified on the hardware: the slider and the keys dim and brighten the panel (`BL_PWM_CNTL` duty `c0000bf0`…`c000d050`). Not yet tested: sleep/wake and display sleep.

### Tahoe: GPU init no longer blocked by the GC version check (2026-12-14)

First boot on real hardware under Tahoe (Lenovo V14 G4 AMN, Ryzen 5 7520U): the driver loaded, but `Metal Support` stayed empty. The log showed:

```
stage 3 preflight: HWLibs parsed GC 10.3.7 -> 10.3.3 -> 10.3.4: FAIL
stage 3: ttl_hw_init BLOCKED by the preflight
```

`_gc_get_hw_version` only packs the version struct it is handed. On Tahoe, `_dmcub_set_fw_entry_info` (and the `_dmcub_dcn*_get_fw_constrant` helpers) call it with the **DCN** version during `TlsSwInit`, after `gc_sw_init`. The kext's wrapper stored every result, so DCN 3.1.2 (`0x30102`) replaced GC 10.3.3. The preflight then failed and GPU init never ran: no accelerator, no Metal.

- Patch `0050`: the wrapper records only GC 10.3.x values. The value returned to HWLibs is unchanged.
- Confirmed on the hardware (Tahoe 26.7.3): the boot log shows `stage 3: preflight passed, hardware init allowed` and System Information reports `Metal: Supported`.

### English only (2026-12-09)

- Removed the Brazilian Portuguese documents (`README.pt-BR.md`, `CHANGELOG.pt-BR.md`, `CREDITOS.pt-BR.md`, `docs/INSTALACAO.md`); `CREDITOS.md` is now `CREDITS.md`.
- The installer is in English: `instalador/` → `installer/`, `instala-610m.sh` → `install-610m.sh` (`--aplicar`/`--desfazer` → `--apply`/`--undo`, confirm with `YES`), `confere-610m.sh` → `check-610m.sh`, `confere-binarios.py` → `check-binaries.py`, and `radeon610m.py` subcommands `detect`/`rom`/`config`. The generated ROM and `config.plist` are byte-identical to the previous version. `--undo` still reads backups made by the old installer.
- The release workflow, `build-mac.sh`, `metal-bench` and patch `0049` are in English. The development archive under `docs/porte-610m/` (patches `0001`–`0048`, lab scripts) is kept as written.

### macOS Tahoe 26, experimental (2026-12-08)

- Patch `0049`: the kext's Lilu `MaxKernel` goes from Sequoia to Tahoe, so it loads on macOS 26. No other code change.
- New `installer/check-binaries.py` (read-only). It checks the Apple kernel collections and the dyld shared cache of the running macOS against everything the kext uses: 206 symbols; the `res_cap_dcn302`, pipe/MPCC and IH get-wptr patterns and prologues in the framebuffer; the Metal driver patterns (`pipeBankXor`, `GE_PC_ALLOC 0x7e`, ...); and `0x73FF` in Apple's PCI matches. Result on Tahoe 26.7.3 (`25G342`): 0 failures. The 4 warnings are the two fixed `generic_reg_wait`/`dm_logger_write` addresses (stage 0 only, prologue-guarded), one `AppleUSBXHCI` site (stage 0) and `-rmbnobinning` (off in the working state).
- The installer accepts `26.x`, runs the check first and stops on any failure.
- Not yet tested on 610M hardware under Tahoe.

### GPU-Composited Display (2026-11-26, 23:19)

The internal panel now displays frames composited by `WindowServer` over Metal. `WindowServer` CPU usage dropped from ~49% (software compositing) to ~3%; 0 GPU errors, zero panics. The series reached 47 patch files (`docs/porte-610m/patches/`). Kext log labels from 0040 onward:

| File | Kext label | What it does |
|---|---|---|
| 0040 | 0036 | `-rmbsmuclkwatch`: logs GFXCLK/FCLK every 2 s (measured 1900 MHz under load) |
| 0041 | 0037 | `-rmbagdc`: creates AMD's AGDC service (`createAgdc`), taking `WindowServer` off the software renderer |
| 0042 | 0038 | `-rmbagdc`: answers scaler capability (AGDC `0x711` type `0x10`); `-rmbgopflip`: repoints `HUBP0` on each `'amtr'` |
| 0043 | 0038b | flip accepts only MC addresses inside the physical framebuffer (physical scanout) |
| 0044 | 0038c | re-reads `flip+8` on every tick (compositor cycles surfaces without issuing a new `'amtr'`) |
| 0045 | 0039 | answers `getLinkConfig` (AGDC `0x921`) with live timings from `OTG0`: eliminates "Invalid end point size" and `WindowServer` starts submitting frames |
| 0046 | 0040 | programs `HUBP0` `DCSURF_ADDR_CONFIG`/`TILING_CONFIG` with the flip tiling mode (`hubp3_program_tiling` from Linux) |
| 0047 | 0041 | `-rmbgoplinear`: forces display surfaces (`ADDR2_SURFACE_FLAGS` bit 5, `display`) to linear in `getPreferredSwizzleMode2`, and `HUBP0` scans out using the linear state left by GOP |

Working boot-args: `rmbstage=3 -rmbfbstubs -rmbirqauto -rmbgopfb -rmbpcalloc7e -rmbagdc -rmbgopflip -rmbgoplinear` (plus measurement flags). Restore point: tag `checkpoint-tela-0041`.

Measured image pipeline: `createAgdc` → scaler `0x711` → timing `0x921` (`IODetailedTimingInformationV2` built from `OTG0`: 1366×768, total 1592×798, 60 Hz, 76,224,960 Hz) → `'amtr'` transactions → surface address at `flip+0x08` → `HUBP0` (`0x3aca`/`0x3acb`). With `64KB_R_X` tiling, the panel repeated lines (GOP left request/swath/DET configured for linear); with linear display surfaces, the image renders cleanly.

Method: every fix was cross-checked before rebooting (`auto/fz-trava-ia.sh`) and verified against primary sources and disassembly (e.g., checking Mesa's `addrinterface.h` confirmed `display` is bit 5 rather than bit 8).

#### Active Engineering Time (Roger Luft)

Measured from Roger Luft's message timestamps in local session logs (seven chats, from 2026-11-22 22:33 to 2026-11-26 23:37 BRT). A session span ends after more than 30 minutes without a message; idle time or unattended agent runs are excluded.

| Day | Hours |
|---|---|
| 2026-11-22 | 1.9 |
| 2026-11-24 | 5.4 |
| 2026-11-25 | 3.6 |
| 2026-11-26 | 10.9 |
| **Total** | **21.7** |

Under a stricter 15-minute idle cutoff, the total is 17.5 h. Excluded because they are not stored on that disk: cloud chats (2026-11-23) and sessions prior to 2026-11-22 (macOS installation).

**Effective engineering time recorded by Roger Luft: 23 hours** (actively present throughout; the figures above are timestamp-based estimates).

#### Credits

Origins, licenses, and ported logic per project: [`CREDITS.md`](CREDITS.md).

Cleanup on 2026-11-26 23:55: series expanded to 48 files. Patch 0048 adds only the third-party Radeonized notice comment next to the ported logic; the compiled binary that had accidentally entered patch 0043 was removed. No code changes: the tested kext remains label `0041` (`275f8a66…`).


### Metal 3D Rendering Working (2026-11-26)

The RembrandtGfx patch series for the Radeon 610M reached 39 files. With them, macOS 15.8.1 brings up the GPU, enables Apple's hardware accelerator, uses MSI interrupts, drives the internal panel with `WindowServer`, and **renders 3D via Metal**. Files in `docs/porte-610m/patches/` are numbered `0001` through `0039`. The kext log label (`kext patch 00NN`) matches the filename up to `0028`, and maps as follows from there on:

| Patch file | Kext label |
|---|---|
| 0029, 0030, 0031, 0032 | 0028b, 0028c, 0028d, 0028e |
| 0033, 0034, 0035, 0036 | 0029, 0030, 0031, 0032 |
| 0037, 0038, 0039 | 0033, 0034, 0035 |
