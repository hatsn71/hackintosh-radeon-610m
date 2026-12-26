# Apple's DAL on the Radeon 610M: where it stands

**2026-12-19, kext `0182`: done.** Apple's DAL drives the panel and the HDMI display: mode, EDID and timings, flips and
colours (Night Shift), vblank, cursor, brightness, scaled resolutions. `installer/features.sh on dal` turns it on.
Since `0248` that is one boot-arg, `-rmbdal`; the `-rmbdal*`, `-rmbgopoff`, `-rmbscfast` and `-rmbnogop` named below are part of it.

- What runs at boot: `dalFbEarly()` inside fb 0's `enableController` calls `daldry::run()` (power-up and detection in a
  window that records the writes, then the mode set and flip with pipe 0's register classes let through), then
  `dalAppleFbSetup()` builds fb 0's boot-display state as Apple's EFI would have.
- Still the kext's: the time before Apple's parts run, a mode's first flips, the scaler's registers, surface tiling, HDMI's
  link and pipe 1, the time around sleep. `gopfb` stays for these and cannot be removed.
- `0182` removed every probe and one-shot test: NVRAM `rmb-dal=<letter>` and `rmb-dal-live` no longer exist. The text
  below and the CHANGELOG still name them, because they are how each step was measured.
- Not tested: sleep and wake, a whole day of use, other panels.

The rest of this file is the log of how it got there, oldest first.

# Handoff of 2026-12-18

This file is the starting point for running Apple's own display driver (the Navi 23 DAL inside
`AMDRadeonX6000Framebuffer`) on the 610M (DCN 3.1.6) for real. Read it first, then `CHANGELOG.md`, sections "DAL dry
run" (0095-0101) and the HDMI entries (0102-0126), and `HDMI.md`.

## Where the driver is today (main = 4b5d3bd, kext 0126)

- **Display today is not driven by the DAL.** Since `0023`, stage 3 drops every DAL write, every raw `AmdRegisterAccess`
  write and every VBIOS command table. `gopfb` (`-rmbgopfb`) routes `AmdRadeonFramebuffer`'s virtuals and serves the
  mode the GOP (UEFI) left on the eDP. The accelerator's flips (`'amtr'`) go to HUBP0 (`-rmbgopflip`), and the hardware
  cursor is ours (`-rmbhwcursor`, 0071/0094).
- **HDMI works without the DAL**, as a second display with hotplug and cursor (0115-0126, see `HDMI.md`):
  - the PSP loads Linux's DMCUB firmware;
  - the kext programs pipe 1 and sends VBIOS-type DMUB commands;
  - fb1 is brought online, with AGDC `0x711`/`0x921` answered for fb 1;
  - HPD1 is polled for hotplug.
- **Limits that the DAL would lift:**
  - one fixed mode per display (no resolution or refresh change in System Settings);
  - HDMI only for monitors as wide as the panel;
  - no HDMI audio;
  - sleep/wake handled by our own code;
  - no gamma, colour or brightness through Apple's path.

## What the dry runs showed (0095-0101, all in a "dry window": writes shadowed, nothing reaches the hardware)

| Step | Result |
|---|---|
| `AmdDalHelper::powerUp` (0095) | 0 after 276 ms. 347 writes, 10 DMUB commands, 0 VBIOS tables. It would **restart the GOP's DMCUB** with its own windows, send five `ENABLE_DISP_POWER_GATING` (these killed PHY A on the 680M), write UNIPHY registers that do not exist on 3.1.6, **tear pipe 0 down** (no seamless boot) and power-gate every pipe. |
| Links, detection (0096/0097) | With AUX0 served by the kext: 39 AUX reads, DPCD and EDID read, eDP sink detected. `establishBootDisplay` = `e00002f0` (no EFI start-up mode). |
| `setDisplayMode` (0098-0100) | Needs `AmdFbGamma` of `0xc018` bytes (`+0x01` = 1 linear); a smaller buffer panicked or froze. Then 0 after 774 ms. **Timing identical to the GOP's, no link training** (reuses the trained link). Differs: `DP_DTO0_MODULO` (Navi reference), VSTARTUP/VUPDATE, watermarks A-D, DRAM self-refresh, FMT, VSC SDP, three DMUB commands (pixel clock type `0x4c`, ABM). |
| Plane and flip (0101) | With the path's surface set (`+0x740/+0x750/+0x754`), `setDisplayMode` also programs HUBP0/DPP0 (same surface, its own DLG/TTU, CSC identity, linear output gamma). `updateSurfaceInfo` (the flip) = 0, no write for the same surface. |

