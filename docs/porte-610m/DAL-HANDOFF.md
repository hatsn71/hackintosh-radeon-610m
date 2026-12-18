# Apple's DAL on the Radeon 610M: where it stands and how to start (handoff, 2026-12-18)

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
- Label line in `kern_start.cpp`: set it to `0093` before committing a patch, then to the patch number to build.
- Patches go to `docs/porte-610m/patches/` (`git format-patch -1 --start-number N`, From hatsn71).
- Undefined-symbol check: `nm -u RembrandtGfx | LC_ALL=C sort | LC_ALL=C comm -13 <(LC_ALL=C sort docs/porte-610m/setup/kext-undefined.txt) -`.
- Stage the kext in `~/Radeon610M-kexts/NNNN/`, install with `~/kext-install/deploy-kext.sh`, and check the label in
  `/Volumes/EFI/EFI/OC/Kexts/RembrandtGfx.kext`.
- The log is `/private/var/log/rmb-msgbuf.log` (from the last `disklog: new boot`).
- Disassembly of Apple's kexts: `~/Radeon610M-kexts/tools/kc/` (`kc.py` symbols, `dis86.py <hex> <n>`, `xref.py <bundle> <hex>`).
- Boot-args are in OpenCore's `config.plist` (SIP blocks `nvram boot-args`); `installer/features.sh` edits them
  (`daldry` is the dry-run flag).
