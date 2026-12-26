<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# docs/porte-610m/ — the Radeon 610M port

Everything the port of RembrandtGfx to the Radeon 610M (Mendocino, `1002:1506`) is made of. The folder name is Portuguese for "610M port"; paths are kept as they are because scripts, the `Release` workflow and the changelog refer to them.

| Folder | What it holds | Start here |
|---|---|---|
| [`patches/`](patches/) | The driver: 71 patches applied with `git am` over upstream RembrandtGfx `87a01b5`. | [`patches/README.md`](patches/README.md), the index with the kext label after each patch |
| [`setup/`](setup/) | Build scripts (macOS and Linux) and the lab scripts used on the development machine to arm, boot and check each stage. | [`setup/README.md`](setup/README.md) |
| [`tools/`](tools/) | Research tools: readers for the video BIOS, the firmware headers and the Linux register headers, generators of the display tables, the user-space test of the IP discovery parser and the log cutter. | [`tools/README.md`](tools/README.md) |
| [`tools-fzmacinstall/`](tools-fzmacinstall/) | Boot diagnosis and one-boot video experiment tools taken to the test machine, and `kc-le.py`, the reader of kexts inside a macOS Kernel Collection. | [`tools-fzmacinstall/README.md`](tools-fzmacinstall/README.md) |
| [`generated/`](generated/) | Tables produced by the generators in `tools/` for DCN 3.1.6. | [`generated/README.md`](generated/README.md) |
| [`patches-nuvem-2311/`](patches-nuvem-2311/) | Four stand-alone patches of 23 and 24 Nov 2026, kept as a record. | [`patches-nuvem-2311/README.md`](patches-nuvem-2311/README.md) |
| [`linux-capture/`](linux-capture/) | Display registers and DMCUB commands recorded on Linux on the V14 G4 AMN, and the comparisons with macOS. | [`linux-capture/SUMMARY.md`](linux-capture/SUMMARY.md) |

| Notes | About |
|---|---|
| [`HDMI.md`](HDMI.md) | The HDMI port: status and how to drive it |
| [`DAL-HANDOFF.md`](DAL-HANDOFF.md) | Apple's display core on the 610M |
| [`S3-DISPLAY.md`](S3-DISPLAY.md) | The panel after an S3 wake |
| [`AUDIO.md`](AUDIO.md) | Built-in audio (Realtek ALC257) |
| [`DMCUB-FW-RE.md`](DMCUB-FW-RE.md) | Reverse-engineering notes of the DMCUB firmware |
| [`LINUX-DMCUB-CAPTURE.md`](LINUX-DMCUB-CAPTURE.md), [`LINUX-CHECK-IOMMU-OFF.md`](LINUX-CHECK-IOMMU-OFF.md), [`LINUX-CHECK-MMHUB.md`](LINUX-CHECK-MMHUB.md) | How the Linux recordings were made |

Kext numbers above `0060` in these notes are those of the old series (branch `dev`).

To build the driver: `bash setup/build-mac.sh patches` on macOS (see [`setup/README.md`](setup/README.md)). To install a built driver: [`../INSTALL.md`](../INSTALL.md).
