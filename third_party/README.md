<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# third_party/ — modules next to the driver

| Folder | What it is | Origin and license |
|---|---|---|
| [`mendocino/`](mendocino/) | MendocinoPowerManagement, the optional CPU idle module (C1, and C2 on request) for the Ryzen 5 7520U. The `Release` workflow builds it next to RembrandtGfx and `installer/install-610m.sh --power` installs it. | [HarveyYasuo/hp-14-em0021la-sequoia](https://github.com/HarveyYasuo/hp-14-em0021la-sequoia), commit `5a4cae7`, GPL-2.0; its own notices are inside the folder, and the changes made here are listed in its [README](mendocino/README.md) |
| [`krisp-amd/`](krisp-amd/) | KrispAMD, a Lilu plugin that keeps Discord alive when its Krisp noise suppression starts on an AMD CPU. Built with `make` there and installed with its `install-efi.sh`; not in the release. | written here by hatsn71, GPL-2.0; patches Discord's Krisp in memory and holds none of its code |
| [`simplehda-mic/`](simplehda-mic/) | The fix for the clicks in the built-in microphone with SimpleHDA 1.0.3, and the program that measures them. `installer/audio-alc257.sh mic` applies it. | written here by hatsn71, GPL-2.0; [SimpleHDA](https://github.com/laobamac/SimpleHDA) is by laobamac and is not included |

Nothing here is part of the patch series, and a change here does not move the kext log label. Credits: [`../CREDITS.md`](../CREDITS.md).
