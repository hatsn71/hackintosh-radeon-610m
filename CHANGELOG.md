<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Patch `0077`: the panel's brightness when the lid opens during a wake (2026-12-29)

- **For:** the laptop went to sleep with the lid closed and the lid was opened again before macOS was awake: the brightness slider moved, but the panel stayed dim until an HDMI monitor was plugged in.
- AppleBacklight hands the brightness on only while the panel's parameter `dsyp` is 2, and IOGraphics makes `dsyp` from two things: the lid, and the power state of its display object. Closing the lid writes 0. From Apple's code, the power state then stays at 0 after the wake, because our framebuffer, its power parent, has no power states. After a wake with `dsyp` 0 the driver now has IOGraphics look at the lid again and switches the display on with `setPowerState(3)`, as Apple's `makeDisplayUsable` does.
- **Measured:** `dsyp` 0 with the brightness stuck, twice, both times with the lid closed before the sleep began; 2 right after the HDMI plug, when it worked again. A first build that only looked at the lid again (5 times) did not help: `dsyp` stayed 0.
- **Tested** (2026-12-29, battery): one hibernate started by closing the lid (36 s) and ended by opening it: `dsyp` 2 and the brightness works, without HDMI. After it Metal at 324 GFLOPS, H.264 encode and decode and HEVC decode 120 of 120 frames right. The driver's own line about it is not in the log: the kernel log lost lines at that moment.
- **Not tested yet:** more than one such hibernate, a longer one, and whether an S3 sleep with the lid closed has the same problem.
- The kext log label goes from `0076` to `0077`.

### Patch `0076`: hibernate (S4) with the GPU driver on (2026-12-29)

