<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# docs/porte-610m/patches/ — the driver, as a patch series

The Radeon 610M driver is not kept as a source tree. It is the upstream RembrandtGfx at commit `87a01b5` ([caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh](https://github.com/caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh)) plus the 75 patches of this folder, applied in order with `git am`: `0001` to `0060` by Roger Luft, `0061` to `0071` by hatsn71.

## How to use

```bash
git clone https://github.com/caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh rembrandt
cd rembrandt && git checkout -B porte 87a01b5
git am /path/to/docs/porte-610m/patches/[0-9][0-9][0-9][0-9]-*.patch
```

[`../setup/build-mac.sh`](../setup/build-mac.sh) does this and builds the kext on macOS; the `Release` workflow runs it on every pull request.

## Rules of the series

- A driver change is a new numbered patch at the end. An existing patch is never rewritten. A feature or a fix is one patch; probes, dry runs and measurements stay on a work branch and get no number.
- A change in behavior moves the kext log label, the `kext patch NNNN` text the driver prints in the stage 3 line of its log. The label is not the patch number: the table gives the label the driver carries after each patch.

## Patches `0001` to `0060`: Roger Luft

The "kext label" column is read from `src/RembrandtGfx/kern_start.cpp` after applying the series up to that patch. Patches `0001` to `0015` come before the label line exists.

| Patch | Date | Kext label | Subject |
|---|---|---|---|
| [`0001`](0001-feat-610m-port-m1-attach-to-1002-1506-in-probe-mode.patch) | 2026-11-19 | — | feat: 610M port M1 - attach to 1002:1506 in probe mode and read the IP table |
| [`0002`](0002-feat-610m-port-m2-stages-rmbstage-identity-and-vbios.patch) | 2026-11-19 | — | feat: 610M port M2 - stages (rmbstage), identity and VBIOS of 1002:1506 |
| [`0003`](0003-feat-610m-port-m3-stage-3-610m-firmware-psp-and-gc-h.patch) | 2026-11-19 | — | feat: 610M port M3 - stage 3: 610M firmware, PSP and GC, headless |
| [`0004`](0004-fix-probe-requests-the-device-memory-list-when-no-dr.patch) | 2026-11-20 | — | fix: probe requests the device memory list when no driver has built it |
| [`0005`](0005-fix-probe-requests-the-device-memory-only-in-stage-1.patch) | 2026-11-21 | — | fix: probe requests the device memory only in stage 1 and releases its own descriptor |
| [`0006`](0006-fix-probe-keeps-its-own-lines-and-replays-them-when.patch) | 2026-11-23 | — | fix: probe keeps its own lines and replays them when the disk log opens |
| [`0007`](0007-fix-stage-2-zeroes-createfbstubs-in-headless-mode-to.patch) | 2026-11-23 | — | fix: stage 2 zeroes createFbStubs in headless mode to complete the AmdTtlServices handshake |
| [`0008`](0008-fix-correct-boolean-return-of-blocked-ttl-hw-init-in.patch) | 2026-11-24 | — | fix: correct boolean return of blocked ttl_hw_init in stages 2 and 3 |
| [`0009`](0009-feat-normalize-mendocino-ip-discovery-in-parse-ip-di.patch) | 2026-11-24 | — | feat: normalize Mendocino IP discovery in _parse_ip_discovery_v2_tbl and enable SDMA fw |
| [`0010`](0010-refactor-remove-legacy-vm-egpu-usb4-modules-with-no.patch) | 2026-11-24 | — | refactor: remove legacy VM/eGPU/USB4 modules with no hardware on the 82X5 |
| [`0011`](0011-fix-filter-applekeystore-and-iobluetooth-flood-in-co.patch) | 2026-11-24 | — | fix: filter AppleKeyStore and IOBluetooth flood in _console_write |
| [`0012`](0012-feat-instrument-and-accept-bootload-complete-in-gc-c.patch) | 2026-11-24 | — | feat: instrument and accept BOOTLOAD_COMPLETE in _gc_check_ucode_loaded_10_1 |
| [`0013`](0013-feat-disallowgfxoff-before-psp-hw-init-and-ensure-in.patch) | 2026-11-24 | — | feat: DisallowGfxOff before psp_hw_init and ensure/instrument AUTOLOAD_RLC |
| [`0014`](0014-fix-skip-navi-23-firmwares-rlcp-mes-on-the-610m-and.patch) | 2026-11-24 | — | fix: skip Navi 23 firmwares (RLCP/MES) on the 610M and extend BOOTLOAD wait/diagnostics |
| [`0015`](0015-fix-610m-accepts-running-rlc-rlc-stat-0x25-as-loaded.patch) | 2026-11-24 | — | fix: 610M accepts running RLC (RLC_STAT 0x25) as loaded ucode, like Linux on APUs |
| [`0016`](0016-fix-disable-the-forced-rlc-accept-0015-and-measure-s.patch) | 2026-11-24 | `0016` | fix: disable the forced RLC accept (0015) and measure stage 3 without changing behavior |
| [`0017`](0017-fix-610m-follows-linux-in-three-places-no-navi-23-as.patch) | 2026-11-24 | `0017` | fix: 610M follows Linux in three places: no Navi 23 ASD, no CAM remap, golden 10.3.7 |
| [`0018`](0018-fix-late-autoload-wait-uses-the-linux-condition-and.patch) | 2026-11-24 | `0017` | fix: late autoload wait uses the Linux condition and sleeps instead of spinning the CPU |
| [`0019`](0019-fix-review-adjustments-no-asd-unload-samples-around.patch) | 2026-11-24 | `0019` | fix: review adjustments: no ASD unload, samples around the PSP rings, tos only on synchronous send |
| [`0020`](0020-fix-610m-clears-the-gart-table-from-the-cpu-without.patch) | 2026-11-24 | `0020` | fix: 610M clears the GART table from the CPU, without command processor DMA |
| [`0021`](0021-fix-610m-does-not-program-the-utcl2-bypass-groups-on.patch) | 2026-11-24 | `0021` | fix: 610M does not program the UTCL2 bypass groups (only valid for GC 10.3.1/10.3.3) |
| [`0022`](0022-fix-610m-sends-setup-tmr-like-linux-physical-address.patch) | 2026-11-24 | `0022` | fix: 610M sends SETUP_TMR like Linux (physical address) and measures where the CP stops |
| [`0023`](0023-feat-substage-4a-rmbfbstubs-registered-framebuffers.patch) | 2026-11-24 | `0023` | feat: substage 4a (-rmbfbstubs): registered framebuffers to enable the accelerator |
| [`0024`](0024-fix-substage-4a-sends-message-6-to-the-accelerator-p.patch) | 2026-11-25 | `0024` | fix: substage 4a sends message 6 to the accelerator (powerUpHW), like Apple's powerUp |
| [`0025`](0025-feat-accelerator-interrupts-by-nvram-trigger-startin.patch) | 2026-11-25 | `0025` | feat: accelerator interrupts by NVRAM trigger (startInterrupts and message 0x1b) |
| [`0026`](0026-feat-rmbirqauto-enables-the-accelerator-interrupts-a.patch) | 2026-11-25 | `0026` | feat: -rmbirqauto enables the accelerator interrupts at bring-up, in Apple's order |
| [`0027`](0027-feat-rmbgopcensus-reads-the-display-mode-the-firmwar.patch) | 2026-11-25 | `0027` | feat: -rmbgopcensus reads the display mode the firmware left lit (read-only) |
| [`0028`](0028-feat-rmbgopfb-makes-the-framebuffer-stubs-serve-the.patch) | 2026-11-25 | `0028` | feat: -rmbgopfb makes the framebuffer stubs serve the mode the firmware left lit |
| [`0029`](0029-fix-rmbgopfb-publishes-aty-fb-offset-fb-size-and-ans.patch) | 2026-11-26 | `0028b` | fix: -rmbgopfb publishes ATY,fb_offset/fb_size and answers 'fbrs' (0028b) |
| [`0030`](0030-fix-rmbgopfb-hides-hardware-video-from-videotoolbox.patch) | 2026-11-26 | `0028c` | fix: -rmbgopfb hides hardware video from VideoToolbox (0028c) |
| [`0031`](0031-fix-rmbgopfb-forwards-the-gpu-internal-interrupts-to.patch) | 2026-11-26 | `0028d` | fix: -rmbgopfb forwards the GPU internal interrupts to Apple (0028d) |
| [`0032`](0032-fix-rmbgopfb-splits-interrupt-types-like-apple-print.patch) | 2026-11-26 | `0028e` | fix: -rmbgopfb splits interrupt types like Apple (printable bytes) (0028e) |
| [`0033`](0033-rmbibdump-extends-the-ib-dump-in-the-gpu-reports-dro.patch) | 2026-11-26 | `0029` | -rmbibdump extends the IB dump in the GPU reports; drop the read of 0x16fa (0029) |
| [`0034`](0034-rmbwalkfence2-walk-fence-size-2-in-the-metal-driver.patch) | 2026-11-26 | `0030` | -rmbwalkfence2: WALK_FENCE_SIZE 2 in the Metal driver for 2 pipes (0030) |
| [`0035`](0035-rmbpclines256-parameter-cache-at-256-lines-in-the-me.patch) | 2026-11-26 | `0031` | -rmbpclines256: parameter cache at 256 lines in the Metal driver; IB dump at 0x1000 (0031) |
| [`0036`](0036-rmbnobinning-binning-disabled-in-the-metal-driver-00.patch) | 2026-11-26 | `0032` | -rmbnobinning: binning disabled in the Metal driver (0032) |
| [`0037`](0037-rmbhdpwatch-measure-hdp-windows-read-the-reservation.patch) | 2026-11-26 | `0033` | -rmbhdpwatch: measure HDP windows, read the reservation through the physical address and dump the shaders on hang (0033) |
| [`0038`](0038-rmbwavedump-state-of-the-live-waves-pc-status-counte.patch) | 2026-11-26 | `0034` | -rmbwavedump: state of the live waves (PC, STATUS, counters) on hang (0034) |
| [`0039`](0039-rmbpcalloc7e-ge-pc-alloc-0x7e-like-mesa-on-mendocino.patch) | 2026-11-26 | `0035` | -rmbpcalloc7e: GE_PC_ALLOC 0x7e like Mesa on Mendocino; -rmbsmuclk: GFXCLK/FCLK from the PMFW (0035) |
| [`0040`](0040-rmbsmuclkwatch-gfxclk-fclk-every-2-s-stops-at-shutdo.patch) | 2026-11-26 | `0036` | -rmbsmuclkwatch: GFXCLK/FCLK every 2 s (stops at shutdown); -rmbgfxrange (experiment): SoftMax 1900 only with GFX_DPM on (0x12 bit 19); SMU mailbox lock (0036) |
| [`0041`](0041-rmbagdc-creates-the-amd-agdc-createagdc-after-messag.patch) | 2026-11-26 | `0037` | -rmbagdc creates the AMD AGDC (createAgdc) after message 6, as in Apple's powerUp (0037) |
| [`0042`](0042-rmbagdc-answers-the-fb0-scaler-capability-to-ioprese.patch) | 2026-11-26 | `0038` | -rmbagdc answers the fb0 scaler capability to IOPresentment; -rmbgopflip repoints HUBP0 on every 'amtr' (0038) |
| [`0043`](0043-rmbgopflip-accepts-only-mc-addresses-inside-the-fb-p.patch) | 2026-11-26 | `0038b` | -rmbgopflip accepts only MC addresses inside the FB (physical scanout, Radeonized #8); drop the base+offset branch (0038b) |
| [`0044`](0044-rmbgopflip-reads-flip-8-on-every-tick-and-repoints-h.patch) | 2026-11-26 | `0038c` | -rmbgopflip reads flip+8 on every tick and repoints HUBP0 when it changes, like Radeonized's hubpPoll (0038c) |
| [`0045`](0045-rmbagdc-answers-getlinkconfig-agdc-0x921-of-fb0-with.patch) | 2026-11-26 | `0039` | -rmbagdc answers getLinkConfig (AGDC 0x921) of fb0 with the OTG0 timing, read-only (0039) |
| [`0046`](0046-rmbgopflip-programs-addr-config-tiling-config-of-hub.patch) | 2026-11-26 | `0040` | -rmbgopflip programs ADDR_CONFIG/TILING_CONFIG of HUBP0 with the flip's tiling, like hubp3_program_tiling (0040) |
| [`0047`](0047-rmbgoplinear-makes-the-display-surfaces-come-out-lin.patch) | 2026-11-26 | `0041` | -rmbgoplinear makes the display surfaces come out linear (getPreferredSwizzleMode2), so HUBP0 reads them with the GOP configuration (0041) |
| [`0048`](0048-third-party-notice-logic-ported-from-radeonized-mit.patch) | 2026-11-26 | `0041` | third-party notice: logic ported from Radeonized (MIT) next to buildV2; comment only, no code change |
| [`0049`](0049-authorship-copyright-notice-of-the-610m-port-in-the.patch) | 2026-12-13 | `0041` | authorship: copyright notice of the 610M port in the sources and in the kext Info.plist |
| [`0050`](0050-version-0042-kext-log-label-0042-naming-the-610m-por.patch) | 2026-12-13 | `0042` | version 0042: kext log label 0042, naming the 610M port author |
| [`0051`](0051-610m-present-pci-revision-c2-as-c1-ryzen-3-7320u-kex.patch) | 2026-12-13 | `0043` | 610m: present PCI revision C2 as C1 (Ryzen 3 7320U); kext log label 0043 |
| [`0052`](0052-610m-pipeBankXor-0-applied-at-rmbstage-3-garbled-ico.patch) | 2026-12-19 | `0043` | 610m: pipeBankXor 0 applied at rmbstage=3 (garbled icons on the 7320U) |
| [`0053`](0053-610m-rmbvcn-brings-up-the-vcn-firmware-power-up-and-mmhub.patch) | 2026-12-24 | `0043` | 610m: -rmbvcn brings up the VCN: firmware, power-up and MMHUB 2.3 table |
| [`0054`](0054-610m-rmbvblsync-times-the-display-tick-on-the-otg0-v.patch) | 2026-12-24 | `0043` | 610m: -rmbvblsync times the display tick on the OTG0 vertical blank |
| [`0055`](0055-610m-rmbvcn-publishes-the-codecs-on-request-after-ti.patch) | 2026-12-24 | `0043` | 610m: -rmbvcn publishes the codecs on request, after timed checks |
| [`0056`](0056-610m-rmbsensors-publishes-die-temperature-and-clocks.patch) | 2026-12-24 | `0043` | 610m: -rmbsensors publishes die temperature and clocks in the I/O Registry |
| [`0057`](0057-610m-rmbpcalloc7e-reaches-the-OpenGL-driver-GPU-hang.patch) | 2026-12-24 | `0043` | 610m: -rmbpcalloc7e reaches the OpenGL driver (GPU hang in instanced draws) |
| [`0058`](0058-610m-rmbvcn-publishes-the-codecs-by-itself-once-the-.patch) | 2026-12-24 | `0043` | 610m: -rmbvcn publishes the codecs by itself once the checks pass |
| [`0059`](0059-610m-rmbsensors-publishes-the-raw-thermal-register-a.patch) | 2026-12-24 | `0043` | 610m: -rmbsensors publishes the raw thermal register as 64 bits |
| [`0060`](0060-610m-the-interrupt-watchdog-measures-only-the-ring-i.patch) | 2026-12-24 | `0060` | 610m: the interrupt watchdog measures only, the ring is never stopped |

## Patches `0061` to `0071`: this repository

By hatsn71, 2026-12-26, one patch per feature. They are cut from one finished tree, so only the whole series builds, not each step; the kext label is `0071` after the last one. The first 60 are Roger Luft's, unchanged.

| Patch | Feature | Patches of the old series |
|---|---|---|
| [`0061`](0061-610m-macOS-Tahoe-26.patch) | macOS Tahoe 26 | `0049`, `0050` |
| [`0062`](0062-610m-probes-and-one-shot-tests-out.patch) | Probes and one-shot tests out | `0182`, `0202` |
| [`0063`](0063-610m-panel-brightness-a-tick-on-the-real-vblank-Fn-k.patch) | Panel: brightness, real vblank, Fn keys | `0051`, `0057`, `0058`, `0194` |
| [`0064`](0064-610m-hardware-video-on-by-default-tested-on-Tahoe.patch) | Hardware video | `0055`, `0056`, `0060`–`0072` |
| [`0065`](0065-610m-hardware-cursor-rmbhwcursor.patch) | Hardware cursor | `0071`, `0094` |
| [`0066`](0066-610m-HDMI-display-with-hot-plug.patch) | HDMI with hot plug | `0073`–`0093`, `0102`–`0126`, `0171`, `0246`, `0247` |
| [`0067`](0067-610m-Apple-s-display-core-rmbdal.patch) | Apple's display core | `0095`–`0101`, `0127`–`0181`, `0248` |
| [`0068`](0068-610m-no-black-gap-in-the-boot.patch) | No black gap in the boot | `0184`–`0187`, `0194`–`0201` |
| [`0069`](0069-610m-S3-sleep-rmbs3.patch) | S3 sleep | `0206`, `0227`, `0242`, `0244`, `0245` |
| [`0070`](0070-610m-GPU-power-cap-on-battery-idle-tick-metrics.patch) | GPU power and metrics | `0053`, `0054`, `0183`, `0243` |
| [`0071`](0071-610m-a-short-kernel-log-rmbquiet.patch) | Short kernel log | `0059`, `0188`–`0193`, `0202` |

## Patches from `0072` on: this repository

| Patch | Date | Kext label | Subject |
|---|---|---|---|
| [`0072`](0072-610m-no-B-frames-from-the-hardware-H.264-encoder.patch) | 2026-12-28 | `0072` | 610m: no B-frames from the hardware H.264 encoder (purple blocks in screen recordings) |
| [`0073`](0073-610m-one-brightness-change-per-key-press.patch) | 2026-12-28 | `0073` | 610m: one brightness change per key press (the slider stopped beside the step) |
| [`0074`](0074-610m-the-display-s-timer-at-10-Hz-while-the-picture-moves.patch) | 2026-12-28 | `0074` | 610m: the display's timer thread at 10 Hz while the picture moves (flips and vblank come from the interrupt) |
| [`0075`](0075-610m-the-presenter-s-thread-naps-while-nothing-is-owed.patch) | 2026-12-28 | `0075` | 610m: the presenter's thread naps while nothing is owed (10 looks a second instead of 50) |
| [`0076`](0076-610m-hibernate-S4-with-the-GPU-driver-on.patch) | 2026-12-29 | `0076` | 610m: hibernate (S4) with the GPU driver on (the wake when the VRAM is lost) |
| [`0077`](0077-610m-the-panel-s-brightness-when-the-lid-opens-durin.patch) | 2026-12-29 | `0077` | 610m: the panel's brightness when the lid opens during a wake |

`kext patch 0071 (Radeon 610M port by Roger Luft)` and up, with the name, is this series; `kext patch 0071, built` without the name is a kext of the old one. The installer scripts tell them apart.

The old series, with every probe and dry run up to `0248`, is on the branch [`dev`](https://github.com/hatsn71/hackintosh-radeon-610m/tree/dev) (tag `series-0248`). Comments in the code that name a patch above `0060` mean that series. `-rmbvcnask`, `-rmbvcnshow`, `-rmbvblsync` and `-rmbirqwatch` of `0053` to `0060` do nothing after `0064`: hardware video, the tick on the real vblank and the watchdog are those of this repository.