The register remap 3.0.2 -> 3.1.6 is `docs/porte-610m/generated/dcnremap-302-to-316.hpp` (298 registers). The PHY
registers that are valid on 3.1.6 are listed in `generated/phyvalid-316.txt`.

## What changed since the dry runs (makes the DAL more feasible)

- **The DMCUB can be talked to from macOS.** Linux's firmware `0x06001800` runs; the commands are known to work; and
  the cache rule is known: every buffer shared with the DMCUB must be `CLFLUSH`ed (`carveFlush`, 0115). Apple's DAL
  expects to load and own the DMCUB itself (Navi firmware, its own windows): that part has to be replaced.
- **VBIOS-type commands for the transmitter, encoder and pixel clock** (the only way to drive the PHYs on 3.1.6; the
  VBIOS has no ATOM tables for them) are proven: `SET_PIXEL_CLOCK`, `DIGX_ENCODER_CONTROL`,
  `DIG1_TRANSMITTER_CONTROL` (see `display.cpp`, `hdmiout::enable`). On Navi the DAL runs ATOM tables for these, so its
  VBIOS calls would have to be translated into these DMUB commands.
- **IOPresentment's needs are known:** AGDC `0x711` type 0x10 and `0x921` for every display (0124), `ATY,fb_offset`
  per framebuffer (0120).

## Blockers to solve, in a sensible order

