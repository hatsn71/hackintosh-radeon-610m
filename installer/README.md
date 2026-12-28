<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# installer/ — installer of the Radeon 610M driver

Runs on the user's macOS Sequoia or Tahoe 26, booted through OpenCore. The step-by-step guide is [`../docs/INSTALL.md`](../docs/INSTALL.md). The release package `Radeon610M-<version>.zip` carries this folder next to the built kext.

| File | What it does |
|---|---|
| `install-610m.sh` | `--apply` is the whole installation in one command: it detects the GPU, its path, the video BIOS and the OpenCore EFI, shows what will change, asks for `YES`, backs up the EFI twice (to `~/Radeon610M-backup/` and to `EFI/OC-backup-610m` inside the EFI partition), installs, leaves the check to run by itself at the first login after the restart and offers to restart. With no options it only checks: the same steps in a temporary folder, nothing written. If `python3` is missing (a new macOS has only a stub of it), it asks macOS for Apple's command line tools, waits while you accept them in Apple's window and continues by itself. It lists the graphics cards it finds and stops, before anything is written, when none of them has a driver here. When OpenCore does not name the partition it started from, it finds the EFI partition that holds `EFI/OC/config.plist`. When macOS does not publish the `VFCT` table, it finds a copy (`VFCT*.bin` or `VFCT*.aml`) kept by an earlier installation, next to the script, in `Downloads`, on the EFI partition or on a mounted disk. When the macOS build is not on record for the card, it runs the hooks check given with `--hooks-check`. Run as root, it writes to the home folder of the person logged in. `--undo` restores `EFI/OC` as it was before the driver. |
| `after-restart.sh` | The check after the restart, run by itself. `--apply` copies it, with the rest of this folder, to `~/Radeon610M-backup/tool/` and writes the LaunchAgent `io.github.rluf.radeon610m.check`, which calls it at login. At the first login after a restart it runs `check-610m.sh`, saves the report as `~/Radeon610M-backup/after-restart-<date-time>.txt`, opens it on the screen, records the result and removes its LaunchAgent. A login with no restart in between leaves it for the next start. |
| `gpus.json` | The cards the installer knows: the supported one (`1002:1506`, with the PCI revisions and the macOS builds on record, each with its source) and the ones it refuses, with the reason. A new card enters here together with its driver. |
| `check-610m.sh` | After the restart, checks whether the driver came up. Read-only. |
| `radeon610m.py` | The tools the installer calls: `detect` (lists the graphics cards and classifies them by `gpus.json`, finds the GPU and its OpenCore path and saves the ACPI `VFCT` table), `vfct-info` (says what a file holds as a `VFCT` table and fails when it is not one with the video BIOS of the `1002:1506`), `rom` (builds the video BIOS the driver needs from the `VFCT`) and `config` (edits the OpenCore `config.plist`; `--dry-run` only shows). Python 3 standard library only. |
| `check-binaries.py` | Checks that this macOS's Apple binaries have every symbol and byte pattern the driver uses. Read-only. |
| `features.sh` | Turns the optional features on and off: hardware cursor, HDMI, Apple's display core, quiet logs, GPU cap on battery and more. |
| `vcn-test.sh` | Shows and switches hardware video. |
| `power-mendocino.sh` | CPU idle module, TSC sync and CPPC/EPP, on Sequoia and Tahoe. |
| `audio-alc257.sh` | Built-in audio of the V14 G4 AMN; `mic` removes the clicks in the microphone. |
| `acpi/` | `SSDT-S3`, the table that lets macOS sleep. |
| `display-override/` | `1600×900` for the panel of the V14 G4 AMN. |

## How to use

```bash
bash install-610m.sh --apply    # the whole installation: two backups, install, restart offer; the check runs by itself after the restart
bash install-610m.sh            # check only, writes nothing
bash install-610m.sh --update   # driver installed: replace only the kext
bash install-610m.sh --check    # the check after the restart, at any time
bash install-610m.sh --undo     # restore the EFI from before the driver
```

Options of `install-610m.sh`, for when automatic detection is not enough:

| Option | Meaning |
|---|---|
| `--kext FILE` | `RembrandtGfx.kext` or the release `.zip`. Default: the kext next to the script; otherwise it downloads the latest release and verifies `SHA256SUMS`. |
| `--vfct FILE` | Copy of the ACPI `VFCT` table (from `/sys/firmware/acpi/tables/VFCT` on a Linux booted from a USB stick). Default, when macOS does not publish the table: the first `VFCT*.bin` or `VFCT*.aml` holding the video BIOS of the `1002:1506` in `~/Radeon610M-backup`, next to the script, in `Downloads`, on the Desktop, on the EFI partition (`SysReport/ACPI`, `EFI/OC`, root) or at the root of a mounted disk. |
| `--gpu-path PATH` | GPU path in OpenCore, e.g. `'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'`. |
| `--vram-mb N` | Video memory reserved by the BIOS (UMA), in MB. Default `2048`. |
| `--efi DISK` | EFI partition to use, e.g. `disk0s1`. Default: the one OpenCore booted from; when OpenCore does not say, the EFI partition of the Mac that holds `EFI/OC/config.plist` (with more than one, the one on the disk macOS runs from). |
| `--update` | Driver already installed: backs up the EFI and replaces only `RembrandtGfx.kext`; `config.plist` stays as it is. It prints the command that puts the old kext back. |
| `--check` | Post-boot check at any time (the same as `check-610m.sh`). |
| `--unverified-revision` | With `--apply`: go on with a 610M whose PCI revision is not in `gpus.json`. |
| `--hooks-check FILE` | Tool that checks, on this macOS, every point the driver hooks. It runs when the macOS build is not in `gpus.json` for the card; if it fails, nothing is written. Default: `confere-ganchos.py` next to the script, when present; `check-binaries.py` on macOS 26. |
| `--no-auto-check` | With `--apply`: do not leave the check to run by itself at the next login. |
| `--power` | Also installs `MendocinoPowerManagement.kext` (CPU idle C1/C2 for the Ryzen 5 7520U; macOS 15.6 to 15.8; on Tahoe use `power-mendocino.sh`). Source in [`../third_party/mendocino/`](../third_party/mendocino/). |

The options `--aplicar` and `--desfazer` of the releases up to `v0041` are still accepted.

## What stops the installer before it writes

| Situation | What it does |
|---|---|
| No graphics card with a driver here (Radeon 680M, 780M, Vega, Intel only, Nvidia) | Lists what it found with the reason and exits with code 3, even with `--gpu-path`. |
| 610M with a PCI revision not on record | The check goes on with a warning; `--apply` needs `--unverified-revision`. |
| macOS build not on record and the hooks check fails | Exits with code 3. |
| Backup in the home folder not equal to the EFI | Stops. |
| More than one EFI partition with OpenCore and none on the disk macOS runs from | Lists them and stops; `--efi` settles it. |
| `VFCT` table not published by macOS and no copy found | Stops and says how to get the table and where to leave it. |

## Ways back

- `bash ~/Radeon610M-backup/tool/install-610m.sh --undo` (the copy `--apply` keeps), or `bash install-610m.sh --undo` from this folder, on the same macOS, or on another macOS (the installation USB stick): with no backup in that home folder it uses `EFI/OC-backup-610m`.
- From Linux, Windows or the UEFI shell: in the EFI partition, rename `EFI/OC` to `EFI/OC-with-610m` and `EFI/OC-backup-610m` to `EFI/OC`. The note `README-610M.txt` inside the copy says the same.
