# The panel after an S3 wake (Radeon 610M): research, 2026-12-21

> The steps `0206` to `0241` named here are two patches now: `0206` (steps to `0226`, the GPU) and `0227` (steps to
> `0241`, the panel). The switches (`-rmbnos3edp`, `-rmbs3nocg`, ...) and the `s3 edp` / `s3 probe` log lines are gone
> since `0242`.

Status after kext `0226`: the GPU comes back from S3 with its GART, the IH and the engines' interrupts (no
"not hung", no GPU restart, no WindowServer watchdog panic; the system kept running ~95 s after the wake). The
panel stays dark. This file is the research for lighting it again, before any patch.

## The state at the wake (0226 run)

`DMCUB_CNTL 0`, `SCRATCH0 0` (no display firmware), `OTG0_CONTROL 100` (OTG0 off), `PWRSEQ0 CNTL 30000
STATE 14` (panel power sequencer off), `DOMAIN0/1_PG_STATUS 10000000` (powered), `BL_PWM_PERIOD 1` (PWM at reset).
The three `AmdRadeonFramebuffer`s stay at power state 0. Everything the GOP set up at boot is gone, and the
firmware does not run the GOP again on an S3 resume.

## What Apple does at a wake (AMDRadeonX6000Framebuffer, 25G342)

`AmdRadeonController::wake` (`0xbfa20ae`), only when the controller is not enabled yet (flags `+0x5f18` bit 1 clear):

1. `AmdDeviceMemoryManager::resume` (`+0x78f8` vt `0x128`)
2. `isPoweredUp` (vt `0x870`); if not: `restoreBistTrainingParameters`, `AmdBiosParserHelper::powerUp` (ASIC init)
3. `+0x5f18 |= 1`, `messageAccelerator(7)` (`AMDHardware::willWake`)
4. `AmdInterruptManager::wakeInterrupts` (`+0x7978` vt `0x168`) **(0226 does this)**
5. `AmdPowerPlayHelper::wake` (`+0x7928` vt `0x1a8`: PPLIB resume, `initializePowerTuneParameters`)
6. `AmdDalHelper::wake` (`+0x7938` vt `0x130`): if `+0x2cc` bit 0, the DAL interface `[+0x48]` vt `0x38` (DAL
   resume), then `+0x2cc |= 2`
7. `messageAccelerator(6)` (`powerUpHW`), `+0x5f18 |= 2`, `FB_Boot_ControllerEnabled` = 1

`::sleep` mirrors it: `AmdDalHelper::sleep` (DAL vt `0x30`), `AmdPowerPlayHelper::sleep`, `sleepInterrupts`,
`messageAccelerator(0x11)` (`internalDidSleep`), `AmdDeviceMemoryManager::suspend`. The framebuffers' own
power-state changes then run Apple's `setDisplayMode`, which does the link work.

## Why Apple's DAL cannot light the panel here

The DAL on this GPU never brought the eDP up from cold, even at boot (see `DAL-HANDOFF.md`): its power-up runs dry,
its mode set runs live only for pipe 0's register classes `3f`, and it reuses the link, PHY, PLL, panel power and
DMCUB the GOP left. A live DAL resume would hit every blocker listed there at once: it reloads the DMCUB with Navi
firmware, sends `ENABLE_DISP_POWER_GATING`, drives the PHY through ATOM UNIPHY tables 3.1.6 lacks (they must become
DMUB VBIOS commands), writes 3.0.2 registers, and sends Navi 23 SMU messages. So the wake has to rebuild what the GOP
did, in the kext, the way `hdmiout::enable` builds pipe 1 from nothing.

## Linux's order for an eDP after resume (DCN 3.1, amdgpu_dm)

`dm_resume` -> `dc_resume` -> `dcn31_init_hw` (clocks, DCCG, DCHUBBUB, `bios_golden_init` = VBIOS `PIPE_INIT`
global + per-pipe `DISABLE` when the VBIOS is not in accelerated mode, i.e. after S3) -> `dmub_hw_init` (DMCUB
loaded again through the PSP) -> `dc_commit_streams` -> `link_set_dpms_on`:

