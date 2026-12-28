<!-- SPDX-License-Identifier: GPL-2.0-only | Part of the Radeon 610M macOS port by Roger Luft: https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# KrispAMD — Discord's Krisp noise suppression on AMD CPUs

A small Lilu plugin. Without it, joining a Discord voice call with **Noise Suppression: Krisp** closes the Discord window and reloads it, over and over: Krisp's Intel MKL looks for `GenuineIntel` in cpuid, prints `Intel MKL ERROR: CPU 0 is not supported.` and ends the process. The plugin changes the check to `AuthenticAMD` in memory. Discord's file and its signature stay as they are.

**Status:** 0.1.0 works (2026-12-27, Discord 0.0.429, Ryzen 5 7520U, macOS 26.7.3, one boot): in a voice call Krisp processed 8005 frames of 10 ms in 80 s, 0.56 ms each, and Discord stayed up. RembrandtGfx and AirportMtkBtPatcher, which hook the same kernel function, loaded next to it. Not tested: a wake from sleep, a Discord update.

The environment variable `MKL_DEBUG_CPU_TYPE=5` ([Fix-AMD-Discord-CLI](https://github.com/Hachi-R/Fix-AMD-Discord-CLI)) does nothing here: this version of MKL no longer reads it.

| File | What it holds |
|---|---|
| `KrispAMD.cpp` | The plugin: hooks `cs_validate_page`, patches only `discord_krisp.node`, only on an AMD CPU |
| `krisp_patch.hpp` | The bytes it looks for and what it writes, shared with the test |
| `test.cpp` | Applies the same patch to the installed Krisp inside a test process and checks a matrix product |
| `install-efi.sh` | Backs up the EFI folder, copies the kext and adds its `config.plist` entry; asks for the administrator password |
| `info.c`, `Info.plist`, `Makefile` | Kext entry points, bundle and build |

## Build and test

Needs `~/fzdrv/src/MacKernelSDK` and `~/fzdrv/src/Lilu-1.7.2`, which `docs/porte-610m/setup/build-mac.sh` downloads.

```bash
make && make test
```

Run `make test` again after a Discord update: `OK` is the good result. `FAILED`, or `CPU 0 is not supported` from MKL, means that the new Krisp needs another pattern, and the kext then leaves it alone. With the kext loaded the test finds 0 checks, because they are already patched, and still ends with `OK`.

## Use

`bash third_party/krisp-amd/install-efi.sh` after the build, then restart. It puts `KrispAMD.kext` in `EFI/OC/Kexts` with an entry after `Lilu.kext` in `Kernel > Add`. macOS Sequoia and Tahoe. The `config.plist` from before stays next to it as `config-before-krispamd.plist`: copy it back from macOS Recovery when a boot fails.

- `-krispamdoff` turns it off; without Krisp, Discord works with Noise Suppression on Standard or None.
- After a boot, `log show --last boot --predicate 'eventMessage CONTAINS "krispamd"'` should show `ready` and `CPU checks patched`. Lilu's early lines can be missing there (they were on the first boot); `kextstat | grep KrispAMD` tells whether it is loaded.
- While Krisp's patched pages are in memory, a program that reads the file sees the patched bytes too, so `codesign -v` on it can fail until the pages are dropped.
