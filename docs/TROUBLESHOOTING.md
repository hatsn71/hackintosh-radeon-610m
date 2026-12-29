<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# Hackintosh troubleshooting: installing and running macOS Sequoia

What to do when the macOS Sequoia installation, started from Apple's recovery through OpenCore, stops or seems to freeze, and when the screen freezes with the Radeon 610M driver running. Observed on the reference machine, a Lenovo IdeaPad 1 `82X5` (Ryzen 5 7520U, Radeon 610M), whose installation finished on December 22, 2026.

| Symptom | What to do |
|---|---|
| [`PKDownloadError error 8`](#pkdownloaderror-error-8-while-installing-macos) during the countdown | Start the installation again and leave the computer untouched until it restarts |
| [Long freeze after the first 5 to 10 lines](#macos-installer-freezes-after-the-first-lines-of-the-first-boot) of the installer's first boot | Wait; the boot continues |
| [Apple Account screen](#skip-the-apple-account-during-the-macos-setup) in the setup after the installation | Skip it: **Set Up Later**, then **Skip** |
| [White desktop background](#white-desktop-background-after-installing-macos-sequoia) after the installation finishes | Install the [Radeon 610M driver](INSTALL.md): the animated wallpaper needs graphics acceleration |
| [`VFCT table: NOT published by macOS`](#vfct-table-not-published-by-macos-in-the-driver-installer) when the driver installer runs | Copy the table from Linux on the same computer and pass it with `--vfct` |
| [OpenCore menu waits for a key forever](#opencore-menu-waits-for-a-key-forever) at every boot | Set `Misc` > `Boot` > `Timeout` to `5` in `config.plist` |
| [A game using OpenGL freezes the screen](#a-game-using-opengl-freezes-the-screen) | Install `v0057` or newer |
| [The screen freezes under heavy load](#the-screen-freezes-under-heavy-load) | Install `v0060` or newer |
| [Purple blocks in screen recordings](#purple-blocks-in-screen-recordings) | Install a kext labelled `0072` or newer |
| [The brightness does not change after a hibernate](#the-brightness-does-not-change-after-a-hibernate) | Plug an HDMI monitor in once; install a kext labelled `0077` or newer |

For other problems with the graphics driver and its installer, see [Common problems](INSTALL.md#common-problems) in the installation guide.

---

## PKDownloadError error 8 while installing macOS

**Symptom.** *Reinstall macOS Sequoia* stops during the countdown with:

```text
The operation couldn't be completed. (PKDownloadError error 8.)
```

**When it happens.** The error appeared when the computer was touched during the countdown: a pointer movement or a click. Left alone for as long as it needed, the installation went through.

**What to do**

1. Start *Reinstall macOS Sequoia* again and choose the same volume.
2. Once the countdown starts, do not touch the mouse, trackpad or keyboard until the computer restarts by itself.
3. Ignore the time shown. The estimate is very imprecise: it can stand still or jump while the installation keeps going.

**Possible cause.** The interaction triggers a watchdog in the installer, which ends in a timeout and reports the download as failed.

**Where to look.** The installer records the error in its log. In the recovery, open it with **Window** > **Installer Log**; on the installed macOS, run in Terminal:

```bash
grep -nEi "PKDownloadError|watchdog|timed out|timeout" /var/log/install.log | tail -40
```

## macOS installer freezes after the first lines of the first boot

**Symptom.** On the first boot of the installer, after you choose the entry and confirm, the screen prints about 5 to 10 lines and then stands still for a long time. It does not happen every time: on other boots of the same machine it goes straight through.

**What to do.** Wait, without turning the computer off. The boot continues by itself.

**Possible cause.** The search for USB devices at that point of the boot. To shorten it, leave connected only what the installation needs: the installation disk, the network adapter, and the keyboard and mouse if they are external.

**When it is a different problem.** If the last line on the screen is `[EB|#LOG:EXITBS:START]`, the kernel has not started yet and waiting does not help. See [Boot-hang diagnosis](https://github.com/RLuf/fzmacinstall#5-boot-hang-diagnosis-slide-providemaxslide-and-hfsplusefi) in `fzmacinstall` and [Dortania's page on that line](https://dortania.github.io/OpenCore-Install-Guide/troubleshooting/extended/kernel-issues.html#stuck-on-eb-log-exitbs-start).

## Skip the Apple Account during the macOS setup

On the first start after the installation, the setup assistant asks you to sign in to an Apple Account (formerly Apple ID) or create one. **Do neither at this point:**

1. On the Apple Account sign-in screen, choose **Set Up Later** (some versions show **Skip**).
2. Confirm with **Skip**.
3. Create the computer's local user and finish the setup.

macOS works with the local user alone. The account can be added at any time in **System Settings** > **Sign in**, at the top of the sidebar.

## White desktop background after installing macOS Sequoia

**Symptom.** The installation finishes, the desktop opens and the background is white, with no icons on it.

**Cause.** The animated wallpaper of macOS Sequoia is drawn by the GPU with Metal. Before the graphics driver is installed there is no acceleration, so the wallpaper is not drawn and the background stays white. The installation itself is fine.

**What to do.** Install the Radeon 610M driver with the [installation guide](INSTALL.md). With the driver, the animated *Sequoia* and *Macintosh* wallpapers run on the reference machine. To have a background before that, choose a still picture or a color in **System Settings** > **Wallpaper**.

---

## VFCT table: NOT published by macOS, in the driver installer

**Symptom.** The Radeon 610M driver installer (`install-610m.sh`) stops in its first step:

```text
== Machine
   GPU 1002:1506: PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)
   VFCT table: NOT published by macOS (use --vfct with a copy; see the guide)
   ok  GPU path: PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)

STOPPED: the VFCT table (video BIOS) is missing. Pass --vfct FILE (the guide explains how to get it).
```

**What it is.** `VFCT` is the ACPI table in which the computer's firmware keeps the video BIOS of the Radeon 610M. The installer builds from it the ROM the driver loads. It reads the table from macOS; when macOS does not list it, the installer needs a copy of the table in a file.

**Where it was seen.** On the reference machine with macOS Sequoia 15.8.5 (24H350) and driver v0044: `ioreg` showed no `ACPI Tables` property. To check on yours (it prints `0` when the table is not there):

```bash
ioreg -l -w0 -r -c AppleACPIPlatformExpert -d 1 | grep -c '"VFCT"'
```

**What to do.**

1. Start Linux **on the same computer**: one installed beside macOS, or a live USB such as Ubuntu.
2. Copy the table to a file:

   ```bash
   sudo cp /sys/firmware/acpi/tables/VFCT ~/VFCT.bin
   ```

3. Put `VFCT.bin` where macOS can read it, such as a USB stick formatted as FAT32 or exFAT, and back in macOS copy it to `Downloads`.
4. Run the installer with the file:

   ```bash
   bash install-610m.sh --vfct ~/Downloads/VFCT.bin
   ```

   The first step still prints the `NOT published` line, and the installer goes on with the file: `ROM ready: ... (46592 bytes, VRAM 2048 MB)` on the reference machine. Add `--apply` to install.

**Each computer needs its own table.** The file carries the video BIOS of the computer it was copied from. Copy it from the computer that will run the driver; a file from another model, or from someone else's machine, is another video BIOS. The installer checks that the file is a `VFCT` table and that it has a `1002:1506` image before using it.

The whole installation, command by command, is in [Installing the driver by hand](MANUAL-INSTALL.md).

---

## OpenCore menu waits for a key forever

**Symptom.** At every boot the OpenCore menu stays on the screen until a key is pressed, so the computer never starts macOS by itself, for example after a restart asked from Terminal.

**Cause.** `Misc` > `Boot` > `Timeout` is `0` in `EFI/OC/config.plist`. With `0` the menu has no countdown. Measured on the reference machine: with `0` the menu waited for a key; with `5` it started the default entry by itself after 5 seconds.

**What to do.** Set the timeout to 5 seconds, with the EFI partition mounted (replace `EFI` with the name your EFI partition has under `/Volumes`):

```bash
sudo plutil -replace Misc.Boot.Timeout -integer 5 /Volumes/EFI/EFI/OC/config.plist
```

---

## A game using OpenGL freezes the screen

**Symptom.** With the Radeon 610M driver up to `v0056`, a game that draws with OpenGL stops the screen. Seen on the reference machine with SuperTuxKart 1.5 on its OpenGL renderer.

**What to do.** Install [`v0057`](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/releases/tag/v0057) or newer. The boot-arg it uses, `-rmbpcalloc7e`, is already among the ones the installer writes. If the screen is stopped, restart the computer first.

**What was measured.** With `v0057` on the reference machine (macOS 15.8.5), SuperTuxKart 1.5 on OpenGL 4.1 ran four 60 s profile runs at 115.7 to 118.2 frames per second with no GPU hang. Details in [OpenGL from `v0057`](INSTALL.md#opengl).

---

## The screen freezes under heavy load

**Symptom.** With the Radeon 610M driver up to `v0059`, the screen freezes while the GPU is under heavy load. Reproduced on the reference machine (macOS 15.8.5) while scrolling a page of sixty 4000 x 3000 photos in Firefox with Apple Maps open.

**What to do.** Install [`v0060`](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/releases/tag/v0060) or newer: interrupts keep running under heavy load. If the screen is stopped, restart the computer first.

**What was measured.** With `v0060` on the same machine, about 710,000 Metal command buffers completed under a load generator with 0 errors. The same photos, a WebGL 2 page and Apple Maps open together ran for 4 minutes in Firefox and 3 min 46 s in Chrome with no error line in the driver log.

**If it still freezes.** Open an [issue](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/issues) with the release installed, the macOS version, the program in use, `/private/var/log/rmb-msgbuf.log` and any `.gpuRestart` file from `/Library/Logs/DiagnosticReports`.

---

## Purple blocks in screen recordings

**Symptom.** A screen recording shows small purple, red or blue blocks that come and go, while the screen itself was fine. Seen with kext `0071` on macOS 26.7.3 with the `MacBookPro16,2` SMBIOS; other videos made with the hardware H.264 encoder can have them too.

**What to do.** Install a kext labelled `0072` or newer (`bash installer/install-610m.sh --update --kext RembrandtGfx.kext`) and restart. Recordings made before stay as they are: the blocks are in the file.

**What was measured.** Every B-frame of the hardware encoder was wrong and no other frame. Without B-frames the test pictures come out right. `tools/vt-encode-test.swift` checks it. Details in [the video engine notes](vcn/RESEARCH.md).

## The brightness does not change after a hibernate

**Symptom.** After a wake from hibernate the brightness slider moves, but the panel stays dim. Seen with kext `0076`, when the lid was closed as the laptop went to sleep and opened to wake it.

**What to do.** Plug an HDMI monitor in once: the brightness works again at once. Install a kext labelled `0077` or newer against it: with it the brightness worked after a hibernate with the lid closed (one test).

**What was measured.** macOS still counted the panel as off (`ioreg -rw0 -c AppleBacklightDisplay` shows `"dsyp"` with the value 0; 2 is on), and then hands no brightness to the driver. If the slider moves down by itself instead, that is macOS' automatic brightness: turn it off in System Settings, Displays.

---

Did you hit something else? Open an [issue](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/issues) with the computer model, the macOS version and a photo of the last lines on the screen.

Radeon 610M macOS port by **Roger Luft** ([@RLuf](https://github.com/RLuf)) · [GPL-2.0](../LICENSE) · credits and origins in [CREDITS.md](../CREDITS.md)