1. panel power: `edp_power_control` -> VBIOS `LVTMA_CONTROL POWER_ON` (DMUB), wait for HPD
2. `dccg31_set_dp_dto` (OTG0 on DP DTO0; for DP no `SET_PIXEL_CLOCK`)
3. `DIG1_TRANSMITTER_CONTROL ENABLE` for UNIPHY A in DP mode, lane count, symbol clock = link rate
4. link training over AUX (TPS1 clock recovery, TPS2/3 equalization), `DP_LINK_TRAINING_COMPLETE`
5. stream: OTG0 timing, ODM0/OPP0, DIG0 front end <- OTG0, back end <- front end, `DIGX_ENCODER_CONTROL`, DP
   video stream on, OTG0 on, unblank; the plane (HUBP0/DPP0/MPCC0) fetches the surface
6. backlight: `PANEL_CNTL` / PWM, `LVTMA_CONTROL` backlight on

## Building blocks already in `display.cpp` (from the 680M port and the HDMI work)

| Need | Present |
|---|---|
| DMCUB with Linux firmware via the PSP | `dmubLoad()` (`hdmiout:`; refuses when pipe 1 is set up; `gLinuxDmub` must be cleared after S3) |
| VBIOS-type DMUB commands | `hdmiout::cmd(Ring, ...)`: `SET_PIXEL_CLOCK`, `DIGX_ENCODER_CONTROL`, `DIG1_TRANSMITTER_CONTROL` |
| eDP panel power | `gEdpOnCmd` (the LVTMA `POWER_ON` pair as DAL sent it on the 680M), `revivePwrseq0()` (PWRSEQ0 soft reset + saved values, DIGON override = VDD) |
| Link training | `edpTrain(bw, lanes, ...)`, `dpcdRead/dpcdWrite`, `dp0Pattern`, `edpLinkCheck` |
| Pipe registers | the 89 HUBP registers of `MirHubp`, the pipe-0-to-1 copy of 0117 (OTG/ODM/OPP/DPP/MPCC lists) |
| Backlight | `savePwrseq0` (saved at boot: `PWRSEQ0 CNTL 30011 ... BL_PWM_CNTL c000d050 PERIOD c0d05`), `dmubBacklight` |

680M lessons in the comments that apply: after S3 the PHY died ~10 ms into training without the VBIOS `PIPE_INIT`
golden init (`gDcnCold`, s3wake6); PWRSEQ0 can be dead (bus timeouts) and needs a `DCIO_SOFT_RESET` pulse; a
redundant eDP `POWER_ON` and the type `0x4c` (FAMS) command hung the firmware; COMBO PHY PLL power-downs hung it too.

## Plan for one patch (0227, `-rmbs3`, opt-out `-rmbnos3edp`)

