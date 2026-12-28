<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# Credits, Origins & Licenses

This project is a derivative work and states so explicitly. An audit was carried out on November 26, 2026 comparing every line of code added by the patch series (1,380 lines of 38 characters or more across the 47 code patches; the 48th patch adds only the third-party notice) against all consulted third-party codebases.

## Base: RembrandtGfx (GPL-2.0)

- Origin: [caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh](https://github.com/caoshiyuan0211-blip/winmax2-2022-6800u-hackintosh), commit `87a01b51c4a16123f88a50cfe9c4f85990b7c2cc` (2026-11-15).
- This is the Radeon 680M driver on top of which the entire patch series is applied. The Radeon 610M port is a derivative work and follows the same **GPL-2.0** license ([`LICENSE`](LICENSE)).
- Because the patches move and edit upstream code, 46 lines in the series match another derivative of the same upstream (`wzh4869/Radeon-680M-Hackintosh`). All 46 already exist in upstream `87a01b5`: no code was copied from that other project.

## Radeonized (MIT)

- Origin: [FranciumOS-org/Radeonized](https://github.com/FranciumOS-org/Radeonized), commit `a5399fe1f3f0338dce3996c6638e78822c5d942c` (2026-11-22). Driver for the Radeon 680M/660M; does not support the 610M.
- Identical lines: 1 (a standard Lilu API call). There is no verbatim copying, but there is **ported logic and applied findings**, acknowledged explicitly:
  - `buildV2` (patch 0045): rewritten in this project's style from `rb_otg_to_v2` (`src/common/rb_otg.h`), with the same checks. Difference: totals use register + 1, matching Linux programming.
  - AGDC `0x921` response (patch 0045): layout from `rb_agdc_link_config` (`src/common/rb_agdc.h`), also verified in disassembly of Apple's binary.
  - AGDC `0x711` scaler capability response (patch 0042): the "unscaled" entry and the finding that only this type is required.
  - Frame address polling at `flip+0x08` on every tick (patch 0044): idea from `hubpPoll`.
  - Linear display surfaces via `getPreferredSwizzleMode2` (patch 0047): Radeonized hooks the same function to force linear mode on all surfaces; here it is restricted to display surfaces only.
- Required MIT license notice, reproduced verbatim:

```
MIT License

Copyright (c) 2026 RembrandtGPU contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## MendocinoPowerManagement (GPL-2.0)

- Origin: [HarveyYasuo/hp-14-em0021la-sequoia](https://github.com/HarveyYasuo/hp-14-em0021la-sequoia), commit `5a4cae73051277ff2276876cfad53ecb9428fe61` (2026-12-06), `src/MendocinoPowerManagement` (0.4.2) and `src/MendocinoTelemetry/Shared/MendocinoCpu.h`.
- Copied into [`third_party/mendocino/`](third_party/mendocino/), with the origin's `LICENSE` and `LICENSE.SMCAMDProcessor`. Changed here on 2026-12-19 by Roger Luft in two files, `Sources/MendocinoCppcEpp.cpp` and `Shared/CppcAutomaticPolicy.h`: the CPPC bounds are read from each CPU. hatsn71 made it start on Tahoe and sync the time stamp counters (`Sources/MendocinoTscSync.cpp`); list in [`third_party/mendocino/README.md`](third_party/mendocino/README.md). Separate kext, optional (`install-610m.sh --power`); RembrandtGfx does not use its code.

## 660m-Metal (GPL-2.0)

- Origin: [rthh21/660m-Metal](https://github.com/rthh21/660m-Metal), commit `d5937e5fc12ec15b5265592ad473ad7db6a9dd2d` (2026-11-23). Radeon 660M driver for the Lenovo 82TL.
- [`installer/acpi/SSDT-S3.aml`](installer/acpi/SSDT-S3.aml) and [`SSDT-S3.dsl`](installer/acpi/SSDT-S3.dsl) are copied unchanged from its `dist/acpi/` (AML sha256 `3055844af2c5f9556f673dc190c6f652b98cf9bb5f9ec0e0f7932968edbff9a9`).
- Ported into the kext (patch `0069`): the PSP teardown at the sleep, the POST at the wake and the GART part.
- Same license as this project ([`LICENSE`](LICENSE)).

## Hardware Programming References (No Code Copied)

- **Linux `amdgpu`** (v6.12; GPL-2.0 and MIT per file): register offsets and bitfields (`dcn_3_1_6_offset.h`, `dcn_3_1_6_sh_mask.h`), documented sequences (`hubp3_program_tiling`, OPTC, PSP, and GFX programming). Identical lines: 0.
- **Linux HD Audio** (`sound/hda/codecs/realtek`, GPL-2.0): what coefficient `0x10` bit 9 does on the ALC257 and the microphone boost limit. Read-only reference.
- **Mesa** (MIT): AddrLib's `addrinterface.h` (`ADDR2_SURFACE_FLAGS` bit ordering) and `radeonsi` values for Mendocino (`GE_PC_ALLOC`). Read-only reference.
- **IOGraphics-599** (Apple, APSL 2.0): public source code consulted for `IOFramebuffer::open` call ordering and `IOBootNDRV` behavior. Identical lines: 0.

## Tools

- [Lilu](https://github.com/acidanthera/Lilu) and [OpenCore](https://github.com/acidanthera/OpenCorePkg) (acidanthera, BSD-3-Clause). The kext compiles against Lilu; neither tool is redistributed in this repository.
- [AppleALC](https://github.com/acidanthera/AppleALC) (acidanthera, BSD-3-Clause) and [SimpleHDA](https://github.com/laobamac/SimpleHDA) (laobamac): built-in audio. `installer/audio-alc257.sh` downloads the AppleALC release and adds two verbs to one layout in the user's copy, and its `mic` step patches the user's copy of SimpleHDA; neither is redistributed here.

## Apple

- No Apple source code or binary is distributed. The kext patches the drivers already present on the user's macOS installation at runtime. Knowledge of those drivers was obtained via disassembly for interoperability with hardware Apple does not support.

## License Compliance Status

1. **Done.** The full Radeonized notice (copyright and permission text verbatim) is included in the source tree alongside `buildV2` in `display.cpp` (patch 0048, comment only).
2. **Done.** The compiled binary `src/RembrandtGfx/RembrandtGfx` that accidentally entered patch 0043 during development was removed from the series. The series contains 73 plain-text patch files, zero binaries, applies cleanly with `git am` onto upstream `87a01b5`, and compiles cleanly.
3. **Done.** Git history was cleaned prior to making this repository public: no compiled kext binary, machine VBIOS, or AMD firmware binary exists in any commit of the public repository history.

## Methodology

Every fix was cross-checked against primary sources (disassembly, Linux, Mesa), reviewed by a second agent, and sanity-checked before every reboot. Project led by **Roger Luft** ([about.rogerluft.com.br](https://about.rogerluft.com.br/?lang=en) · [@RLuf](https://github.com/RLuf)), with assistance from Claude (Anthropic).

## AMD Firmware

This repository does not redistribute AMD firmware binaries (`gc_10_3_7_*`, `sdma_5_2_7`, `psp_13_0_8_toc`, `dcn_3_1_6_dmcub`). When compiling the kext locally (or in release builds), firmware blobs come from upstream `linux-firmware` and remain subject to [`LICENSE.amdgpu`](LICENSE.amdgpu) (copy of `LICENSES/LICENSE.amdgpu`).
