<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# Installing the Radeon 610M driver

This guide adds the driver (`RembrandtGfx.kext`) to a macOS Sequoia or Tahoe 26 that **already boots through OpenCore** and adds graphics acceleration to it. An installer does the technical work: it detects the GPU, builds the video BIOS in the format Apple's driver expects, copies the kext and edits `config.plist`. Before writing anything, it backs up the EFI.

No macOS on the computer yet? Install it first with [fzmacinstall](https://github.com/RLuf/fzmacinstall), which prepares a disk with Apple's recovery and an OpenCore EFI generated for your hardware.

> [!WARNING]
> This is an experimental kernel-level GPU driver. Do **Step 1** (rescue USB stick) before installing. Without it, a failed boot leaves you with no easy way back.

---

## Before you start

| Requirement | How to check |
|---|---|
| Laptop with an **AMD Radeon 610M** (`1002:1506`: Ryzen 5 7520U, Ryzen 3 7320U and other Mendocino chips) | `System Information` > `Graphics/Displays` shows `Device ID: 0x1506` |
| **macOS Sequoia 15.8.1 or 15.8.5** (it has also run on 15.8.3 and 15.8.4) or **Tahoe 26.7.3** installed and booting through **OpenCore** | `sw_vers -productVersion` prints the version |
| **Lilu** in the EFI (if missing, the installer adds the official Lilu 1.7.2) | `EFI/OC/Kexts/Lilu.kext` |
| Apple's command line tools (for `python3`) | Nothing to do: if they are missing, the installer asks macOS for them, Apple's window opens, you click **Install** and accept the license, and the installer waits and continues by itself |
| Internet access (to download the driver, unless you have the release `.zip`) | — |

**Reference machines:** Lenovo IdeaPad 1 `82X5` on Sequoia and Lenovo V14 G4 AMN on Tahoe (both Ryzen 5 7520U), BIOS set to 2048 MB of video memory. Tell us how it went on your machine in an [issue](https://github.com/hatsn71/hackintosh-radeon-610m/issues).

**Do not use together:** WhateverGreen and NootedRed. The installer disables both in `config.plist`, because they compete with this driver for the GPU.

---

## Step 1 — Rescue USB stick

Keep the USB stick you installed macOS with: it has an EFI that boots the system **without** this driver. If you no longer have it, copy your current EFI to a USB stick formatted as FAT32 (GUID scheme), into an `EFI` folder at its root.

Test it first: restart, pick the USB stick in the BIOS boot menu (on the Lenovo, usually `F12`) and check that macOS boots from it.

## Step 2 — Download

If the [latest release](https://github.com/hatsn71/hackintosh-radeon-610m/releases/latest) has a `Radeon610M-<version>.zip` file, download it: it carries the driver, the installer and this guide (go into the `installer` folder inside it). If not, on the repository page click **Code** > **Download ZIP** and unzip it.

Open **Terminal** and go to the installer folder, for example:

```bash
cd ~/Downloads/hackintosh-radeon-610m-main/installer
```

With `Radeon610M-<version>.zip`, the installer uses the driver that comes with it. With the code ZIP, it downloads the driver from the latest release and checks it against the release's `SHA256SUMS`.

## Step 3 — Check (writes nothing)

```bash
bash install-610m.sh
```

The installer shows, in this order:

1. the macOS version and build;
2. the **graphics cards** it found, each one marked supported or not, and whether this macOS build is on record for the 610M (the list is `installer/gpus.json`);
3. the **GPU path** (on the Lenovo 82X5: `PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)`);
4. the **VFCT table** (the video BIOS stored by the motherboard firmware); when macOS does not publish it, the copy the installer found and the maker's name written in it;
5. the generated ROM (46,592 bytes on the Lenovo 82X5);
6. the downloaded and verified driver;
7. the EFI partition OpenCore booted from (it asks for your password to mount it); when OpenCore does not say which one, the EFI partition of this Mac that holds `EFI/OC/config.plist`;
8. the exact list of changes to `config.plist`.

If any item fails, it stops and says why. A computer with no Radeon 610M (`1002:1506`) is refused here, before anything is written. See [Common problems](#common-problems).

Prefer to follow every command with its expected answer, including the search for the EFI partition, a second copy of the EFI and the way back through Linux? See [Installing the driver by hand](MANUAL-INSTALL.md).

## Step 4 — Install

```bash
bash install-610m.sh --apply
```

This one command does the whole installation. It repeats the check, shows what it will do and continues only if you type `YES`. Then it:

1. copies the **whole EFI** to `~/Radeon610M-backup/<date-time>/`;
2. copies `EFI/OC` again to `EFI/OC-backup-610m`, inside the EFI partition, when there is room (this copy can be put back from any system);
3. copies `RembrandtGfx.kext` (and `Lilu.kext`, if it was missing) to `EFI/OC/Kexts`;
4. writes `config.plist` with:
   - `RembrandtGfx.kext` in `Kernel > Add`, right after Lilu;
   - in the GPU's `DeviceProperties`: `device-id` `FF730000`, `ATY,bin_image` (the generated ROM), `CFG_NO_BOOT_PWDN`, `CFG_USE_AGDC` and `model`;
   - the boot-args `rmbstage=3 -rmbfbstubs -rmbirqauto -rmbgopfb -rmbpcalloc7e -rmbagdc -rmbgopflip -rmbgoplinear` (the ones you already had, like `-v`, stay);
5. keeps in `~/Radeon610M-backup/` the VFCT table it used and, in `~/Radeon610M-backup/tool/`, a copy of the installer, so the check and the way back do not depend on the folder you ran it from;
6. leaves the check ready to run by itself at the first login after the restart;
7. asks `Restart now?`: `YES` restarts the Mac, Enter leaves it for later.

Run from a root shell (`sudo -s`), the backups and the check go to the home folder of the person logged in at the Mac, not to root's.

## Step 5 — Restart and check

Restart (or answer `YES` to the question above) and log in. About a minute later a report opens on the screen saying whether the driver came up; it is saved as `~/Radeon610M-backup/after-restart-<date-time>.txt`. The check runs once. To run it again at any time:

```bash
bash ~/Radeon610M-backup/tool/install-610m.sh --check
```

These are the same checks as `bash check-610m.sh`. `--apply --no-auto-check` installs without leaving the check to run by itself. If every check passes, macOS is using the GPU. To exercise Metal, use an app like Geekbench (Metal GPU test) or pick the animated *Sequoia* wallpaper in `System Settings` > `Wallpaper`.

## If it does not boot

1. Boot from the **rescue USB stick** (Step 1).
2. In Terminal, in the installer folder (on the macOS where you installed, a copy is in `~/Radeon610M-backup/tool/`):

   ```bash
   bash install-610m.sh --undo
   ```

   It restores `EFI/OC` as it was before the driver (asks for `YES`). On a macOS that has no `~/Radeon610M-backup/`, it uses the copy `EFI/OC-backup-610m` from the EFI partition.

   From Linux, Windows or the UEFI shell there is no script to run: in the EFI partition, rename `EFI/OC` to `EFI/OC-with-610m` and `EFI/OC-backup-610m` to `EFI/OC`.
3. Restart normally. Open an [issue](https://github.com/hatsn71/hackintosh-radeon-610m/issues) with the laptop model, the Step 3 output and, if it exists, the file `/private/var/log/rmb-msgbuf.log`.

---

## Common problems

Trouble installing macOS itself, such as `PKDownloadError error 8` or a long freeze on the installer's first boot? See [Hackintosh troubleshooting](TROUBLESHOOTING.md).

**"VFCT table: NOT published by macOS"**
The installer then looks for a copy of the table by itself, in this order: `~/Radeon610M-backup/VFCT.bin` (kept by an earlier installation), a file `VFCT*.bin` or `VFCT*.aml` next to the installer, in `Downloads` or on the Desktop, the tables OpenCore dumps to the EFI partition (`SysReport/ACPI/VFCT*.aml`), `EFI/OC` and the root of the EFI partition, and the root of every mounted disk. It uses the first file that holds the video BIOS of the `1002:1506` and shows which one, with the maker's name written in the table.

When it finds none, get the table once, on this same computer, from Linux booted from a USB stick (any live USB, such as Ubuntu):

```bash
sudo cat /sys/firmware/acpi/tables/VFCT > VFCT.bin
```

Put `VFCT.bin` in the `Downloads` folder of macOS, or leave the USB stick that has it plugged in, and run the same command again. `--vfct FILE` names a file anywhere else. The table has to come from the same computer: another model carries another video BIOS. Details in [Hackintosh troubleshooting](TROUBLESHOOTING.md#vfct-table-not-published-by-macos-in-the-driver-installer).

**"could not build the GPU path"**
Use acidanthera's [gfxutil](https://github.com/acidanthera/gfxutil/releases): run `./gfxutil` and look for the line with `1002:1506`. The text after `=` is the path. Then run `bash install-610m.sh --gpu-path 'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'`, using yours.

**Video memory other than 2048 MB**
The installer uses 2048 MB, the Lenovo 82X5 BIOS value. If your BIOS reserves another size (option *UMA Frame Buffer Size*, or `sudo dmesg | grep -i "VRAM:"` on Linux), pass it, e.g. `--vram-mb 1024`.

**CPU power module (optional, `--power`)**
`bash install-610m.sh --power --apply` also installs `MendocinoPowerManagement.kext`, which lets the processor rest (C1, and C2 with the boot-arg `-rmbpmidle-c2`) when idle. It only runs on the Ryzen 5 7520U (family 23, model 160) and on macOS 15.6 to 15.8; on anything else the installer stops before writing. On Tahoe use [`power-mendocino.sh`](#cpu-power-module-optional). `--undo` takes it out together with the rest.

**"more than one EFI partition has OpenCore"**
OpenCore names the partition it started from only when its configuration exposes the `boot-path` variable. Without it the installer opens every EFI partition of the Mac and takes the one that holds `EFI/OC/config.plist`; with more than one, the one on the disk macOS runs from. When that does not settle it, it lists them and stops: run the command again with the right one, e.g. `--efi disk0s1`.

**macOS is not 15.8.1**
The driver adapts Apple binaries measured on 15.8.1 (24H32). On the same Lenovo 82X5 it runs Metal and the GPU-composited desktop on 15.8.5 (24H350), and it has run on 15.8.3 (24H241) and 15.8.4 (24H326). On another version it may not boot. The installer warns but lets you continue; the way back is the same as [If it does not boot](#if-it-does-not-boot).

**macOS Tahoe 26**
26.7.3 (`25G342`) is on record: the driver runs there on the Lenovo V14 G4 AMN. On another 26.x build the installer first runs `check-binaries.py`, which compares Apple's AMD kexts and Metal driver on this macOS with every symbol, byte pattern and prologue the driver uses, and stops before touching the EFI if anything is missing. Use Lilu 1.7.2 or newer: older Lilu does not load on 26. The check also runs alone, on any Tahoe machine: `python3 -I check-binaries.py`.

**`check-610m.sh` says "macOS does not report Metal support" and the desktop is accelerated**
This is the check of releases up to `v0044`, not the driver. It looked for the line `Metal Support:` in `system_profiler`, and macOS 15.8.5 writes `Metal: Supported`. The text of that line changes between macOS versions. From `v0045` on, the check reads the name of the Metal driver the accelerator declares in its own registry entry, which does not go through the text of `system_profiler`, and fails when `system_profiler` reports Metal as not supported:

```bash
ioreg -r -c IOAccelerator -d 1 -w0 | grep '"MetalPluginName" = '
```

With the driver up it shows `"MetalPluginName" = "AMDRadeonX6000MTLDriver"`, the Metal driver the accelerator declares.

---

## Hardware video

H.264 and HEVC decode and H.264 encode run on the GPU's video engine (VCN) by default, and the installer sets the AppleGVA preference apps need on a MacBookPro SMBIOS. `bash installer/vcn-test.sh status` shows it; `bash installer/vcn-test.sh disable` turns it off (`-rmbnovcn`), `bash installer/vcn-test.sh default` back on. VP9 and AV1 stay in software.

## Optional features

```bash
bash installer/features.sh status
bash installer/features.sh on hwcursor      # hardware mouse cursor (installs a newer kext when needed)
bash installer/features.sh on hdmiout       # HDMI as a second display, plug in and unplug at any time
bash installer/features.sh on dal           # Apple's display core for the panel and HDMI (with hwcursor and hdmiout)
bash installer/features.sh restore          # config.plist (and kext) from before the last change
bash tools/morning-check.sh                 # what the current boot shows
```

`dal` was tested on one laptop only (V14 G4 AMN, `1920×1080` panel). Keep a rescue USB stick at hand for the first boot; `features.sh off dal` goes back to the display the firmware set up. Scaled resolutions appear in System Settings; `1600×900` also needs [`installer/display-override/install-override.sh`](../installer/display-override/install-override.sh), which fits that laptop's panel.

## Sleep (optional, experimental)

Real ACPI S3 sleep needs one ACPI table. Tested on the Lenovo V14 G4 AMN only.

1. Copy [`installer/acpi/SSDT-S3.aml`](../installer/acpi/SSDT-S3.aml) to `EFI/OC/ACPI` and add it to **ACPI → Add** in `config.plist` (`Enabled` = true). It gives macOS the `_S3` state that the BIOS hides; Windows and Linux do not see it.
2. Add `-rmbs3` to the boot-args and restart.
3. Save your work, then try a short sleep from the Apple menu. The first key only wakes the laptop and macOS stays in a dark wake: press a key again after about 2 s to turn the screen on.

The table reads the BIOS fields `CNSB` and `DAS3`. A laptop whose DSDT lacks them needs a table of its own. An HDMI monitor can stay connected during the sleep. To turn sleep off again, disable the ACPI entry and remove `-rmbs3`.

## Hibernate (optional, experimental)

Hibernate (ACPI S4) writes the memory to the disk and turns the laptop off: no battery use, and the session is back after the power button. It needs patch `0076` and the sleep above working first. Tested on the Lenovo V14 G4 AMN only, off for up to 2 hours 14 minutes. If you close the lid for it, use `0077` or newer: with `0076` the brightness can stick after the wake.

1. Add [HibernationFixup](https://github.com/acidanthera/HibernationFixup) (1.5.4 here) to **Kernel → Add** after Lilu, and `hbfx-ahbm=65` to the boot-args. It puts the key of the image into the NVRAM, where OpenCore looks for it; without it the laptop boots again instead of resuming. Anyone with access to the NVRAM can then read the key.
2. Set **Misc → Boot → HibernateMode** to `Auto` in `config.plist`, and restart.
3. `sudo pmset -a hibernatemode 25 standby 1`. With `standby 0` the `MacBookPro16,2` SMBIOS sleeps in S3 instead.
4. Save your work, unplug the HDMI monitor, and sleep from the Apple menu. Wait until the power light is off, press the power button, and choose the same macOS in the OpenCore picker. The screen stays black for a moment before the login screen.

From then on every sleep is a hibernate. Back to S3: `sudo pmset -a hibernatemode 0 standby 0`.

## CPU power module (optional)

`MendocinoPowerManagement.kext` (source in [`third_party/mendocino/`](../third_party/mendocino/), build it with `make` there) lets the processor rest in C1 (MWAIT), or C2 with `--mode c2`, when idle. It replaces AMDRyzenCPUPowerManagement and SMCAMDProcessor: both register the kernel's CPU power interface, and a second registration panics the kernel, so the script disables them. CPU temperature sensors, AMD Power Gadget and its boost control go away with them. The kext also syncs the cores' time stamp counters at boot and after a wake, so the script disables AmdTscSync and CpuTscSync too; `disable` turns AmdTscSync back on.

```bash
bash installer/power-mendocino.sh enable --kext third_party/mendocino/MendocinoPowerManagement/MendocinoPowerManagement.kext
bash installer/power-mendocino.sh disable    # back to AMDRyzenCPUPowerManagement + SMCAMDProcessor + AmdTscSync
bash installer/power-mendocino.sh restore    # config.plist from before the last change
```

It only runs on the Ryzen 5 7520U (family 23, model 160). Its kernel interface (`PM_DISPATCH_VERSION 102`) is the same on Sequoia and Tahoe, and `0.4.5` was tested on Tahoe. Check it with `ioreg -rc MendocinoPowerManagement -d1`: `MendocinoTscSyncBoot` says `synced` and how many cycles are left (a few hundred), or `left alone` when there was nothing to do.

## Sensors (optional)

`-rmbsensors` in the boot-args publishes the die temperature and the GFX and fabric clocks every 2 s, read-only, as the `RMBSensors` dictionary of the accelerator: `ioreg -rc AMDRadeonX6000_AMDNavi23GraphicsAccelerator -k RMBSensors`. Measured on the Lenovo 82X5 (macOS 15.8.5): 53.75 C at rest to 98.0 C under load.

## OpenGL

`-rmbpcalloc7e`, already in the installer's boot-args, also reaches the OpenGL driver (`AMDRadeonX6000GLDriver`): each OpenGL context gets `GE_PC_ALLOC` `0x7e` in place of `0x3ff`. Log line when the first OpenGL program loads the driver: `umd: InitGfxHwRegs (OpenGL driver: GE_PC_ALLOC 0x3ff -> 0x7e ...)`. Measured on the Lenovo 82X5 (macOS 15.8.5) with SuperTuxKart 1.5 on OpenGL 4.1: four 60 s profile runs at 115.7 to 118.2 frames per second with no `GPU hang occurred`. `-rmbnoglpcalloc` keeps Apple's value in the OpenGL driver.

## What works

- **Metal 3D** and **OpenGL** acceleration, GPU compute;
- internal panel composited by the GPU (WindowServer from ~49% to ~3% CPU);
- dynamic GPU clock, up to 1900 MHz under load;
- H.264 and HEVC decode and H.264 encode in hardware;
- on the Lenovo V14 G4 AMN (macOS Tahoe 26.7.3), with the optional features above: Apple's display core drives the panel and an HDMI monitor, with Night Shift, scaled resolutions, brightness and hardware cursor, and the laptop sleeps.

Details in the [README](../README.md) and [CHANGELOG](../CHANGELOG.md).

## Updating the driver

With the driver already installed, only the kext changes:

```bash
bash install-610m.sh --update --kext RembrandtGfx.kext   # or the release .zip; without --kext: the latest release
```

It runs the same macOS check, backs up the whole EFI to `~/Radeon610M-backup/` and replaces only
`EFI/OC/Kexts/RembrandtGfx.kext`. `config.plist` (GPU properties, boot-args) is not changed, and the
GPU and VFCT detection of a first installation are skipped. `--undo` goes back to the EFI from before the driver; to go back only to
the kext from before the update, run the command `--update` prints at the end.

## Uninstall

`bash install-610m.sh --undo` restores the `EFI/OC` from before the installation. Backups stay in `~/Radeon610M-backup/` and in `EFI/OC-backup-610m`; delete them when you no longer need them.

---

Radeon 610M macOS port by **Roger Luft** ([@RLuf](https://github.com/RLuf)) · [GPL-2.0](../LICENSE) · credits and origins in [CREDITS.md](../CREDITS.md) · source: <https://github.com/RLuf/hackintosh-radeon-610m-sequoia>