1. **The DAL's DMCUB handling.** Keep the DAL from restarting or reloading the DMCUB. Route its DMUB inbox commands to
   the running Linux firmware (our inbox, with `carveFlush`), filtering the dangerous ones (`ENABLE_DISP_POWER_GATING`
   on the eDP's PHY, PSR/ABM until understood). DMUB command layouts are mostly shared across DCN generations
   (Linux `dmub_cmd.h`); check each type the DAL sends (the dry-run logs list them).
2. **Seamless boot.** Stop the DAL from tearing down pipe 0 and power-gating the eDP's pipe at power-up, or let it tear
   down and immediately run a mode set and a flip, so the panel is dark only briefly. Linux's seamless-boot path
   (`dc_validate_boot_timing`, `link->link_state_valid`) is the reference.
3. **DCN 3.0.2 vs 3.1.6 differences.** Register remap (table exists); registers 3.1.6 does not have (drop);
   `DP_DTO0_MODULO`/DTO reference (stage-0 code rescales it); watermarks and DLG/TTU computed with Navi's DML
   (compare with Linux's dcn316 values; risk of underflow or flicker); DCCG and DSC differences.
4. **PowerPlay.** The DAL's IRI calls (`_PP_IRI_Call`) carry Navi 23 SMU messages (DCEFCLK hard minimum, display
   count, watermarks). They are answered 1 (not initialized) in the dry run; they need translating to SMU 13.0.8
   messages or answering safely.
5. **HDMI through the DAL.** Its transmitter, encoder and pixel-clock VBIOS calls become our DMUB commands (above).
   HPD and DDC on 3.1.6 already work from the kext.

## Progress since this handoff

- **0127, seamless boot (blocker 2), dry:** the teardown comes from `dc_config.power_down_display_on_boot` (DAL
  interface `+0x615`), which Apple clears only when its EFI left a start-up mode. `rmb-dal=b` / `k` (= `m` / `f`)
  clear it before powerUp. Result: **powerUp keeps pipe 0** (0 teardown writes; `S6_ACC_MODE` was clear). The mode
  set still cycles pipe 0 off and on, right after a boot-timing check (DIG0, `DP_DTO0_PHASE`, OTG0 control/blank,
  ODM source) that fails.
- **0128:** values and Apple callers (subtract `0x92000` from logged caller offsets for KC addresses). The mode
  set's teardown is `init_pipes` from `enable_accelerated_mode` (`dc_commit_state_no_check`, `0xc053be8`); it keeps
  only a stream with `apply_seamless_boot_optimization`, which needs `dc_config.allow_seamless_boot_optimization`
  (interface `+0x614`, never set by Apple).
- **0129:** `b` / `k` set `+0x614` too: no effect, the DAL's setMode recomputes it per mode set from the display
  slot's bit (`AmdFbDisplayPath` `+0xe8` bit 0 for slot 0).
- **0130:** `k` sets path `+0xe8` bit 0. **Result: the mode set keeps pipe 0** (only OTG0 locks, an idle DPG0
  write and HUBP0 underflow clears remain); seamless boot in the dry run is solved: interface `+0x615` = 0 before
  powerUp and path `+0xe8` bit 0 before each first mode set. It still gates pipes 1-3 (pipe 1 = HDMI). Next, for a
  live run: list what a live powerUp must still filter (DMCUB restart, the five
  `ENABLE_DISP_POWER_GATING`, `DCCG_GATE_DISABLE_CNTL` = 0, registers 3.1.6 lacks, DSC/pipe 2-3 PG, Navi SMU).

- **0131/0132, first live writes:** `rmb-dal=L` (= `k`) lets pipe-0 classes from NVRAM `rmb-dal-live` (hex,
  default `7`) reach the hardware during the mode set and flip; `rmb-dal=u` restores the GOP's values. Verified
  on the panel, one class per boot: `7` (FMT0, MPCC0 + output CSC, DPP0), `f` (+ DML: HUBP/HUBPREQ/watermarks),
  `1f` (+ OTG0/ODM0), `3f` (+ SDP): 179 DAL writes live, panel unchanged. Class `40` (output gamma LUT) turned
  the colours psychedelic in 0131 and stays out: the LUT data is monotonic and the gamma input linear, the
  suspect is the end point (`END_CNTL1` base 0, Linux 1.0) under 3.0.2 vs 3.1.6 field use. Open: the DAL writes
  `ODM0_OPTC_DATA_SOURCE_SELECT` `fff000` where the GOP and Linux have `fff00000` (no visible effect).
- **Next:** a live powerUp (blocker 1): DMCUB register writes stay dry, the DAL's DMUB inbox commands go to the
  running Linux firmware or are answered here (filter `ENABLE_DISP_POWER_GATING`, ABM, GPINT `STOP_FW`), and the
  power gating, `DCCG_GATE_DISABLE_CNTL`, pipe 1, PHY / UNIPHY and the 3.0.2-only registers stay dry.

## gopfb off: where it stands (2026-12-18, after 0135)

- **Done:** `-rmbdallive` (0133) runs the DAL at every boot (power-up and detection dry, seamless mode set live,
  classes `3f`). `rmb-dal=a` (0134/0135) builds Apple's fb 0 boot-display state (boot mode parser as an EFI
  start-up mode, controller paths at fb `+0x81d0`/`+0x81c8`, timing list, mode information) and Apple's own
  `getCurrentDisplayMode` / `getInformationForDisplayMode` / `getPixelInformation` / `getTimingInfoForDisplayMode`
  answer correctly (1920x1080 at 60 Hz, 7680 bytes/row, detailed timing 152.84 MHz). Mode ID `0x3000` is Apple's
  offline mode; the boot mode uses `0x2000`.
- **How Apple's modes work:** `getDisplayModeCount` = 1, `getDisplayModes` = `0x3000` (offline). Real modes are
  detailed timings installed by user space (IOGraphicsLib / CoreDisplay) through `setDetailedTimings`, with IDs
  in `kIODisplayModeIDReservedBase` space, each checked by `validateDetailedTiming`; the current mode is matched
  by its detailed timing (`getTimingInfoForDisplayMode`). gopfb answers neither (`kIOReturnUnsupported`) and
  gives fb 0 no EDID, so IODisplay installs no detailed timings today.
