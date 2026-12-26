# MendocinoPowerManagement (third-party source)

CPU idle provider (C1 MWAIT, optional C2 SystemIO) for the Ryzen 5 7520U / Mendocino (family 17h, model A0h) under macOS Sequoia, written by HarveyYasuo for the HP 14-em0021la and published under GPL-2.0.

- Origin: [HarveyYasuo/hp-14-em0021la-sequoia](https://github.com/HarveyYasuo/hp-14-em0021la-sequoia), commit `5a4cae73051277ff2276876cfad53ecb9428fe61` (2026-12-06), folders `src/MendocinoPowerManagement` (version 0.4.2) and `src/MendocinoTelemetry/Shared/MendocinoCpu.h`.
- Copied without the prebuilt `MendocinoPowerManagement.kext` and `build/`.
- Changed here on 2026-12-19 by Roger Luft: `Sources/MendocinoCppcEpp.cpp` and `Shared/CppcAutomaticPolicy.h` read the CPPC bounds from `CPPC_CAP1` of each CPU, in place of the fixed values of the Ryzen 5 7520U (the Ryzen 3 7320U reports 17 as its lowest).
- CI builds the kext with the same MacKernelSDK and Lilu 1.7.2 used for RembrandtGfx.
- License: [`LICENSE`](LICENSE) (GPL-2.0, from the origin repository) and [`MendocinoPowerManagement/LICENSE.SMCAMDProcessor`](MendocinoPowerManagement/LICENSE.SMCAMDProcessor) for the reused idle infrastructure.
- Its own documentation: [English translation](MendocinoPowerManagement.en.md), and the [original in Spanish](MendocinoPowerManagement/README.md) by HarveyYasuo, kept as written.
- Changed here by hatsn71 (0.4.3 to 0.4.8, 2026-12-20 to 2026-12-26; 0.4.6 lets CPPC be enabled again after an S3 wake, 0.4.7 sets CPU 0's TSC to 0 at the wake, 0.4.8 takes in the CPPC bounds above): `Sources/MendocinoTscSync.cpp` syncs the cores' TSCs once at boot and once after a wake, in place of AmdTscSync (`-rmbnotscsync` = off), and reads the C-state MSRs once. The results are in ioreg: `MendocinoTscSyncBoot`, `MendocinoTscSyncWake`, `MendocinoCStates`.
- Changed here by hatsn71: `Sources/LiluPlugin.cpp` lets Lilu start the plugin on Tahoe as well (maximum kernel `KernelVersion::Tahoe` instead of `Sequoia`); the `pmDispatch` ABI is the same in both kernels.
