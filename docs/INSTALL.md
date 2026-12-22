# Installing the Radeon 610M driver


This guide adds the driver (`RembrandtGfx.kext`) to a macOS Sequoia 15.8.1 (or, experimentally, Tahoe 26) that **already boots through OpenCore** and adds graphics acceleration to it. An installer does the technical work: it detects the GPU, builds the video BIOS in the format Apple's driver expects, copies the kext and edits `config.plist`. Before writing anything, it backs up the EFI.

> [!WARNING]
> This is an experimental kernel-level GPU driver. Do **Step 1** (rescue USB stick) before installing. Without it, a failed boot leaves you with no easy way back.

---

## Before you start

| Requirement | How to check |
|---|---|
| Laptop with an **AMD Radeon 610M** (`1002:1506`: Ryzen 5 7520U, Ryzen 3 7320U and other Mendocino chips) | `System Information` > `Graphics/Displays` shows `Device ID: 0x1506` |
| **macOS Sequoia 15.8.1** (measured) or **Tahoe 26** (experimental, see below) installed and booting through **OpenCore** | `sw_vers -productVersion` prints `15.8.1` or `26.x` |
| **Lilu** in the EFI (if missing, the installer adds the official Lilu 1.7.2) | `EFI/OC/Kexts/Lilu.kext` |
| Apple's command line tools (for `python3`) | `python3 --version`. If missing: `xcode-select --install` |
| Internet access (to download the driver, unless you have the release `.zip`) | — |