- **Step 1 done (0136-0138, `-rmbdalfb`):** the DAL run happens inside fb 0's `enableController` (13.6 s, before
  IOFramebuffer opens fb 0): full seamless mode set in 19 ms, 179 live writes, `updateSurfaceInfo` = 0, and fb 0's
  Apple boot-display state is kept (`rmb-dal=A` asks Apple's originals on it). Panel normal. The early run logs
  no per-access lines (they overflowed the kernel message buffer before the disk log writer started, 0136); its
  results are logged again at 30 s (`summary of the run in fb 0's enableController`). At that time HUBP0 scans the
  GOP console out of VRAM +0 (0138: offset 0 is a valid path surface).
- **Step 2, design notes:** Apple's mode information has flags 0 (gopfb: Valid | Safe | Default | Native) and
  its current depth index is 1 of max 1 (gopfb: 0 of 0), with 8 bpc / 32 bpp at depth 1. Before IOFramebuffer
  sees Apple's answers: check what Apple's depth 0 is (`getPixelInformation(0x2000, 0)`) and what its
  `connectFlags` says for `0x2000`, since user space needs a valid flag and a depth whose pixel format matches the
  surface the kext flips (32 bpp, 8 bpc). A dry `A`-style comparison of those first, then the switch.
- **Step 2 done (0139/0140, `-rmbdalfbq`):** IOFramebuffer uses Apple's mode `0x2000` with its detailed timing
  (`IOFBConfig` `TM`, `IOFBCurrentPixelClock` 152840000), one depth (Apple's depth 1, 32 bpp; Apple's depth 0 is
  16 bpp), Valid | Safe | Default | Native added (Apple gives 0, its `connectFlags` sets none). Panel normal.
- **Step 3 notes:** once user space gets the EDID and Apple validates detailed timings, it installs modes with
  IDs in `kIODisplayModeIDReservedBase` space and may switch to its own ID for the same 1920x1080 timing; until
  Apple's `setDisplayMode` runs (step 4), `setDisplayMode` must accept any mode whose timing equals the kept one
  (a no-op) and refuse the rest.
- **Step 3 coded (0141, `-rmbdalfbe`, works from 0144):** Apple's `hasDDCConnect` / `getDDCBlock` read the DAL sink's
  EDID (no AUX); `validateDetailedTiming` / `setDetailedTimings` are Apple's, run in the dry window; only the kept
  timing is valid until step 4. Test order: `rmb-dal=A` (log `dalfb: step 3`: EDID same as the AUX read, validation
  0 with no writes, installed ID answered with the same timing), then a boot with `-rmbdalfbe`.
- **0141 run:** the EDID part is right (same as the AUX read); validation and installation never ran, because
  `inWindow` tested `gopfb::gOn` instead of `daldry::gOn`. Fixed in 0142.
- **0142 run: kernel panic** in Apple's `validateDetailedTiming`: fb `+0x8a38` (AGDC) is NULL, because only Apple's
  `enableController` sets it. 0143 sets it for the call and checks the other objects first.
- **0143 run: the step 3 checks pass** (validation and installation 0, nothing written). To repeat `rmb-dal=A`,
  delete the old NVRAM value first.
- **0143 boot with `-rmbdalfbe`:** clean, but macOS never asked for the EDID: IODisplay wants `'hddc'` answered first.
  0144 answers it.
- **Step 3 done (0144, `-rmbdalfbe`):** macOS reads the panel's EDID through Apple's framebuffer. User space sent no
  detailed timings (the EDID's only one is the boot mode; no `IOFBScalerInfo`), so validation and installation are
  proven by `rmb-dal=A` only. In step 4 fb `+0x8a38` (AGDC) is used unchecked only when fb `+0x5fc` is not 0.
- **Step 4 notes (read, not run):** Apple's `setDisplayMode` needs `prepareVRR` guarded (NULL presenter) and gopfb's
  `ATY,fb_*` values put back; flips, aperture and cursor can stay gopfb's. The panel has one timing, so other
  resolutions are scaled modes: only the viewport changes, no link work. User space offers them once
  `reportCapabilities` has published `IOFBScalerInfo`. Order: dry (0145, `rmb-dal=D`, done), then live.
- **0145 run:** Apple's `setDisplayMode` works dry for the boot mode and for 1280x720 scaled up (no link, PHY or VBIOS
  work). For the scaled mode the DAL tears pipe 0 down and rebuilds it, partly with registers of live class 8 (HUBP0
  blank and clock): do not run it live with the classes as they are. Replay the end state only (scaler `41b9`-`41da`,
  viewport `3aaa`-`3ab0`, pitch, DML) under the OTG0 lock, and reset gopfb's tiling cache (`3aa6` becomes 0).
  0146 (`rmb-dal=Z`) does that with the compositor's surface, pitch and tiling. Run: the zoom showed for about 100 ms,
  then the test ended on a HUBP0 underflow (sticky status: at the switch only, or continuous, not known yet); the
  restore was clean.
- **0147 run:** the same setup held the scaled picture for the full 5 s; the underflow is not continuous (exact count
  lost with the kernel messages of the login). Run tests a few minutes after login, not during it.
  Second run: no underflow at all, switches included. The scaler path (end state under the OTG0 lock) is ready for
  macOS: `IOFBScalerInfo`, scaled timings accepted, gopfb's sizes (flip bounds, aperture, AGDC `0x711` / `0x921`,
  cursor, `ATY,fb_*`) following the mode.
