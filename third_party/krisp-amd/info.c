// SPDX-License-Identifier: GPL-2.0-only
// Part of the Radeon 610M macOS port by Roger Luft: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
#include <mach/mach_types.h>

extern kern_return_t KrispAMD_kern_start(kmod_info_t *, void *);
extern kern_return_t KrispAMD_kern_stop(kmod_info_t *, void *);

__attribute__((visibility("default")))
KMOD_EXPLICIT_DECL(io.github.hatsn71.KrispAMD, MODULE_VERSION_STR, KrispAMD_kern_start, KrispAMD_kern_stop)

__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