Written as kext `0227`. What it does beyond the plan below: DMCUB `REGION4` is saved and written back before the firmware load (`dmubLoad` keeps the GOP's, which the firmware needs to find its PHYs; S3 zeroes it); DCN 3.x has no `OTG_BLANK_CONTROL`, so unblanking means restoring `DPG0_DPG_CONTROL`; `OTG0_OTG_MASTER_EN` stays off until step 7. The registers are saved at the first `WillSleep`, not at `powerOff`, so the panel is still lit.

At the sleep (next to `ihSave`): save the DCN registers pipe 0 needs (DCCG DTO0/rates, DCHUBBUB/DCN_VM, HUBP0/
HUBPREQ0/HUBPRET0, DPP0, MPCC0/MPC_OUT0, OPP0/FMT0, ODM0, OTG0, DIG0 FE/BE, DP0, PWRSEQ0/BL PWM) and the link
(DPCD `0x100`/`0x101` as trained). At the wake, from the wake thread after `rmbS3IrqWake`, step by step, each step
logged (`s3 edp N ...`) and stopping at the first failure, like `hdmiout::enable`:

1. diff the saved DCN registers against the wake values (what S3 cleared), log the count per block
2. `dmubLoad()` (Linux DMCUB via the PSP), then VBIOS `PIPE_INIT` golden init (the 680M lesson)
3. panel power: `revivePwrseq0` / LVTMA `POWER_ON`, wait for HPD (`AUX_SW_RX_HPD_DISCON` clear)
4. global and pipe-0 registers written back in Linux's order (clocks, DCHUBBUB, then OTG0/ODM0/OPP0, plane)
5. `DIG1_TRANSMITTER_CONTROL ENABLE` (UNIPHY A, DP, saved lanes and link rate), then `edpTrain`
6. DIG0 FE/BE and DP0 video stream on, OTG0 on, unblank; check OTG0 counts frames and HUBP0 fetches
7. backlight: PWM back to the saved duty

The diff of step 1 also tells which registers are really lost, so the next round (if any) is aimed, not guessed.

## After the 0228 run (2026-12-22): what the logs and the GPU restart report say

- PWRSEQ0 was alive at step 1 (`CNTL 30000 STATE 14 PERIOD 1`) and read all 0 at step 4. Between the two: DMCUB load and
  release, golden init, DCCG/DCHUB write-back. On the 680M it died ~16 ms after the DMCUB release (`dmub.cpp`, `z10_disable`).
- Linux sets `disable_z10 = true, /*hw not support it*/` for DCN 3.1.6 in its debug options, and its boot options on this
  laptop are `0x80` (no `z10_disable`). What DCN 3.1.6 has is VBIOSSMC `0x12` `SetDisplayIdleOptimizations` (`df_request_disabled`,
  `phy_ref_clk_off`, `s0i2_rdy`); Linux sends 0 when a display goes on (`dcn316_update_clocks`). Message `0x16` does not exist here.
- GFX: `RB0 rptr 80 wptr 200`, PFP's last packet `c0032200` (`COND_EXEC`), `CP_STAT 94008200` (PFP, CE and ROQ busy, ME idle), no
  stall bit, no VM fault. Frame 1 after the wake completed; frame 2 came 0.65 s later and never moved. The earlier hangs of
  21 December are another case (`rptr b1`, stopped at the `INDIRECT_BUFFER`, page tables not updated).
- `golden guard` is not involved: the golden registers were right in every run.

## After the 0229 run (2026-12-22)

- PWRSEQ0 alive after every step (DMCUB load, golden init, write-backs) once the panel is powered first; `ZSC_STATUS` 800 -> 810 as
  on the 680M, harmless here. After the `LVTMA POWER_ON` command it read `30000`/`14`, its reset state.
- AUX0 `5418`-`541b` (DPHY TX/RX control) are at reset after S3 and were written back only in step 5, after the sink had been asked.
- GFX: `SetDisplayIdleOptimizations(0)`, the clock votes (all granted) and `z10_disable` did not stop the hang. RB0 stood at
  `80`/`80`, idle, 0.6 s after the power-up; the next frame never got past its `COND_EXEC`.
- In `0220`-`0222` GFX ran for a minute with idle gaps of seconds after the wake. Since then the engine interrupts are back
  (`0225`/`0226`, with them the CP's idle interrupts) and the DMCUB is reloaded (`0227`). `0226` says nothing either way: hardly any
  GPU work ran after its wake.
- Boot order: RLC loaded by the PSP, then `DisallowGfxOff` (`smu_hw_init`). Wake order until `0229`: the other way round.
- `DCHUBBUB_ARB_DRAM_STATE_CNTL` (`0x39bc`) is `1002` under macOS (self-refresh forced off), and was in none of the saved groups.

## After the 0230 run (2026-12-22)

- Panel: `PWRSEQ0` `30011`/`41f` to the end, backlight on (seen by the user), sink silent for 500 ms. Linux's `acquire_engine` enables
  AUX with an `AUX_RESET` pulse; the kext only set `AUX_EN`.
- GFX: same hang (`RB0` `80`/`280`, `COND_EXEC`), the KIQ on MEC2 stops too, SDMA0 goes on, no VM fault. `GC` registers unchanged,
  `SMUIO_GFX_MISC_CNTL 4`: not GFXOFF.
- Correction: the hang after idle did not exist in `0224`. Its GFX channel 29 went from stamp 1 to 3 to 10 (396-424 s) after ~75 s
  without work. New since then: message `0x1b` / `wakeInterrupts` (`0225`, `0226`) and the DMCUB (`0227`).

## After the 0231 run (2026-12-22)

- GFX: solved in this run. `RB0` went `80` -> `200` before and stayed idle and healthy after the DMCUB load. `RLC_CGCG_CGLS_CTRL` was
  `363f` (CGCG and CGLS on), `363c` after the wake; `CP_INT_CNTL_RING0` idle interrupts masked. Which of the two did it is not known.
- AUX0: `SW_STATUS a1` = done + RX timeout, HPD fine, arbitration fine, all AUX0 registers as before the sleep, also with PHY A on.
- Never saved: `VTG0_CONTROL` (`0x39ed`, `84660000` when lit) and the DCIO pads (`0x5d90` ...). Found by listing the pipe 0 registers
  that are non-zero in the lit macOS capture (`linux-capture/macos-0110-regs-raw.txt`) but absent from `dcnsnap.hpp`.

## After the 0232 run (2026-12-22)

- AUX: solved. `0x5d90` was `cf400000` (I2C) after the wake; with `cf410000` the sink answered at once (`caps 0a 82`).
- Order: the DIG back end and DP0 registers are clocked by the PHY. Written before TRANSMITTER ENABLE they time out
  (`RBBMIF_INT b00155c4`, byte address `0x155c4` = register `0x5571`) and read 0; `DP_CONFIG` 0 then meant one lane.
- WindowServer: the spin report resolves to `extGetCurrentDisplayMode` -> `_extEntry` -> `sleepGate`. `_extEntry` waits while
  `pagingState` is 0 (`IOFramebuffer` + `0x199`, bit `0x20` in 25G342; the waiters sleep on + `0x188`). `systemWork` clears it at the
  sleep, `handleEvent(kIOFBNotifyDidWake)` sets it, on the controller's power thread only.

## After the 0233 run (2026-12-22)

- The panel lit with noise. The disk log ends at 257.5 s, the DidWake replay's watch; the next boot's kernel started at 10:13:11, so the
  reset came within about 3 s of the display step. No panic report. AppleSMC's "shutdown cause 5" says nothing here.
- Noise: `DCSURF_PRIMARY_SURFACE_ADDRESS` (`0x3aca`) latches the address when written; `_HIGH` (`0x3acb`) has to be in first
  (`hubp2_program_surface_flip_and_addr`). The write-back went upwards, so HUBP0 fetched `0_110e2000`. Not proven, no log.
- The reset has three suspects, in the order `0234` runs them: the pipe itself (PMFW / data fabric), the fetch from the wrong address,
  and WindowServer's first GPU work after a wake, which no earlier run had reached.

## After the 0234 run (2026-12-22)

- Noise on the colour squares too. The DPG makes them after HUBP and MPC, so memory, address and colour curves are ruled out as its only
  cause. Training was clean (`77 00 81`, one try). Lit, `DP_DPHY_INTERNAL_CTRL` (`0x55cf`) is 1 = eDP panel mode; Linux sets DPCD `0x10A`
  bit 0 to match it before every training (`dp_set_panel_mode`), the kext did not. TPS1/TPS2 are sent unscrambled.
- GFX, correction to the 0231 section: not solved there. All runs since `0227`:

  | Run | Frames before the DMCUB / display step | First frame after it |
  |---|---|---|
  | `0228`-`0230` | (step ran first) | hung |
  | `0231` | completed (`RB0` to `200`) | none sent |
  | `0232` | completed (`RB0` to `980`) | none sent |
  | `0234` | none after the power-up's own | hung (`80`/`200`) |

- The hang: PFP and CE busy parsing, no VM fault, the KIQ on MEC2 stops too, SDMA goes on. One thing those three share and SDMA does not
  is microcode fetched from the TMR. Not proven; `0235` logs their instruction pointers.
- The `0233` reset did not come back. `S5_RESET_STATUS` was `80800` at the boot after it (bits 11, 19: CF9 write of 6), `200800` after this
  run's panic.

## After the 0235 run (2026-12-22)

- Panel mode: DPCD `0x10A` was 1 and `0x107` was `10` before the sleep; `0x10A` reads 1 again after the training. `SURFACE_EARLIEST_INUSE`
  shows the right address (`f4_1002a000`), 60 Hz, no underflow. Whether the picture was clean was not reported.
- The display step ran between the last GFX `LOAD_IP_FW` and `AUTOLOAD_RLC`. `RLC_RLCS_BOOTLOAD_STATUS` stayed 1 (RLCG IRAM loaded, not
  complete), every `CP_*_IC_BASE` stayed 0, the KIQ failed, `AMDHardware::powerUp` returned 0, and `display_mode_did_change` panicked.
- Common to this and to the CP hangs: engines that fetch from the TMR (`4_3f400000`, 10 MB). SDMA's microcode is on chip.
- amdgpu does the same steps on this laptop without harm (`linux-capture/C5`), so the order or one of our own write-backs is suspected,
  not the DMCUB as such.
- `0236` primes the CP's instruction caches after every part (`CP_*_IC_OP_CNTL`). If the first probe already fails, the method does not
  work on GC 10.3.7 and the log says so.

## After the 0236 run (2026-12-22)

- Picture clean with panel mode 1 (the user saw the last desktop): the noise of 0233/0234 was the scrambler mode.
- `LOAD_IP_FW` for the DMCUB right after `SETUP_TMR`, TOS status 0. All GFX images were then accepted, but the autoload stopped at
  `BOOTLOAD` 1 with `RLC_GPM_STAT` b40016, exactly as in 0235. The DMCUB was not running and no display register had been written. So the
  PSP load alone is enough. With the load after the autoload (0228-0234) the RLC finishes and the CP hangs at a later fetch.
- Order does not matter, so it is not an overwritten image but something that stays: the TMR is no longer readable for GFX. Not proven.
  Known differences to Linux and to a normal boot, where the same load is harmless: after S3 no GOP has loaded a DMCUB before.
- `0237` avoids it: DMCUB from plain VRAM (`dmub_dcn31_backdoor_load`: `SEC_CNTL` 0x368e, CW0/CW1), else the CP's `IC_BASE` in plain
  VRAM (`gfx_v10_0_cp_gfx_load_*_microcode`) while the CP is still halted. Both use VRAM +C80000, up to +D88000. Whether these registers
  take CPU writes on a retail GC 10.3.7 / DCN 3.1.6 is what the log will say (`s3 dmub direct`, `s3 cp ucode`).

## After the 0237 run (2026-12-22): S3 works

- The DMCUB's security registers take CPU writes after an S3 (`SEC_CNTL` 900 > 2000, CW0 offset reads back). Its firmware ran from plain
  VRAM +C80000, ready within 5 ms, version 06001800, and took every command. No PSP load, so the CP's microcode stayed in the TMR and
  the second way was not used (still untested).
- Training first try, picture on 6.7 s after the full wake, WindowServer released at 8.3 s, then up to 60 flips/s with changing surfaces.
  RB0 kept moving, IH too, no GCVM/MMVM fault, `recoveryCount` 0, same boot and same WindowServer minutes later.
- `cp s3: RB0 does not move` in that log is a false alarm: the kext compares the wrapped read pointer (ring size 0x20000 dwords) with
  the write pointer, which does not wrap.
- Left: the fixed 5 s wait before the kext powers the GPU up, repeated and long sleeps, battery (clock gating stays off after a wake,
  power cost not measured), HDMI after a wake, and removing the probes.
- Not the GPU, but seen in the same wake: Bluetooth stayed off, its USB requests time out (`0xe00002d6`, none before the sleep).

## 0238 (2026-12-22, untested)

- Wake times in 0237, seconds after the full wake: powerUpHW 5.0, AMDHardware up 6.4, picture 6.7, WindowServer released 8.3.
- The 5 s, the 1.5 s interrupt watch and the VRAM/GART scans are gone. HWLibs' own part (page-table clean, PSP, RLC) is about 1.2 s.
- If GFX hangs some time after the wake, try `-rmbs3nocg` first: clock gating after a wake is the one thing 0237 did not run with.

### Run (2026-12-22, one boot, battery)

| Sleep | Asleep | Full wake request to WindowServer released | Note |
|---|---|---|---|
| 1 | 12:19-12:22 | 1.7 s | |
| 2 | 12:23-13:17 | 2.4 s | 500 ms panel power wait |
| 3 | 13:19-14:39, dark wake at 14:13 | 2.4 s | 500 ms panel power wait |

GC gating on (`RLC_CGCG_CGLS_CTRL 363f`), no GCVM/MMVM fault, 24 minutes of use after the third wake, then a clean restart.

Wrong at wakes 2 and 3: PWRSEQ0 `CNTL 7070711`, `PERIOD fffff`, `BL_PWM_CNTL c038ffff` = ffffffff through the register masks. A brightness
set right at the start of a dark wake read ffffffff, `pwrseqProgrammed` took it and `savePwrseq0` kept it. Fixed in 0239.

Open: 25-26 MM hub registers do not take the write-back at wakes 2 and 3 (0 at the first). 0239 names them. Hardware video after a wake not tried.

## 0239 run, 0240 (2026-12-22)

- 0239, two sleeps in one boot (15:24, 20 s; 15:48-15:52, dark wake in between): PWRSEQ0 `CNTL 30011`, `PERIOD c0d05`, `BL_PWM_CNTL c00026a0`
  after both, panel power 15 ms. 6 DidWake after the dark wake that slept again (12 before).
- First wake only: two `TIMEOUT_FOR_FLIP_PENDING` in Apple's `dcn20_pipe_control_lock`, 0.23 s each, at the first dry flip. Not at the second
  wake, nor in the three of 0238. Cause unknown.
- MM hub registers that did not take the write-back: `INVALIDATE_ENG0-16_SEM` (saved 0, read back 1), and `DAGB0_*_CREDITS_FULL`, `395-39a`,
  `L2_STATUS`. A SEM read returns 1 when it takes the semaphore. The restore's own reads took all 18 and nothing freed them.
- 0240 leaves SEM, REQ and ACK alone. In the log: `vmid0 invalidate sem taken`, and no `a00`-`a88` under `did not take`.

## The 30 s before every sleep, 0241 (2026-12-22)

Second sleep of the 0239 run, 41 s from `sleepnow` to S3:

| Step | Time |
|---|---|
| WillSleep to the apps, until `PM notification timeout (pid 210, WindowServer)` | 30.0 s |
| powerd's own clients, `com.apple.apsd` slowest | 10.5 s (1.5 s in most sleeps, up to 18 s) |
| WillSleep to the kernel clients, GPU down | 1.3 s |

68 `WindowServer timed out(30000 ms)` lines in `pmset -g log` since 2026-12-21.

- WindowServer's CoreRCPlugin, asked at 15:47:45.6: `Display sleep not yet completed, defer ack of IOPM sleep`. At 15:48:23.5, right after
  IOGraphics' own WillSleep: `CoreRCDisplayPowerNotification in SLS callback`, `IOPM sleep pending, send ack to allow power change`.
- IOGraphics (`IOFramebuffer::systemWork`) sends WindowServer Sleep when the system goes down or when a framebuffer is not usable.
  `isUsable` changes only in `powerStateWillChangeTo` / `powerStateDidChangeTo`, which IOPM calls for registered power states. Ours have none.
- The kext's priority handler is too late: kernel priority clients hear of the change after the apps answered or timed out. 0241 uses
  `registerSleepWakeInterest`, told together with the apps, and calls the two methods on framebuffer 0.
- `isUsable` has no other user in IOGraphics-600. An idle display sleep is unchanged (WindowServer goes on drawing).
- New path: a sleep cancelled before the GPU goes down now gives WindowServer a Sleep and a Wake with the GPU on, without a DidWake replay.
- In the log: `s3 ws: displays asleep`, no `PM notification timeout`, and `s3 ws: displays on` at the full wake.

## 0240 and 0241 run (2026-12-22, 17:05-17:08, one sleep with a dark wake)

- WindowServer: asked at 17:05:44.821, `SLS callback` and ack at .855. No `PM notification timeout`. Dark after 1.0 s.
- `sleepnow` to S3 17 s: about 15 s in dark wake before powerd asks for the sleep (powerd makes its own `darkwakelinger` assertion at the
  start; hidden behind the 30 s before), apsd 1.5 s, GPU 0.7 s.
- Wake: `s3 ws: displays on` at the full wake request, picture on 2.5 s after it, no GCVM/MMVM fault.
- MM hub: `10 registers written back, 0 read back other than saved`, `vmid0 invalidate sem taken`. 0240 does what it should.
- Hardware video after the wake: YouTube in Chrome with H.264 forced, `HWChannel VCN0Dec` 144 commands submitted and 144 completed in the
  first sample, still counting 5 s later, no VCN hang; VTDecoderXPCService at 2 % CPU. The first `VCN2Dec` job came 148 s after the wake.
- Not tried: a sleep cancelled in its first seconds.