- **0148 (`-rmbdalscale`, `features.sh on dalscale`):** does that; macOS switches to 1344x756 and 1280x720, clean picture and no underflow
  from 0149 (0148 had a dark grid: coefficients written before the tap count), also after a restart. 1600x900 works
  too, with a display override (`scale-resolutions`). Open: sleep and HDMI while scaled; the switch happens with the first flip
  of the new size. Log lines `scale:`; every timing user space asks for is in `gopfb: validateDetailedTiming`.
- **Next steps, in order, each behind its own switch:**
  1. Run the DAL sequence and the fb 0 state setup in `enableController` (fb 0, before IOFramebuffer opens it),
     not 30 s later, and keep the state (no restore).
  2. fb 0's mode questions answered by Apple's originals (current / information / pixel / timing; mode list =
     the boot mode), `setDisplayMode` of the current mode a no-op; gopfb keeps the aperture (the GOP surface),
     flips, cursor, interrupts, AGDC.
  3. `hasDDCConnect` / `getDDCBlock` (the panel's EDID, which the DAL reads) and `validateDetailedTiming` /
     `setDetailedTimings` to Apple's, so user space installs the EDID's modes.
  4. Apple's `setDisplayMode` (it sets up framebuffer memory of its own, `updateResourceConfiguration`, then the
     DAL mode set): needs the aperture, flips (`AmdFbPresenter`) and cursor moved to Apple's together.
  5. Interrupts (`'vbl '` from OTG0's real vblank through IH instead of the timer), then gopfb's remaining routes.
     Order: vblank / vupdate interrupts, `AmdFbPresenter` (flips, colour matrix, gamma, linearization: all in the
     `'amtr'` transactions, not in `setGammaTable`), cursor, aperture, then brightness, AGDC and `enableController`.
     0150 (`rmb-dal=I`) asked interrupts and gamma dry; 0151 (`rmb-dal=V`) ran the interrupts live for
     10 s: 602 / 602 / 602 with gopfb's ticks. 0152 (`-rmbdalvbl`) keeps them on and gives macOS Apple's
     `'vbl '`: works (short run; sleep/wake not tested). 0153 (`rmb-dal=T`) ran `AmdFbPresenter` dry: works,
     a flip alone is 12 writes. 0154 (`rmb-dal=C`): Night Shift's colours live for
     15 s, right on the panel, with the gamma table written properly (reading
     `MPCC_OGAM_LUT_DATA` moves its index: that spoiled 0131). 0155 (`rmb-dal=R`): the
     presenter live for 60 s, filtered by register: 3149 of 3149 flips right and 648 colour changes
     in two runs, no errors, Night Shift looks right. 0156 (`-rmbdalpres`): for good
     from boot, works, also across scaled resolutions (short run). 0157 (`-rmbdaltxni`): `'txni'` is Apple's
     event, fired from the vupdate interrupt once the flip is taken; the presenter's own vupdate handler and its
     post surface update are not run. Works: 19529 of 19529 retired by the interrupt in 11 min, 0 by the timer,
     at most one frame after the transaction; smooth movement (sleep/wake, HDMI not tested). Cursor: 0158
     (`rmb-dal=K`) read Apple's `AmdCursor` (never initialized here: `setupCursors` is in the controller's `powerUp`) and its
     buffers (Apple's reserved VRAM from +0), and ran the DAL's cursor calls dry; 0159 (`rmb-dal=X`) ran it live for 60 s:
     right on the panel; 0160 (`-rmbdalcur`) for good, unscaled and without the HDMI mirror: works from the login window. Aperture:
     0161 (`rmb-dal=W`) found Apple's path without framebuffer memory (+0x740 / +0x748 0, no AGDC configuration sets);
     0162 (`-rmbdalapt`) gives it macOS' screen at `ATY,fb_offset` (+16 MB) and answers the aperture as Apple's does: works.
     Brightness: Apple's framebuffer has no `'bklt'` / `'brgt'` (the DAL's backlight code is only for its own panel power
     sequence), so gopfb's PWRSEQ0 PWM stayed until 0178, which calls the DAL's own PWM routine. AGDC: 0163 (`rmb-dal=G`) found Apple's 0x711 the same as gopfb's and
     0x921 the same picture with a link and a stream; 0164 (`-rmbdalagdc`) gives fb 0's 0x711 scaler and 0x921 back to
     Apple's (gopfb's scaler when scaled): works. Next: Apple's `enableController`, read in 2026-12-19:
     `AmdRadeonFramebuffer::enableController` (`0xbf68d94`), in order: fb lock (vt 0x278); controller `isHwValid` and
     **`powerUp` (controller vt 0x858: the whole power-up, `createAgdc`, `setupCursors`, the DAL's `powerUp`, which in
     the 0095 dry run restarted the DMCUB, sent `ENABLE_DISP_POWER_GATING` and tore pipe 0 down)**; fb `+0x8a38` =
     `getAgdc`; `+0x81d0` / `+0x81c8` = connected / active path; `+0x89a4` bits from `getFeatures` (vt 0x920); the
     presenter: `createWithInfo` (fb, controller, active path, work loop vt 0x688, the `'txni'` event from the interrupt
     manager +0x8a58 vt 0x150, gamma +0x8a08) -> `+0x8a28`; `initializeBootDisplay` (ends in Apple's `setDisplayMode`);
     `initializeFixedDisplayBinding`; `initializeHdcpUpstream` (an event source on the work loop);
     `reportCapabilities` (+ `_LinkInfo`, `_I2cInfo`: properties such as `IOFBScalerInfo`);
     `registerPowerManagementCapabilities` (power states with IOPM: cannot be undone); AGDC `waitForAGDCReady`,
     `notifyFramebufferReady(fb)`; unlock; `+0x89a4 |= 4`. So it cannot run as it is: the controller's `powerUp` is
     what this driver replaces piece by piece (the DAL run of -rmbdalfb, `createAgdc`, `initializeCursor`). What is
     done already: the paths, the boot display without `setDisplayMode` (0134/0136), a presenter (but a separate
     object, not in `+0x8a28`), the scaler properties (0148), the cursor, AGDC answers. Left: `+0x8a38` for good,
     `+0x89a4` from `getFeatures`, Apple's presenter in `+0x8a28` with the `'txni'` event, fixed display binding,
     HDCP upstream, `reportCapabilities`, power management, `notifyFramebufferReady`; then Apple's
     `enableController` itself with the controller's `powerUp` answered by the kext.
     0166 (`rmb-dal=E`) read the rest: the fixed display binding binds nothing on Apple's side either, `reportCapabilities`
     writes no register; 0167 (`-rmbdalen`) sets `+0x8a38`, `+0x89a4 |= 0x200 | 4` and runs `reportCapabilities`
     (gopfb's `IOFBScalerInfo` kept): works. Left: variable refresh (0x80), the presenter in `+0x8a28`, power
     management (cannot be undone), HDCP upstream, `notifyFramebufferReady`.
     0168: the presenter's `+0xf0` is set, so Apple no longer prints `Invalid TG (-1)` for every transaction. HDMI works
     with all of these on (0167, 0168); scaled resolutions were refused while HDMI is connected until 0170. The scaled flips by Apple (0169,
     `-rmbdalscflip`): work at 1600x900 and 1344x756. Scaled with HDMI connected, and HDMI plugged in while scaled (0170,
     `-rmbdalschdmi`): works. 0171: the HDMI pipe has the monitor's own DLG timing (the first lines were black before).
     `0172` (`-rmbdalcursc`): Apple's cursor while scaled too; the DAL wants positions in the panel's pixels and turns them into the surface's, so they are rounded up to come back exactly, checked dry before each takeover. Works at 1600x900 and 1344x756, with HDMI connected. `0173` / `0174` (`rmb-dal=H`, dry): the DAL finds the HDMI monitor (its I2C answered by the kext) and sets its mode on pipe 1, as the kext's own; the cursor lands right, a flip to a new address is not tested yet. Taking fb 1 off again drops pipe 0's plane in the DAL too: never live. `0174` also made the IRQ watchdog wait for a storm of 3 s (one burst at a mode switch had stopped the GPU). `0175` (dry): an `AmdFbPresenter` of fb 1's own takes macOS' HDMI flips, 12 writes each. `0176` (`-rmbdalhdmi`): those flips live, the monitor stays in the DAL while it is plugged in; it is taken out, dry, when unplugged and before a scaled mode is computed for the first time. `0177` (`-rmbdalhcur`): the HDMI cursor through the DAL's own cursor calls, images still converted by the kext. Both displays' flips and cursors are Apple's now. `0178` (`-rmbdalbl`): the panel's brightness through the DAL's `dce_driver_set_backlight` (the eDP link's panel control); macOS' level still arrives at gopfb. `0179` (`-rmbgopoff`): Apple's parts wait up to 3 ms for the DAL's window instead of gopfb filling in; `gopoff:` lines count what gopfb still writes. `0180` (`-rmbscfast`): after a mode switch Apple's flips are back in 8-52 ms and its cursor in 24-117 ms (2.2 and 2.5 s before). `0181` (`-rmbnogop`): no spare gopfb for what Apple has; what fails stays owed and is asked of Apple again every 20 ms, and if Apple's part stops for good the picture stands still until a restart (60 minutes on the panel: nothing had to be asked again). Left with gopfb: the answer to `enableController`, the first 3-8 s after macOS starts drawing, the first flips of a mode (they program the scaler), HDMI's first seconds after it is plugged in, the time around sleep, and without `-rmbnogop` the fallbacks. The first enable was looked at on 2026-12-19 (see the changelog): nothing to move, the panel is lit by the firmware and the first mode set has been Apple's since 0138. The rest of Apple's `enableController` belongs to sleep / wake.
     Night Shift needs linearization, matrix and gamma together. `rmb-dal=I` refuses
     while `-rmbdalvbl` is on (0153): it would unregister the live interrupts. Do not route a function with a RIP-relative instruction in its first bytes when its original is needed.

## Safety rules learned the hard way

- A dry run that shadowed another thread's IH write stopped the IH ring and broke the machine (0095). Only the DAL
  thread may be inside any window; IH/GC registers never are.
- A gamma buffer that was too small panicked (0099/0100): check every structure size Apple passes (`AmdFbGamma` =
  `0xc018` bytes).
- Anything that touches PHY A (the eDP) can leave the panel dark until a reboot; test PHY-affecting steps with a way
  back (the kext's own eDP link retrain exists: `edplink:`).
- One test per reboot, label checked in the installed kext before each test, `rmb-*` NVRAM requests one-shot.

## Workflow (same as the HDMI work)

- Build tree `~/fzdrv/src/mendocino/src/RembrandtGfx`, `make LD=ld FWSRC=$HOME/fzdrv/src/fw-host` (`fw-host` holds
  Linux's DMCUB `0x06001800`).
- Label line in `kern_start.cpp`: the number of the patch. (Up to `0181` the committed source said `0093`.)
- Patches go to `docs/porte-610m/patches/` (`git format-patch -1 --start-number N`, From hatsn71).
- Undefined-symbol check: `nm -u RembrandtGfx | LC_ALL=C sort | LC_ALL=C comm -13 <(LC_ALL=C sort docs/porte-610m/setup/kext-undefined.txt) -`.
- Stage the kext in `~/Radeon610M-kexts/NNNN/`, install with `~/kext-install/deploy-kext.sh`, and check the label in
  `/Volumes/EFI/EFI/OC/Kexts/RembrandtGfx.kext`.
- The log is `/private/var/log/rmb-msgbuf.log` (from the last `disklog: new boot`).
- Disassembly of Apple's kexts: `~/Radeon610M-kexts/tools/kc/` (`kc.py` symbols, `dis86.py <hex> <n>`, `xref.py <bundle> <hex>`).
- Boot-args are in OpenCore's `config.plist` (SIP blocks `nvram boot-args`); `installer/features.sh` edits them
  (`daldry` is the dry-run flag).
