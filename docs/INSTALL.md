# Installing the Radeon 610M driver

🌐 **English** · [Português (Brasil)](INSTALACAO.md)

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

**Reference machine:** Lenovo IdeaPad 1 `82X5` (Ryzen 5 7520U), BIOS set to 2048 MB of video memory. Tell us how it went on your machine in an [issue](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/issues).

**Do not use together:** WhateverGreen and NootedRed. The installer disables both in `config.plist`, because they compete with this driver for the GPU.

---

## Step 1 — Rescue USB stick

Keep the USB stick you installed macOS with: it has an EFI that boots the system **without** this driver. If you no longer have it, copy your current EFI to a USB stick formatted as FAT32 (GUID scheme), into an `EFI` folder at its root.

Test it first: restart, pick the USB stick in the BIOS boot menu (on the Lenovo, usually `F12`) and check that macOS boots from it.

## Step 2 — Download

If the [latest release](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/releases/latest) has a `Radeon610M-<version>.zip` file, download it: it carries the driver, the installer and this guide (go into the `instalador` folder inside it). If not, on the repository page click **Code** > **Download ZIP** and unzip it.

Open **Terminal** and go to the installer folder, for example:

```bash
cd ~/Downloads/hackintosh-radeon-610m-sequoia-main/instalador
```

With `Radeon610M-<version>.zip`, the installer uses the driver that comes with it. With the code ZIP, it downloads the driver from the latest release and checks it against the release's `SHA256SUMS`.

## Step 3 — Check (writes nothing)

```bash
bash instala-610m.sh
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
bash instala-610m.sh --aplicar
```

It repeats the check, shows what it will do and continues only if you type `SIM` ("yes"). Then it:

1. copies the **whole EFI** to `~/Radeon610M-backup/<date-time>/`;
2. copies `RembrandtGfx.kext` (and `Lilu.kext`, if it was missing) to `EFI/OC/Kexts`;
3. writes `config.plist` with:
   - `RembrandtGfx.kext` in `Kernel > Add`, right after Lilu;
   - in the GPU's `DeviceProperties`: `device-id` `FF730000`, `ATY,bin_image` (the generated ROM), `CFG_NO_BOOT_PWDN`, `CFG_USE_AGDC` and `model`;
   - the boot-args `rmbstage=3 -rmbfbstubs -rmbirqauto -rmbgopfb -rmbpcalloc7e -rmbagdc -rmbgopflip -rmbgoplinear` (the ones you already had, like `-v`, stay).

## Step 5 — Restart and check

Restart and, back in macOS, run in Terminal:

```bash
bash confere-610m.sh
```

If every check passes, macOS is using the GPU. To exercise Metal, use an app like Geekbench (Metal GPU test) or pick the animated *Sequoia* wallpaper in `System Settings` > `Wallpaper`.

## If it does not boot

1. Boot from the **rescue USB stick** (Step 1).
2. In Terminal, in the installer folder:

   ```bash
   bash instala-610m.sh --desfazer
   ```

   It restores `EFI/OC` from the newest backup (asks for `SIM`).
3. Restart normally. Open an [issue](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/issues) with the laptop model, the Step 3 output and, if it exists, the file `/private/var/log/rmb-msgbuf.log`.

---

## Common problems

**"tabela VFCT: NÃO publicada pelo macOS"** (macOS does not publish the VFCT table)
Get the table from Linux booted from a USB stick (any live USB, such as Ubuntu):

```bash
sudo cp /sys/firmware/acpi/tables/VFCT ~/VFCT.bin
```

Copy `VFCT.bin` to macOS and run `bash instala-610m.sh --vfct ~/VFCT.bin`.

**"não consegui montar o caminho da GPU"** (could not build the GPU path)
Use acidanthera's [gfxutil](https://github.com/acidanthera/gfxutil/releases): run `./gfxutil` and look for the line with `1002:1506`. The text after `=` is the path. Then run `bash instala-610m.sh --gpu-path 'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'`, using yours.

**Video memory other than 2048 MB**
The installer uses 2048 MB, the Lenovo 82X5 BIOS value. If your BIOS reserves another size (option *UMA Frame Buffer Size*, or `sudo dmesg | grep -i "VRAM:"` on Linux), pass it, e.g. `--vram-mb 1024`.

**"não achei a partição que o OpenCore usou no boot"** (could not find the partition OpenCore booted from)
List partitions with `diskutil list`, find the `EFI` partition of the disk with OpenCore and pass it: `--efi disk0s1`.

**macOS is not 15.8.1**
The driver adapts Apple binaries measured on 15.8.1. On another version it may not boot. The installer warns but lets you continue; the way back is the same as [If it does not boot](#if-it-does-not-boot).

**macOS Tahoe 26 (experimental)**
On `26.x` the installer first runs `confere-binarios.py`, which compares Apple's AMD kexts and Metal driver on this macOS with every symbol, byte pattern and prologue the driver uses. If anything is missing it stops before touching the EFI. On 26.7.3 (`25G342`) the check passes with 0 failures, but the 610M has **not yet been booted on Tahoe**. Use Lilu 1.7.2 or newer: older Lilu does not load on 26. You can run the check alone, on any Tahoe machine: `python3 -I confere-binarios.py`.

---

## What works

Measured on the Lenovo IdeaPad 1 82X5 (details in the [README](../README.md) and [CHANGELOG](../CHANGELOG.md)):

- **Metal 3D** and **OpenGL** acceleration, GPU compute;
- internal panel composited by the GPU (WindowServer from ~49% to ~3% CPU);
- dynamic GPU clock, up to 1900 MHz under load.

## Uninstall

`bash instala-610m.sh --desfazer` restores the `EFI/OC` from before the installation. Backups stay in `~/Radeon610M-backup/`; delete them when you no longer need them.
