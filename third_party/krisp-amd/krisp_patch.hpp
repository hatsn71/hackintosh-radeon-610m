// SPDX-License-Identifier: GPL-2.0-only
// Part of the Radeon 610M macOS port by Roger Luft: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
// Finds and patches the CPU vendor check of the Intel MKL inside Discord's Krisp. No kernel headers:
// the kext and test.cpp build the same code.
#pragma once
#include <stddef.h>
#include <stdint.h>

// cmpl $"Genu",d8(%rsp); jne d8; cmpl $"ntel",d8(%rsp); jne d8; cmpl $"ineI",d8(%rsp)
constexpr size_t kCheckSize = 28;

inline bool isVendorCheck(const uint8_t *p) {
	auto cmpl = [](const uint8_t *q, const char *s) {
		return q[0] == 0x81 && q[1] == 0x7c && q[2] == 0x24 &&
		       q[4] == s[0] && q[5] == s[1] && q[6] == s[2] && q[7] == s[3];
	};
	return cmpl(p, "Genu") && p[8] == 0x75 && cmpl(p + 10, "ntel") && p[18] == 0x75 && cmpl(p + 20, "ineI");
}

// Offset of the first check at or after `from`, or `size` when there is none.
// shortcut: a check cut by a page border is not found, match it in two parts when test.cpp reports one.
inline size_t findVendorCheck(const uint8_t *p, size_t size, size_t from) {
	for (size_t o = from; o + kCheckSize <= size; o++)
		if (isVendorCheck(p + o))
			return o;
	return size;
}

// "GenuineIntel" -> "AuthenticAMD", in cpuid's register order (ebx, ecx, edx).
inline void patchVendorCheck(uint8_t *p) {
	const char *amd[] {"Auth", "cAMD", "enti"};
	for (size_t i = 0; i < 3; i++)
		for (size_t b = 0; b < 4; b++)
			p[i * 10 + 4 + b] = static_cast<uint8_t>(amd[i][b]);
}