- With `-rmbs3` the driver now also wakes from the hibernate image, when the laptop was off and the VRAM is lost. The kernel tells the two wakes apart itself (`IOHibernateState` of the root domain). S3 is as before.
- The GART table is kept in RAM and written back at the wake: Apple saves only the VRAM allocations with flag 4, and the table has not got it. No VBIOS POST, the firmware did it. The panel the firmware lit is kept, and only macOS' pipe is written back.
- **Fixed on the way:** coloured dots, twice, between the OpenCore picker and the login screen: the panel showed macOS' old surfaces before macOS had drawn them again. Pipe 0 stays blank until three new flips have gone through, 3 s at most.
- macOS needs more than this kext to hibernate: HibernationFixup with `hbfx-ahbm=65`, and `pmset hibernatemode 25` with `standby 1`. The steps are in [`docs/INSTALL.md`](docs/INSTALL.md#hibernate-optional-experimental).
- **Tested** on the V14 G4 AMN (macOS 26.7.3, 2026-12-29): six resumes out of six, three with test builds of this code that logged more (on the charger) and three with kext `0076` on battery: off for 50 s, 30 minutes and 2 hours 14 minutes. The laptop does not turn itself on at macOS' 2 hour wake. The last two used 62 and 63 mAh (about 1.4 %) with the awake minutes around them, so the hibernate itself uses next to nothing. The test builds found all 264,192 words of the GART table in the VRAM lost. Measured after three of them, kext `0076` among them: Metal at 310 to 325 GFLOPS, H.264 encode and decode and HEVC decode 120 of 120 frames right. With a test build, an HDMI monitor plugged in after a resume and an S3 sleep after a resume work. Not tested: HDMI connected while it hibernates. Found later: the brightness stuck when the lid was closed meanwhile, see `0077`.
- `kext-undefined.txt` has one more kernel symbol, `IOService::getPMRootDomain()`.
- The kext log label goes from `0075` to `0076`.

### Patch `0075`: the presenter's thread naps while nothing is owed (2026-12-28)

- With `-rmbdal` the thread behind Apple's presenter looked every 20 ms for flips and colours to ask for again: 50 wakeups a second for as long as the machine is on. While the colours stand and nothing is owed it now looks every 100 ms. A flip or brightness level that did not get through, a switch of the scaled mode and the end of another dry run wake it at once.
- Still every 20 ms while colours change (Night Shift's fade), for 2 s after a switch of the scaled mode, and around sleep. The cursor's thread keeps its 50 ms.
- **Checked** in a model of the loop: 10 wakeups a second instead of 50, none of its 0.5 s and 5 s looks left out. **Tested** on the V14 G4 AMN (macOS 26.7.3, kext `0075`, the first 8 minutes of one boot, 2026-12-29): no flip had to be asked for again; at three switches of the scaled mode Apple's flips were back after 14 to 27 ms and its cursor after 36 to 113 ms. The wakeups of the whole kernel (about 530 a second before and after, `top`) vary too much to show the difference. A short sleep (18 s, 2026-12-29) woke well: panel on 1.2 s after the full wake, vblank interrupts back, no flip owed. Not tested: HDMI, Night Shift.
- The kext log label goes from `0074` to `0075`.

### Patch `0074`: the display's timer thread at 10 Hz while the picture moves (2026-12-28)

- With `-rmbdal` the panel's flips and vblank come from the GPU's interrupt, but gopfb's timer thread still woke in every frame while the picture moved, only to watch them. It keeps its 10 Hz pace now: 10 wakeups a second instead of 60. It is back on every frame when it has a job: a scaled mode, HDMI, the boot hold, a stall, or the interrupt given up. `-rmbnotickidle` turns the slow pace off, as before.
- **Fixed with it:** `txniirq: not retired by the interrupt for 3 frames`, 0 to 7 times a boot. The watchdog counted 3 ticks, and the first ones after the 10 Hz pace came within one frame: a flip handed over just before was told done by the timer, some 0.7 ms before the panel had it. The flip itself was Apple's and right every time. The watchdog counts 3 frames by the clock now.
- **Checked** in a model of the thread only (60,000 flips): 335 early answers before, 0 after; with a dead interrupt the timer answers after 151 ms at most, 121 ms before. **Tested** with kext `0075` (the first 8 minutes of one boot, 2026-12-29): the slow pace starts 21 s after the start of the kernel, and the false line did not come, nor after a short sleep. Not tested: HDMI.
- The kext log label goes from `0073` to `0074`.

### Clicks in the built-in microphone (ALC257) (2026-12-28)

- `installer/audio-alc257.sh mic` patches the AppleHDA inside `SimpleHDA.kext` 1.0.3 (`mic-undo` takes it out): AppleHDA read the last frames of the microphone before the AMD controller had written them, one click per read in every app. It now stops 32 frames earlier, as Linux does. The kext label does not move.
- `third_party/simplehda-mic/mic-clicks.c` measures the clicks: 9.2x the average before the patch, 1.1x with it (one boot; not tested after a sleep). Details in [`docs/porte-610m/AUDIO.md`](docs/porte-610m/AUDIO.md).

### KrispAMD `0.1.0`: Discord's Krisp on AMD CPUs (2026-12-27)

- New Lilu plugin in [`third_party/krisp-amd/`](third_party/krisp-amd/), separate from RembrandtGfx: no patch number, the kext label does not move, and the installer and the release do not include it.
- Measured on the V14 G4 AMN (macOS 26.7.3, Discord 0.0.429): with Krisp on in a voice call, Discord's renderer ended 7 to 15 ms after Krisp's setup, 5 times out of 5. Krisp's Intel MKL, called from a test process, prints `CPU 0 is not supported` and exits; with its 5 vendor checks patched it computes a 259 x 259 matrix product correctly.
- **Tested** with one boot: Krisp processed 8005 frames in 80 s of a voice call (0.56 ms per 10 ms frame), and Discord stayed up. Not tested: a wake from sleep, a Discord update.

### Patch `0073`: the brightness slider stops on the step (2026-12-28)

- **Symptom:** after a press of a brightness key the slider moved by an uneven amount, sometimes about none, sometimes about two steps. The brightness itself was right: 32 key events, 32 steps of exactly 1/16.
- **Cause:** CoreBrightness splits a step of 1/16 into 10 changes for a panel without `DisplayHasHardwareBrightnessSmoothing`. In 6 steps out of 6 their notifications arrived out of order, and the slider keeps the last one. The volume slider, one change per press, moved evenly in the same screen recording.
- **Fix:** the page patch changes one byte in CoreBrightness, so that a step is one change. A display override in `/Library/Displays` cannot do it: macOS reads this key only from `/System/Library/Displays`.
- **Measured** on the V14 G4 AMN (macOS 26.7.3) with the same byte changed in the memory of a test process: 1 write per step instead of 10, and the brightness lands on the same value. **Tested** with kext `0073` (one boot, 2026-12-28): macOS reports `DisplayServicesNeedsBrightnessSmoothing` 0, and the slider is right when the keys are used (seen by eye). Not tested: automatic brightness.
- The kext log label goes from `0072` to `0073`.

### Patch `0072`: no purple blocks in screen recordings (2026-12-28)

- **Symptom:** purple, red and blue blocks in recordings made with the hardware H.264 encoder (macOS screen recording). In a 44.5 s recording all 251 B-frames had them and none of the 268 I and P frames; hardware and software decode gave the same pictures, so the file itself was wrong. The panel is not involved.
- **Cause:** Apple's `AMDRadeonVADriver2` has no B-frame support for VCN 3: the packets carry no L1 reference, `b_picture_enabled` 0 and no collocated buffer. AppleGVA's table turns frame reordering off on the Macs whose encoder is AMD's (iMacPro1,1 and MacPro7,1), but not on a MacBookPro board-id, where `gvaForceAMDKE` brings the AMD encoder in.
- **Fix:** the page patch changes one byte in AppleGVA, so that frame reordering is off unless the board's own entry says otherwise. Recordings have only I and P frames.
- **Measured** on the V14 G4 AMN (macOS 26.7.3) with the same byte changed in the memory of a test process: `tools/vt-encode-test.swift` goes from about 139,000 wrong chroma samples per B-frame to 0. **Tested** with kext `0072` (one boot, 2026-12-28): the log shows the AppleGVA page patched, the tool reports 1 I and 39 P frames, all right, and a new screen recording of 708 frames has no B-frame and no purple blocks.
- The kext log label goes from `0071` to `0072`. New: `tools/vt-encode-test.swift`. Details in [`docs/vcn/RESEARCH.md`](docs/vcn/RESEARCH.md).

### Kext `0071`: this repository's features on Roger Luft's v0060, one patch per feature (2026-12-26)

The series starts from [Roger Luft's 60 patches](https://github.com/RLuf/hackintosh-radeon-610m-sequoia) and has one patch per feature on top, 71 files instead of 210. The old series is on the branch `dev` (tag `series-0248`), with its changelog; [`docs/porte-610m/patches/README.md`](docs/porte-610m/patches/README.md) maps the numbers. **Tested** on the V14 G4 AMN with one boot (2026-12-26): flips, cursor and brightness are Apple's within 6 s, the four scaled modes are offered, VCN is ready, HPD1's interrupt is armed, no GPU restart, no NVRAM guard left. 300 instanced OpenGL draws came back without a wrong pixel, with the OpenGL driver's page patched. H.264 and HEVC decode and H.264 encode run on VCN; H.264 decodes to the same luma as in software. Seven mode switches (`1600×900`, `1344×756`, back), some with HDMI connected: no underflow. HDMI plugged in and out three times: once taken out while the panel was at `1600×900`, once taken over by Apple's code at `1600×900`, and once after an S3 sleep of 6 s (wake done in 1.2 s): every HDMI flip by Apple, no errors. Not tested: a long sleep, and sleeping with HDMI connected on this build. 14 of the 17 object files have the same machine code as `0248`.

- **New from v0060:** `-rmbpcalloc7e` also reaches the OpenGL driver (it fixes a GPU hang in games; the bytes occur once in Tahoe 26.7.3's driver, `-rmbnoglpcalloc` leaves it out), PCI revision C2 is presented as C1 (Ryzen 3 7320U, `-rmbnorevc2`), and `-rmbsensors` publishes the die temperature and clocks (`ioreg -rc IOAccelerator`, off by default).
- **Kept from this repository where both had the feature:** hardware video, the vblank tick, the icon fix and the interrupt watchdog. So `-rmbvcnask`, `-rmbvcnshow`, `-rmbvblsync` and `-rmbirqwatch` of v0060 do nothing here.
- **Label:** the log says `kext patch 0071 (Radeon 610M port by Roger Luft)`. The name tells it from the old series' `0071`; the installer scripts know the difference.
- **Installer:** Roger Luft's one-command installer (`v0052`) with `--update` (replace only the kext), macOS Tahoe 26 (`check-binaries.py` on a build that is not in `gpus.json`), the GPU named `AMD Radeon 610M` and the AppleGVA preference for hardware video. The way back from an update is the command it prints; `--undo` goes back to before the driver.
- **MendocinoPowerManagement `0.4.8`:** Roger Luft's CPPC bounds read from each CPU, on top of Tahoe, the TSC sync and CPPC after a wake. Built, not yet booted; `0.4.7` is what was tested.
- **History:** `main` now starts from Roger Luft's `main` (`39f5ee0`), one commit per feature.

### Documentation brought up to `v0060` (2026-12-24)

- `README.md`: 60 patches, the kext label after `0060`, the three optional boot-args, and the capabilities of `v0053` to `v0060` with what was measured.
- `docs/TROUBLESHOOTING.md`: the OpenGL entry points to `v0057`, new entry "The screen freezes under heavy load" (`v0060`), and every entry comes before the closing notes.
- `docs/INSTALL.md`: macOS versions in the requirements, `-rmbvcn` as it works from `v0058`, and the optional features under "What works".
- `third_party/mendocino/MendocinoPowerManagement.en.md`: English translation of HarveyYasuo's README; the original stays as written. The change of 2026-12-19 to two of its source files is now stated in `third_party/mendocino/README.md`, `CREDITS.md` and `AGENTS.md`.
- `AGENTS.md`: the list of what a release updates before it is finished.
- `AUTHORS.md` and `CREDITS.md`: patch count. `docs/README.md`, `docs/MANUAL-INSTALL.md` and `docs/porte-610m/tools-fzmacinstall/README.md`: descriptions and example version.

## [v0060] - 2026-12-24

### Interrupts keep running under heavy load (2026-12-24)

- Patch `0060`: interrupts keep running under heavy load. Fixes a screen freeze reproduced on the Lenovo 82X5 (Ryzen 5 7520U, macOS 15.8.5) while scrolling a page of sixty 4000 x 3000 photos in Firefox with Apple Maps open.
- Measured on the 82X5 with the kext built there from the series `0001` to `0060` (SHA-256 `323283e85f844773c555cc0c3d527b1b4c95296181c8d2f0c14e2db03447cab6`): about 710,000 Metal command buffers completed under a load generator with 1 to 12 queues, 0 errors and no GPU restart report.
- Same kext, a WebGL 2 page, the sixty photos and Apple Maps open together: Firefox 162.0.2 for 4 min, scrolling at 38.5 frames per second, 85.6 C; Chrome for 3 min 46 s, 59.9 frames per second, 84.1 C. No error line in the driver log.
- The kext log label goes from `0043` to `0060` (`stage 3: kext patch 0060`).
- `git am` of the 60 patches on `87a01b5` applies in order.

## [v0059] - 2026-12-24

### `RMBSensors`: raw thermal register as 64 bits, TJ_SEL range (2026-12-24)

- Patch `0059`: `RMBSensors` measured on the 82X5 (macOS 15.8.5): first sample 83.875 C, GFXCLK 400 MHz, FCLK 1200 MHz; from 53.75 C at rest to 98.0 C under the test run, clock up to 1900 MHz. The raw `THM_TCON_CUR_TMP` is now a 64-bit number (as 32 bits `ioreg` showed it sign-extended), and the -49 C range also applies when TJ_SEL (bits 17:16) is 3, as in Linux `k10temp`, which has no Tctl offset for family 17h models a0h-afh.
- Measured on the Lenovo 82X5 (Ryzen 5 7520U, macOS 15.8.5) with the kext built there from the series `0001` to `0059` (SHA-256 `253bd025611968be11ee6c17d2ba66462c3dd0c2fbf5a2fe0618a9439dd3b222`), boot-args with `-rmbvcn` and `-rmbsensors`: the eight codec properties published at +21 s; Hackintosh Video Tools 20 of 20, H.264 decode 632.6 frames per second, HEVC decode 551.7, H.264 encode 187.4, HEVC encode 155.8; SuperTuxKart on OpenGL 116.8 frames per second, 0 hangs; no panic and no GPU restart report.

## [v0058] - 2026-12-24

### Hardware video (VCN): `-rmbvcn` publishes the codecs by itself after its checks (2026-12-24)

- Patch `0058`, in `src/RembrandtGfx/vcn.cpp` and one log line of `display.cpp`: with `-rmbvcn` alone the kext publishes the eight codec properties 20 s after the accelerator is up, once the checks of patch `0055` pass (firmware served, firmware-loaded wait watched, 214 MMHUB registers moved, `PowerUpVcn` and `PowerUpJpeg` answered 1, MMHUB acknowledging the self-test flush within 100 ms). No NVRAM step. Log: `vcn: codecs hidden; publish request: none needed, the kext publishes them 20 s after the accelerator once the checks pass` and then `vcn: publish request received (automatic, -rmbvcn)`.
- Measured on the Lenovo 82X5 (Ryzen 5 7520U, macOS 15.8.5) on 2026-12-24, kext built on the machine from the series `0001` to `0058` (SHA-256 `bebb9726…d115768`), boot-args with `-rmbvcn` and `-rmbsensors`, no NVRAM step: `vcn: publish request received (automatic, -rmbvcn)`, self-test with ACK 0 before and 1 after in 0 us, `vcn: checks passed`, the eight properties published at +21 s, firmware-loaded wait #1 in 0 ms with ret 0. Hackintosh Video Tools: 20 of 20, H.264 decode 627.1 frames per second, HEVC decode 553.0, H.264 encode 190.7, HEVC encode 127.0. SuperTuxKart on OpenGL with hardware video on: 117.1 frames per second, 0 hangs. No panic and no GPU restart report.
- `-rmbvcn` and `-rmbsensors` kept in the boot-args (`test-vcn.sh keep --with -rmbsensors`), next boot with no guard: `vcn: publish request received (automatic, -rmbvcn)`, `vcn: checks passed`, the eight properties at +21 s; Hackintosh Video Tools 20 of 20, H.264 decode 625.7 frames per second, HEVC decode 554.1, H.264 encode 188.6, HEVC encode 163.4; no panic and no GPU restart report.
- Same kext without `-rmbvcn`: `novcn: hid 8 hardware video properties` and no `vcn:` line. `sudo nvram rmb-vcn-off=1` in the boot above: 0 properties (`vcn: hardware video properties hidden again`, then `novcn: hid 8 more video properties`, the line of the pass that takes the eight published properties out); `sudo nvram -d rmb-vcn-off`: 8 again, no restart.
- `-rmbvcn -rmbvcnask` keeps the request of patch `0055`: NVRAM `rmb-vcn` written after the boot, or `-rmbvcnshow`.
- NVRAM `rmb-vcn-off` hides the codecs while it is set, at boot or with the machine running, in both modes: `sudo nvram rmb-vcn-off=1`, and `sudo nvram -d rmb-vcn-off` to publish again. A firmware-loaded wait that returns an error still hides them until the next boot.
- The patch applies with `git am` on the series `0001` to `0055` and on the same series followed by the patches numbered `0056` and `0057`; compiled with clang 18 and the `Makefile` flags, 17 objects linked.
- `test-vcn.sh`, three more: the copy of the `EFI` folder on `CATREC` leaves `EFI/vmlinuz` out (OpenCore does not use it; on the Lenovo 82X5 the whole folder has 759 MB) while the copy in the home folder stays whole; `arm` and `keep` take `--with ARG` to write one more boot-arg with `-rmbvcn` under the same guard (`--with -rmbsensors`), and `--undo` takes it out; `--undo` restores the kext of the newest copy that is not the kext of patch `0058`, so a kext that already has patch `0055` comes back as it was.
- `test-vcn.sh`: `kext` builds `0001` to `0055` and `0058` and swaps a kext of patch `0055` already in the EFI for the new one; `arm` and `keep` take `--ask` (adds `-rmbvcnask`) and say in the plan which of the two ways the boot-args give; `show` deletes `rmb-vcn-off` and writes `rmb-vcn` when the kext waits for it; `hide` deletes `rmb-vcn` and writes `rmb-vcn-off` when the kext publishes by itself; `status` prints both variables; `--undo` deletes both and takes `-rmbvcnask` out. Rehearsed on Linux with a model EFI mounted as "NO NAME": 13 cases, both ways, with `config.plist` byte-equal to the original after the guard and after `--undo`.

## [v0057] - 2026-12-24

### GPU hang on OpenGL: `-rmbpcalloc7e` reaches the OpenGL driver (2026-12-24)

- Patch `0057`, in `src/RembrandtGfx/umdpatch.cpp`. Measured on the Lenovo 82X5 with macOS 15.8.5 (24H350), series `0001` to `0052` plus `0054`: SuperTuxKart 1.5 on OpenGL 4.1 (`AMDRadeonX6000GLDriver`) printed `GPU hang occurred` twice and aborted in `glDrawElementsInstanced`, inside `renderSceneDeferred`. `Kernel_2026-12-24-010117_*.gpuRestart`: channel `GFX`, the client's command buffer consumed whole, the parser past `DRAW_INDEX_2` and `NUM_INSTANCES`, `GRBM_STATUS 0xe7e100ac` (GE, SPI, BCI, SC, PA, DB, CB and CP busy, SX and TA idle). The Metal hang of 2026-11-26 had the same busy set (`0xe7e10028`) and ended with `GE_PC_ALLOC 0x7e` (patch `0035`).
- The OpenGL driver is a separate file (`/System/Library/Extensions/AMDRadeonX6000GLDriver.bundle`, SHA-256 `de8138c5c188a3dd5759618798128d7b1d377785ed917549de866b59c8e43b87` on 24H350). `glrAMD_GFX10_InitGfxHwRegs` builds `GE_PC_ALLOC` at `0x2bdcb` with the hardware info in `%r14` (`movl $0x3ff,%eax; andl 0xac(%r14),%eax; leal 0x1(,%rax,2),%eax`), behind a driver setting that `glrAMD_GFX10_InitDriverSettings` turns on for every chip, so each OpenGL context programs `0x3ff`. The bytes patch `0035` looks for use `%rdi` and are not in that file: the boot log carries one `InitStaticHwRegs` replacement, the Metal one.
- With `-rmbpcalloc7e` (already in the installer's boot-args) the kext now also replaces those 19 bytes, one occurrence in the file, by the code that gives `0x7e`. Boot log line: `umd: InitGfxHwRegs (OpenGL driver: GE_PC_ALLOC 0x3ff -> 0x7e (OVERSUB_EN 0, 64 lines, as Mesa), ...)`, printed when the first OpenGL program loads the driver. `-rmbnoglpcalloc` keeps Apple's value in the OpenGL driver. The kext log label stays `0043`.
- Measured on the Lenovo 82X5 (Ryzen 5 7520U, macOS 15.8.5 24H350) with the kext built there from patches `0001` to `0057` (binary SHA-256 `3333f136cd6cef06d8bd9483653bef3a782ee77da5e4968a2a08469dab7845bf`), boot of 2026-12-24 01:51, boot-args of the installer plus `-rmbvblsync`: the boot log ends the page patch line with `pc alloc 0x7e in the OpenGL driver on`, and when the game opens it prints `umd: InitGfxHwRegs (OpenGL driver: GE_PC_ALLOC 0x3ff -> 0x7e (OVERSUB_EN 0, 64 lines, as Mesa), page off 0xdcb, #2)`.
- SuperTuxKart 1.5 on OpenGL 4.1 (`4.1 ATI-7.0.26`), 1024 x 576, 8 karts, `--profile-time=60`, game frame limit 120: four runs, all ended with exit code 0 and no `GPU hang occurred`. `lighthouse` 7805 frames in 67.013 s (116.5 frames per second) and in 66.645 s (117.1); `snowmountain` 7805 frames in 66.027 s (118.2); `candela_city` 7805 frames in 67.482 s (115.7). The same `lighthouse` profile on the Vulkan renderer (MoltenVK over Metal): 7805 frames in 72.138 s (108.2). The count of `.gpuRestart` reports stayed at the 2 of the earlier boot and the driver log of this boot has no `Signaling hardware error` and no `hw-reset` line.
- The series is `0001` to `0057`; `git am` of `0001`–`0052`, `0054` and `0057` on `87a01b5` also applies (the patch touches `umdpatch.cpp` only). `umdpatch.cpp` compiled with clang 18 and the `Makefile` flags; the replacement checked against the bytes read from the driver file of the Lenovo 82X5.

## [v0056] - 2026-12-24

### Die temperature and clocks behind the boot-arg `-rmbsensors` (2026-12-24)

- Patch `0056`: with `-rmbsensors` the kext samples every 2 s, read-only, the die temperature (`THM_TCON_CUR_TMP`, register aperture byte `0x59800`, the SMN address Linux `k10temp` reads) and the GFX and fabric clocks (PMFW queries `0x17` and `0x18`), and publishes them as the `RMBSensors` dictionary on `AMDRadeonX6000_AMDNavi23GraphicsAccelerator`: `Temperature(C)`, `Temperature(mC)`, `Core Clock(MHz)`, `Fabric Clock(MHz)`, `THM_TCON_CUR_TMP`, `Samples`, `Interval(ms)`.
- Read with `ioreg -rc AMDRadeonX6000_AMDNavi23GraphicsAccelerator -k RMBSensors`.
- Sampling pauses at sleep, shutdown and restart and resumes when the system has powered on. Without the boot-arg nothing changes (kext log label still `0043`).

## [v0055] - 2026-12-24

### Hardware video (VCN): codecs published on request, test in stages (2026-12-24)

Optional, off by default. Without `-rmbvcn` in the boot-args the video driver behaves as in `v0054` (kext log label still `0043`). With `-rmbvcn`, hardware H.264 and HEVC decode and encode run on the Lenovo 82X5 (macOS 15.8.5): the codecs stay hidden at boot, where `v0053` left them in place, and the kext publishes them with `sudo nvram rmb-vcn=1` once every step of the bring-up has answered. To go back: `sudo nvram -d rmb-vcn` hides the codecs at once; taking `-rmbvcn` out of `boot-args` in `EFI/OC/config.plist` and restarting turns the feature off.

- Patch `0055`: with `-rmbvcn` the eight codec properties of the accelerator (`IOGVACodec`, `IOGVAHEVCDecode`, `IOGVAHEVCEncode`, the three capability dictionaries, `IOVARendererID`, `IODVDBundleName`) stay hidden at boot and are published on request with the machine running: NVRAM `rmb-vcn` written after the boot, read every second, or the boot-arg `-rmbvcnshow`. Publication needs every step of the bring-up answered in that boot: firmware served, `_engine_vcn_fw_loaded` found and its wait observed, 214 MMHUB registers moved, `PowerUpVcn` and `PowerUpJpeg` answered 1, and a self-test in which MMHUB 2.3 acknowledges a flush request (`INVALIDATE_ENG17_REQ`, the CPU path Linux uses) within 100 ms. Each `_engine_vcn_fw_loaded` wait is logged with its duration and return; a non-zero return hides the codecs again for the rest of the boot. Deleting `rmb-vcn` hides them too.
- Measured on the Lenovo 82X5 (15.8.5): the personalities of `AMDRadeonX6000.kext` carry those eight properties (`IOGVACodec = AMDVCN2`, `IOVARendererID = 16908288`, `IODVDBundleName = AMDRadeonVADriver2`), `AMDRadeonVADriver.bundle` and `AMDRadeonVADriver2.bundle` are in `/System/Library/Extensions`, and the accelerator publishes the channels `VCN0Dec`, `VCN0Enc` and `VCN0EncLLQ`.
- The series is `0001` to `0055`; `git am` of the 55 files on `87a01b5` gives the tree that was compiled (clang 18, the `Makefile` flags, 17 objects linked). The patch index counts 55.
- `docs/porte-610m/setup/test-vcn.sh` in stages: `kext` (builds `0001`–`0055`, copies the `EFI` folder to the home folder and to `CATREC`, compares both, swaps only `RembrandtGfx.kext`), `arm` (`-rmbvcn` in the boot-args for one boot, with the guard), `show` / `hide` (NVRAM `rmb-vcn`, same boot), `status`, `keep`, `--undo`. Every stage that writes shows its plan, asks `YES` and takes `--dry-run`; `config.plist` changes only in the boot-args string, compared key by key.
- New `docs/porte-610m/setup/rmbvcn-guard.sh`, LaunchDaemon `com.rluf.rmbvcn-guard` installed by `test-vcn.sh arm`: in the test boot its first act writes the previous `config.plist` back to the EFI (found by volume UUID, SHA-256 compared), then it watches for 3 minutes (WindowServer running, a user at the console, no new `.panic` or `.gpuRestart` report) and restarts the machine when that does not hold. Rehearsed on Linux against a mounted folder named `NO NAME` with the system commands replaced: 20 cases, among them restore byte for byte, restart on a new `.gpuRestart`, restart with no WindowServer, EFI that does not mount, and `--undo`.
- Measured on the Lenovo 82X5 (Ryzen 5 7520U, macOS 15.8.5 24H350) on 2026-12-24, kext built on the machine from patches `0001` to `0055`:
  - Stage `kext`, boot without `-rmbvcn`: `novcn: hid 8 hardware video properties`, no `vcn:` line, 0 codec properties, Hackintosh Video Tools with the same 14 of 20 as before the swap, presentation at 59.8 frames per second.
  - Stage `arm`, boot with `-rmbvcn`: the guard wrote the previous `config.plist` back on its first try and recorded `CONFIRMED` after 3 minutes. Boot log: `ativvaxy_vcn3_1.dat` served (`0x8c550` bytes), 214 MMHUB registers moved, `GetEnabledSmuFeatures` `f9fffdfd`, `PowerUpVcn` and `PowerUpJpeg` answered 1.
  - Stage `show`: self-test with `INVALIDATE_ENG17_REQ` `f80001`, ACK 0 before and 1 after in 0 us; `PGFSM_STATUS` `2aaaaaaa`, `POWER_STATUS` `801`; the 8 codec properties published. Firmware-loaded waits #1 to #4: 0 ms, `ret 0`.
  - Hackintosh Video Tools after `show`, hardware against software: H.264 decode 626.9 frames per second against 164.9, HEVC decode 548.0 against 422.6, H.264 encode 187.8 against 48.2, HEVC encode 156.4 against 1.6. The six hardware video tests that returned `-12908` / `-12906` pass, 0 errors.
  - Picture check: 150 frames of an H.264 stream and 150 of an HEVC stream decoded with hardware required and with hardware forbidden; difference 0 in every frame.
  - No `.panic` or `.gpuRestart` report in that boot.
- `test-vcn.sh` counts the distinct codec property names (8 when published): `ioreg` shows the accelerator's properties on two nodes.
- `test-vcn.sh arm` makes the saved `config.plist` readable before comparing its SHA-256 (a file of the FAT volume comes as root's with mode 700), and `status` / `show` read the kext lines from `/private/var/log/rmb-msgbuf.log` when `sudo` asks for a password.

## [v0054] - 2026-12-24

### Display tick on the vertical blank behind the boot-arg `-rmbvblsync` (2026-12-24)

Optional, off by default. Without `-rmbvblsync` in the boot-args the video driver behaves as in `v0053` (kext log label still `0043`). To turn it on, add `-rmbvblsync` to `boot-args` in `EFI/OC/config.plist`; to go back, take it out and restart.

- Patch `0054`, in `src/RembrandtGfx/display.cpp`. Measured on the Lenovo 82X5 with macOS 15.8.5 (24H350): the tick thread that delivers the vertical blank interrupt and polls the flip ran at 61.75 Hz (36000 ticks in 583.0 s on two boots of 2026-12-23), while OTG0 scans the 1366 x 768 panel at 60.00 Hz (pixel clock 76224960 Hz, total 1592 x 798).
- With `-rmbvblsync` the tick sleeps until OTG0 reaches `OTG_V_BLANK_START`, reading the line counter `OTG_STATUS_POSITION` on every turn. With OTG0 off or the counter out of range the turn lasts one frame. No register is written. The log reads `gopfb: tick follows OTG0 V_BLANK_START (-rmbvblsync)` and, at tick 600 and every 36000 ticks, `gopfb: vblsync tick N: A on OTG0 blank, B on the frame period`.
- Measured with `-rmbvblsync` on the Lenovo 82X5 (Ryzen 5 7520U, macOS 15.8.5), kext built from patches `0001` to `0052` plus `0054`, 12 minutes after boot: ticks 600 to 36000 in 589.961 s, 60.00 ticks per second (61.75 before, panel at 60.00 Hz); 35828 ticks on the OTG0 blank and 0 on the fixed period; a 60 s stress run with 0 errors.
- A model of the wait over 600 s of simulated time gives 60.000 ticks per second with every tick on the blank, against 61.5 with the timer.
- New `docs/porte-610m/setup/test-vblsync.sh`: one command that builds the kext, copies the `EFI` folder twice (home folder and `CATREC`), compares the copies, swaps `RembrandtGfx.kext` and adds `-rmbvblsync` to the boot-args, leaving every other key of `config.plist` as it is; `--check` reads the tick rate of the current boot from the driver log (61.79 ticks per second on the log of 2026-12-23); `--undo` restores the copy.

### Documentation for v0052 to v0054 (2026-12-24)

- `docs/INSTALL.md`: new section "Optional features", with the boot-args `-rmbvcn` and `-rmbvblsync`, what each does, its log line and the way back.
- `docs/TROUBLESHOOTING.md` and the README table: the OpenCore menu that waits for a key with `Misc` > `Boot` > `Timeout` at `0`, and a game on OpenGL that freezes the screen while its Metal renderer runs (SuperTuxKart), both seen on the Lenovo 82X5.
- `README.md`: release numbering from `v0052` and the two optional boot-args.

### Release workflow: runner and commit chosen at dispatch (2026-12-24)

- `.github/workflows/release.yml` takes two more inputs: `runner` (`macos-15`, arm64, or `macos-15-intel`, x64) and `ref`, the commit to build and tag. The release of a version can be built from its own commit on the runner type that has capacity.

## [v0053] - 2026-12-24

### Hardware video (VCN) behind the boot-arg `-rmbvcn` (2026-12-24)

Optional, off by default. Without `-rmbvcn` in the boot-args the video driver behaves as in `v0052` (kext log label still `0043`). To turn it on, add `-rmbvcn` to `boot-args` in `EFI/OC/config.plist`; to go back, including after a boot that stops on a still screen, take `-rmbvcn` out of `config.plist` (from another system or the OpenCore picker tools) and restart.

- Patch `0053`, new file `src/RembrandtGfx/vcn.cpp`. Measured on the Lenovo 82X5 with macOS 15.8.5 (24H350): VideoToolbox lists no hardware codec (`-12908` on H.264 and HEVC encode, `-12906` on H.264 decode), the boot log carries `Firmware ativvaxy_vcn3_1.dat not found in directory`, and IP discovery reports VCN 3.1.1 and MMHUB 2.4.0.
- With `-rmbvcn` the kext answers that firmware request with the Yellow Carp VCN image (`yellow_carp_vcn.bin`, the file Linux loads for VCN 3.1.1), moves the 214 registers of the accelerator's MMHUB table from the MMHUB 2.0 layout to the MMHUB 2.3 layout at base `0x1A000`, sends `PowerUpVcn` and `PowerUpJpeg` to the SMU in `smu_hw_init`, and leaves the `IOGVA*` properties in place. Its log lines start with `vcn:`.
- `scripts/fw-extract.py` (inside the patch) adds the `vcn` slot, so `docs/porte-610m/setup/build-mac.sh` downloads `yellow_carp_vcn.bin` with the rest of the firmware set. The kext grows by the size of that image, 574800 bytes.
- New `docs/porte-610m/setup/test-vcn.sh`: one command that builds the kext, copies the `EFI` folder twice (home folder and `CATREC`), compares the copies, swaps `RembrandtGfx.kext` and adds `-rmbvcn` to the boot-args, leaving every other key of `config.plist` as it is; `--undo` restores the copy.
- The comparison of the EFI copy in `test-vcn.sh`, `instala-usbmap-xhc0-ocx.sh` and `docs/MANUAL-INSTALL.md` leaves out the `._*` files: macOS keeps file attributes in them on the FAT EFI partition, and on an APFS copy they are attributes, so `diff -r` reported a difference between equal copies.

## [v0052] - 2026-12-24

The release number is now the number of the last patch in the series. `v0052` follows `v0045`; patches `0046` to `0051` were already in `v0045`.

### RembrandtGfx: pipeBankXor 0 applied at rmbstage=3 (2026-12-19, issue #8, patch 0052)

- `docs/porte-610m/patches/0052-*.patch`, `umdRoute()`: the `HwlComputePipeBankXor` -> 0 patch, on by default in upstream RembrandtGfx with `-rmbnoxor0` as opt-out, runs at `rmbstage=3`. Patches `0001` and `0002` had left it out in every probe stage (1, 2 and 3), so the log said `pipeBankXor 0 off` and textures outside the display (swizzle modes 22 and 27) came out block-scrambled in Finder folders, icons, Dock menus, emoji and Chrome. Stages 1 and 2 still leave it out; `-rmbnoxor0` still turns it off. Kext log label stays `0043`.
- Thanks to @curlee22 for finding and measuring it on the Ryzen 3 7320U (macOS 15.8.4).

### MendocinoPowerManagement: CPPC bounds read from each CPU (2026-12-19, issue #6)

- `Sources/MendocinoCppcEpp.cpp`: `--cppc-profile` and `--cppc-epp` compare the CPPC request with the lowest and highest performance this CPU reports in `CPPC_CAP1`, the same bounds `--cppc-initialize` writes. The fixed `0x0010A6` (16..166, Ryzen 5 7520U) refused every thread of the Ryzen 3 7320U, whose lowest is 17, with `request-changed-externally`.
- `Shared/CppcAutomaticPolicy.h`: the automatic policy checks that `CPPC_CAP1` is ordered (lowest <= nonlinear <= nominal <= highest) and that an enabled request carries those same bounds, in place of the 7520U values `0xa66a2a10` and `0x10a6`.
- Thanks to @curlee22 for the report and the analysis on the Ryzen 3 7320U.

### VFCT table in the troubleshooting guide and installation by hand (2026-12-23)

The video driver is unchanged.

- `docs/TROUBLESHOOTING.md` and the README table: `VFCT table: NOT published by macOS` in the driver installer, seen on macOS 15.8.5 (24H350) with v0044 on the Lenovo 82X5. The table is copied from Linux on the same computer and passed with `--vfct`; each computer needs its own.
- New `docs/MANUAL-INSTALL.md`: the installation command by command, as run on the reference machine: `diskutil list internal` to find the EFI partition, rehearsal, `--apply`, second copy of the EFI on a FAT32/exFAT volume, restart, `check-610m.sh`, and the way back through the rescue USB stick or Linux.

### Installer: the whole installation in one command (2026-12-23)

- `installer/install-610m.sh --apply` runs the installation from start to end: after the `YES` it backs up, installs, leaves the check to run by itself at the first login after the restart and asks `Restart now?` (`YES` restarts through System Events, or `shutdown -r` when that is refused).
- New `installer/after-restart.sh`, called by the LaunchAgent `io.github.rluf.radeon610m.check`: at the first login after a restart it runs `check-610m.sh`, saves the report as `~/Radeon610M-backup/after-restart-<date-time>.txt`, opens it on the screen, records the result and removes the LaunchAgent. A login with no restart leaves it for the next start. `--no-auto-check` installs without it; a check by hand after the restart and `--undo` cancel it.
- `--apply` keeps a copy of the installer in `~/Radeon610M-backup/tool/`: the check and `--undo` run from there when the folder it was run from is gone.
- EFI partition: when OpenCore does not expose the `boot-path` variable, the installer opens the EFI partitions of the Mac and takes the one with `EFI/OC/config.plist`; with more than one, the one on the disk macOS runs from, otherwise it lists them and stops. Partitions it opened are closed at the end.
- `VFCT` table: when macOS does not publish it, the installer looks for `VFCT*.bin` / `VFCT*.aml` in `~/Radeon610M-backup`, next to the script, in `Downloads`, on the Desktop, on the EFI partition (`SysReport/ACPI`, `EFI/OC`, root) and at the root of the mounted disks, takes the first that holds the video BIOS of the `1002:1506` and shows it with the maker's name from the table (`radeon610m.py vfct-info`). The table used by `--apply` is kept as `~/Radeon610M-backup/VFCT.bin`.
- Run as root, the backups, the record and the LaunchAgent go to the home folder of the person logged in (`SUDO_USER`, else the owner of `/dev/console`) and are handed to that person.
- Two `--apply` in the same second no longer share a backup folder.
- `tools/test-installer-flow.sh`: 71 checks, with stand-ins for `diskutil list`, `id`, `dscl`, `osascript`, `shutdown` and `open`.
- `docs/INSTALL.md`, `installer/README.md`, `tools/README.md` and `AGENTS.md` describe it.

### Release workflow: notes from the CHANGELOG (2026-12-23)

- `.github/workflows/release.yml` builds the notes of the release with `tools/release-notes.sh`: the opening paragraph, the section of the version in `CHANGELOG.md` and the recommendation text at the end. A run for a release that already exists also rewrites its notes. The run stops before publishing when the CHANGELOG has no section for the tag.

### Installer: Apple's command line tools requested by the installer (2026-12-22)

- `installer/install-610m.sh`: on a macOS without `python3` (a new installation has only the `/usr/bin/python3` stub) the installer no longer stops asking for `xcode-select --install`. It requests Apple's command line tools itself, tells the user to click Install and accept the license in Apple's window, waits (up to 2 hours, `CLT_WAIT_SECONDS`) and continues by itself. The stub is not called while the tools are missing, so only one Apple window opens. Over SSH, where Apple's installer has no window, it stops saying to run on the Mac's own screen.
- `--undo` no longer needs `python3`: the restore of `EFI/OC` runs before that step.
- New `tools/test-installer-python.sh`: 12 checks of that step with stand-ins for `xcode-select` and the stub.
- `docs/INSTALL.md`, `installer/README.md`, `tools/README.md` and `AGENTS.md` describe it.

### Installer: card detection, hooks check, second EFI copy and post-boot check (2026-12-22)

- New `installer/gpus.json`: the cards the installer knows. `1002:1506` is the supported one, with the PCI revisions (C1, C2) and the macOS builds (24H32, 24H241, 24H326, 24H350) on record, each with its source. The Radeon 680M, 780M/760M, the other RDNA and the Vega integrated graphics are listed as unsupported with the reason; Intel and Nvidia have a line per vendor.
- `install-610m.sh` lists the graphics cards of the computer and exits with code 3, before anything is written, when none of them has a driver here; `--gpu-path` does not get around it. A 610M with a PCI revision not on record passes the check with a warning and needs `--unverified-revision` for `--apply`.
- When the macOS build is not on record for the card, the installer runs the hooks check given with `--hooks-check FILE` (default: `confere-ganchos.py` next to the script, when present) and exits with code 3 if it fails.
- `--apply` makes a second copy of `EFI/OC` inside the EFI partition (`EFI/OC-backup-610m`, with a note on how to put it back), when there is room. It can be put back from Linux, Windows or the UEFI shell by renaming two folders. A later `--apply` keeps the copy from before the driver.
- `--undo` restores the newest backup made before the driver went in (a second `--apply` backs up an EFI that already has it), and uses `EFI/OC-backup-610m` when that macOS has no `~/Radeon610M-backup/`.
- `--apply` leaves a record of the boot it ran in. The first run with no options after the restart is the post-boot check, and points to `--undo` if the driver did not come up. `--check` runs it at any time.
- The installed 610M, which OpenCore presents with `device-id` `73FF`, is recognized by its hardware ID or by `ATY,bin_image`.
- `check-610m.sh`: the Metal check reads `MetalPluginName`, the Metal driver the accelerator declares in its own registry entry (`AMDRadeonX6000MTLDriver`; the same key inside dictionaries of other entries is not taken), read without going through the text of `system_profiler`. `system_profiler` is the second source, read in both forms of its line, `Metal Support: Metal 3` and `Metal: Supported`, and a line that reports Metal as not supported fails the check (macOS 15.8.5). The driver log line says the label is the video driver's.
- New `tools/test-installer-flow.sh`: 41 checks of the whole flow with stand-ins for the macOS commands.
- `docs/INSTALL.md`, `installer/README.md`, `tools/README.md` and `AGENTS.md` describe it.

## [v0045] - 2026-12-23

### Version 0045: post-boot check reads the Metal driver from the registry

The video driver is unchanged (kext log label still `0043`).

- `installer/check-610m.sh`: the Metal check reads `MetalPluginName`, the Metal driver the accelerator declares in its own registry entry (`AMDRadeonX6000MTLDriver`; the same key inside dictionaries of other entries is not taken), read without going through the text of `system_profiler`. `system_profiler` is the second source, read in both forms of its line, `Metal Support: Metal 3` and `Metal: Supported`, and a line that reports Metal as not supported fails the check. Up to `v0044` the check looked only for `Metal Support:` and failed on macOS 15.8.5, which writes `Metal: Supported`, with the desktop accelerated.
- The driver log line of the check says the label is the video driver's.
- macOS 15.8.5 (24H350) measured with release `v0044` on the Lenovo 82X5: stage 3 preflight passed, 46592-byte ROM on the device, Metal command buffer completed. `README.md` and `docs/INSTALL.md` name the macOS versions the driver has run on.
- `docs/INSTALL.md`, Common problems: the false Metal failure of the check up to `v0044`.

### Repository documentation: a README in every folder (2026-12-17)

The video driver is unchanged (kext log label still `0043`).

- New `README.md` in `docs/`, `third_party/`, `docs/porte-610m/`, `docs/porte-610m/patches/`, `docs/porte-610m/setup/`, `docs/porte-610m/tools/`, `docs/porte-610m/generated/`, `docs/porte-610m/patches-nuvem-2311/`, `installer/` and `tools/`: what each folder holds, what each script and tool does and how to run it.
- `docs/porte-610m/patches/README.md` indexes the 51 patches with date, subject and the kext log label read from `kern_start.cpp` after each one. The label line exists from patch `0016` on, and patch `0018` keeps label `0017`.
- `docs/porte-610m/tools-fzmacinstall/LEIA-ME.md` is now `README.md`, with a table of the three tools ahead of the text it already had.
- `README.md`: the Repository Map covers every folder, the patch numbering note states where the label starts and points to the patch index, and a Related Repositories section links `RLuf/fzmacinstall` and `RLuf/fzmacscript`.
- `docs/porte-610m/setup/build-marcos.sh`: the check of patches `0001` to `0003` goes by number; it still named the files as they were before 2026-12-13.
- `AGENTS.md`: this repository is the reference; one branch per release version (`release/vNNNN`), with `main` changing only by pull request; a `README.md` per folder; inconsistent information corrected when found. The line asking for reviews from Jules, GitHub Copilot and Gemini Code Assist is gone.
- `.gitignore`: comment in English.

### Hackintosh troubleshooting guide (2026-12-22)

- New `docs/TROUBLESHOOTING.md`, on the installation of macOS Sequoia itself: `PKDownloadError error 8`, which appeared when the computer was touched during the installer countdown, and the long freeze after the first 5 to 10 lines of the installer's first boot, with what to do in each case; how to skip the Apple Account in the setup after the installation; and the white desktop background before the driver is installed, because the animated wallpaper needs graphics acceleration.
- `README.md`: Hackintosh Troubleshooting section with all of them, linked to the guide. `docs/README.md`, `docs/INSTALL.md` and `AGENTS.md` point to it.
- `README.md` (Installation) and `docs/INSTALL.md`: link to `RLuf/fzmacinstall` for computers without macOS yet; until now the link was only under Related Repositories.

## [v0044] - 2026-12-14

### Version 0044: optional CPU power module (MendocinoPowerManagement)

The video driver is unchanged (kext log label still `0043`).

- `third_party/mendocino/`: source of **MendocinoPowerManagement** 0.4.2 (CPU idle C1 MWAIT and opt-in C2 SystemIO for the Ryzen 5 7520U / Mendocino, family 17h model A0h), copied unchanged from [HarveyYasuo/hp-14-em0021la-sequoia](https://github.com/HarveyYasuo/hp-14-em0021la-sequoia) at commit `5a4cae7`, GPL-2.0. The kext driver itself is unchanged.
- `Release` workflow: builds `MendocinoPowerManagement.kext` with the same MacKernelSDK and Lilu 1.7.2 as RembrandtGfx, puts it in the `Radeon610M` package and publishes `MendocinoPowerManagement-<tag>.zip` with its line in `SHA256SUMS`.
- `install-610m.sh --power`: also installs the module, only on family 23 model 160; adds it to `Kernel/Add` right after Lilu with `MinKernel` = `MaxKernel` = `24.6.0` (macOS 15.6 to 15.8), as in the EFI it comes from. Without `--power` nothing changes.

## [v0043] - 2026-12-13

### Version 0043: PCI revision C2 (Ryzen 3 7320U)

- Patch `0051`: revision `C2` of `1002:1506` is presented as `C1`, the revision of the 610M measured with full acceleration on the Lenovo 82X5. In issue #3 (Asus Vivobook Go 14 E1404FA, Ryzen 3 7320U, macOS 15.8.3 `24H241`) the probe read revision `C2` and Apple's TTL rejected the device before `ttlSetDeviceCapabilityEntry` (`ttl_initialize = 1`, `TTL::initialize() Failed! Error code: 0xe00002c7`): the accelerator never attached and macOS reported no Metal. `02` still maps to `C7`, `C1` is kept unless `-rmbrevc7`, other devices and revisions are untouched; `-rmbnorevc2` keeps `C2`. Kext log label `0043`.
- `tests/pci-identity.cpp` covers `C2`; the release workflow now runs `scripts/test-pci-identity.py` after the build.
- `install-610m.sh` names macOS 15.8.3 as the version under validation instead of the generic warning.

## [v0042] - 2026-12-13

### Version 0042

- Patch `0050`: the kext log label is `0042` and the stage 3 boot line names the port author (`kext patch 0042 (Radeon 610M port by Roger Luft)`). Same driver behavior as `0041`.
- Release `v0042` ships the English installer and, inside `Radeon610M-v0042.zip`, `LICENSE`, `LICENSE.amdgpu`, `CREDITS.md` and `AUTHORS.md`.

### English-only repository and authorship notices (2026-12-13)

- The repository is in English. The installer is `installer/install-610m.sh` (`--apply`, `--undo`, confirm with `YES`), `installer/check-610m.sh` and `installer/radeon610m.py` (`detect`, `rom`, `config --dry-run`). The old `--aplicar`/`--desfazer` options are still accepted and `--undo` reads backups written by v0041. The generated ROM and `config.plist` are byte-identical to v0041 (ROM sha256 `d4080aa3…` on the Lenovo 82X5).
- `CREDITOS.md` is now `CREDITS.md`; the Portuguese copies of the README, changelog, credits and install guide were retired.
- Every source file, script and patch carries the copyright notice of the 610M port (`Copyright (C) 2026 Roger Luft`, `SPDX-License-Identifier: GPL-2.0-only`); the 48 patches are authored `Roger Luft` and their messages are in English, with the diffs unchanged.
- Patch `0049` puts the notice inside the driver: `ipdisc.cpp` and every upstream source file the port changed carry it, and the kext `Info.plist` gains `NSHumanReadableCopyright` naming the 680M base driver author and the 610M port author. Comments and one `Info.plist` string only; no code change. New [`AUTHORS.md`](AUTHORS.md).
- The `Radeon610M-<version>.zip` release package now carries `LICENSE`, `LICENSE.amdgpu`, `CREDITS.md` and `AUTHORS.md` next to the driver and the installer.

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