**Reference machine:** Lenovo IdeaPad 1 `82X5` (Ryzen 5 7520U), BIOS set to 2048 MB of video memory. Tell us how it went on your machine in an [issue](https://github.com/hatsn71/hackintosh-radeon-610m/issues).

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

1. the macOS version;
2. the **GPU path** (on the Lenovo 82X5: `PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)`);
3. the **VFCT table** (the video BIOS stored by the motherboard firmware);
4. the generated ROM (46,592 bytes on the Lenovo 82X5);
5. the downloaded and verified driver;
6. the EFI partition OpenCore booted from (it asks for your password to mount it);
7. the exact list of changes to `config.plist`.

If any item fails, it stops and says why. See [Common problems](#common-problems).

## Step 4 — Install

```bash
bash install-610m.sh --apply
```

It repeats the check, shows what it will do and continues only if you type `YES`. Then it:

1. copies the **whole EFI** to `~/Radeon610M-backup/<date-time>/`;
2. copies `RembrandtGfx.kext` (and `Lilu.kext`, if it was missing) to `EFI/OC/Kexts`;
3. writes `config.plist` with:
   - `RembrandtGfx.kext` in `Kernel > Add`, right after Lilu;
   - in the GPU's `DeviceProperties`: `device-id` `FF730000`, `ATY,bin_image` (the generated ROM), `CFG_NO_BOOT_PWDN`, `CFG_USE_AGDC` and `model`;
   - the boot-args `rmbstage=3 -rmbfbstubs -rmbirqauto -rmbgopfb -rmbpcalloc7e -rmbagdc -rmbgopflip -rmbgoplinear` (the ones you already had, like `-v`, stay).

## Step 5 — Restart and check

Restart and, back in macOS, run in Terminal:

```bash
bash check-610m.sh
```

If every check passes, macOS is using the GPU. To exercise Metal, use an app like Geekbench (Metal GPU test) or pick the animated *Sequoia* wallpaper in `System Settings` > `Wallpaper`.

## If it does not boot

1. Boot from the **rescue USB stick** (Step 1).
2. In Terminal, in the installer folder:

   ```bash
   bash install-610m.sh --undo
   ```

   It restores `EFI/OC` from the newest backup (asks for `YES`).
3. Restart normally. Open an [issue](https://github.com/hatsn71/hackintosh-radeon-610m/issues) with the laptop model, the Step 3 output and, if it exists, the file `/private/var/log/rmb-msgbuf.log`.

---

## Common problems

**"VFCT table: NOT published by macOS"**
Get the table from Linux booted from a USB stick (any live USB, such as Ubuntu):

```bash
sudo cp /sys/firmware/acpi/tables/VFCT ~/VFCT.bin
```

Copy `VFCT.bin` to macOS and run `bash install-610m.sh --vfct ~/VFCT.bin`.

**"could not build the GPU path"**
Use acidanthera's [gfxutil](https://github.com/acidanthera/gfxutil/releases): run `./gfxutil` and look for the line with `1002:1506`. The text after `=` is the path. Then run `bash install-610m.sh --gpu-path 'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'`, using yours.

**Video memory other than 2048 MB**
The installer uses 2048 MB, the Lenovo 82X5 BIOS value. If your BIOS reserves another size (option *UMA Frame Buffer Size*, or `sudo dmesg | grep -i "VRAM:"` on Linux), pass it, e.g. `--vram-mb 1024`.

**"could not find the partition OpenCore booted from"**
List partitions with `diskutil list`, find the `EFI` partition of the disk with OpenCore and pass it: `--efi disk0s1`.

**macOS is not 15.8.1**
The driver adapts Apple binaries measured on 15.8.1. On another version it may not boot. The installer warns but lets you continue; the way back is the same as [If it does not boot](#if-it-does-not-boot).

**macOS Tahoe 26 (experimental)**
On `26.x` the installer first runs `check-binaries.py`, which compares Apple's AMD kexts and Metal driver on this macOS with every symbol, byte pattern and prologue the driver uses. If anything is missing it stops before touching the EFI. On 26.7.3 (`25G342`) the check passes with 0 failures, but the 610M has **not yet been booted on Tahoe**. Use Lilu 1.7.2 or newer: older Lilu does not load on 26. You can run the check alone, on any Tahoe machine: `python3 -I check-binaries.py`.

---

## What works

Measured on the Lenovo IdeaPad 1 82X5 (details in the [README](../README.md) and [CHANGELOG](../CHANGELOG.md)):

- **Metal 3D** and **OpenGL** acceleration, GPU compute;
- internal panel composited by the GPU (WindowServer from ~49% to ~3% CPU);
- dynamic GPU clock, up to 1900 MHz under load.

On the Lenovo V14 G4 AMN (macOS Tahoe 26.7.3), with the optional features below: Apple's display core drives the panel and an HDMI monitor, with Night Shift, scaled resolutions, brightness and hardware cursor.

## Updating the driver

With the driver already installed, only the kext changes:

```bash
bash install-610m.sh --update --kext RembrandtGfx.kext   # or the release .zip; without --kext: the latest release
```

It runs the same macOS check, backs up the whole EFI to `~/Radeon610M-backup/` and replaces only
`EFI/OC/Kexts/RembrandtGfx.kext`. `config.plist` (GPU properties, boot-args) is not changed, and the
GPU and VFCT detection of a first installation are skipped. With the driver running, the GPU shows as
`0x73ff` and macOS does not publish the VFCT, so `--apply` stops there. `--undo` goes back as usual.

## Hardware video

Since kext `0072` H.264/HEVC decode and H.264 encode run on the GPU's video engine (VCN) by default, and the installer sets the AppleGVA preference apps need on a MacBookPro SMBIOS. `bash installer/vcn-test.sh status` shows it; `bash installer/vcn-test.sh disable` turns it off (`-rmbnovcn`), `bash installer/vcn-test.sh default` back on. VP9 and AV1 stay in software.

## Optional features

```bash
bash installer/features.sh status
bash installer/features.sh on hwcursor      # hardware mouse cursor (kext 0071 or newer; installs it when needed)
bash installer/features.sh on hdmiout       # HDMI as a second display, plug in and unplug at any time (kext 0125)
bash installer/features.sh on dal           # Apple's display core for the panel and HDMI (kext 0181, with hwcursor and hdmiout)
bash installer/features.sh restore          # config.plist (and kext) from before the last change
bash tools/morning-check.sh                 # what the current boot shows
```

`dal` was tested on one laptop only (V14 G4 AMN, `1920×1080` panel). Keep a rescue USB stick at hand for the first boot; `features.sh off dal` goes back to the display the firmware set up. Scaled resolutions appear in System Settings; `1600×900` also needs [`installer/display-override/install-override.sh`](../installer/display-override/install-override.sh), which fits that laptop's panel.

## Sleep (optional, experimental)

Real ACPI S3 sleep needs kext `0242` or newer and one ACPI table. Tested on the Lenovo V14 G4 AMN only.

1. Copy [`installer/acpi/SSDT-S3.aml`](../installer/acpi/SSDT-S3.aml) to `EFI/OC/ACPI` and add it to **ACPI → Add** in `config.plist` (`Enabled` = true). It gives macOS the `_S3` state that the BIOS hides; Windows and Linux do not see it.
2. Add `-rmbs3` to the boot-args and restart.
3. Save your work, then try a short sleep from the Apple menu. The first key only wakes the laptop and macOS stays in a dark wake: press a key again after about 2 s to turn the screen on.

The table reads the BIOS fields `CNSB` and `DAS3`. A laptop whose DSDT lacks them needs a table of its own. An HDMI monitor can stay connected during the sleep from kext `0244` on; `0243` does not wake with one connected. To turn sleep off again, disable the ACPI entry and remove `-rmbs3`.

## CPU power module (optional)

`MendocinoPowerManagement.kext` (source in [`third_party/mendocino/`](../third_party/mendocino/), build it with `make` there) lets the processor rest in C1 (MWAIT), or C2 with `--mode c2`, when idle. It replaces AMDRyzenCPUPowerManagement and SMCAMDProcessor: both register the kernel's CPU power interface, and a second registration panics the kernel, so the script disables them. CPU temperature sensors, AMD Power Gadget and its boost control go away with them. The kext also syncs the cores' time stamp counters at boot and after a wake, so the script disables AmdTscSync and CpuTscSync too; `disable` turns AmdTscSync back on.

```bash
bash installer/power-mendocino.sh enable --kext third_party/mendocino/MendocinoPowerManagement/MendocinoPowerManagement.kext
bash installer/power-mendocino.sh disable    # back to AMDRyzenCPUPowerManagement + SMCAMDProcessor + AmdTscSync
bash installer/power-mendocino.sh restore    # config.plist from before the last change
```

It only runs on the Ryzen 5 7520U (family 23, model 160). Its kernel interface (`PM_DISPATCH_VERSION 102`) is the same on Sequoia and Tahoe, and `0.4.5` was tested on Tahoe. Check it with `ioreg -rc MendocinoPowerManagement -d1`: `MendocinoTscSyncBoot` says `synced` and how many cycles are left (a few hundred), or `left alone` when there was nothing to do.

## Uninstall

`bash install-610m.sh --undo` restores the `EFI/OC` from before the installation. Backups stay in `~/Radeon610M-backup/`; delete them when you no longer need them.
