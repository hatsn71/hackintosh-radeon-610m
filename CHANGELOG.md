# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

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
