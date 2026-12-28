// SPDX-License-Identifier: GPL-2.0-only
// Part of the Radeon 610M macOS port by Roger Luft: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
// Loads the installed Discord's Krisp into this process, never into Discord, patches it page by page as the
// kext does, and multiplies two matrices with its MKL. Run it again after a Discord update.
//   test              patch, then compute (exit 0 = the kext's patch fits this Krisp)
//   test --unpatched  compute without the patch: on an AMD CPU MKL ends the process here
// With the kext loaded the checks arrive already patched: none is found, and both ways compute.
#include <dlfcn.h>
#include <glob.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "krisp_patch.hpp"

static const size_t kPage = 4096;

int main(int argc, char **argv) {
	bool patch = !(argc > 1 && !strcmp(argv[1], "--unpatched"));
	setvbuf(stdout, nullptr, _IONBF, 0);

	char pattern[1024];
	snprintf(pattern, sizeof(pattern), "%s/Library/Application Support/discord/app-*/modules/discord_krisp-*/discord_krisp/discord_krisp.node", getenv("HOME"));
	glob_t g {};
	if (glob(pattern, 0, nullptr, &g) || !g.gl_pathc) { puts("Discord's Krisp not found"); return 2; }
	const char *file = g.gl_pathv[g.gl_pathc - 1];
	printf("%s\n", file);
	if (!dlopen(file, RTLD_LAZY | RTLD_LOCAL)) { puts(dlerror()); return 2; }

	const mach_header_64 *mh = nullptr;
	for (uint32_t i = 0; i < _dyld_image_count(); i++)
		if (strstr(_dyld_get_image_name(i), "/discord_krisp.node"))
			mh = reinterpret_cast<const mach_header_64 *>(_dyld_get_image_header(i));
	if (!mh) { puts("image not found"); return 2; }

	auto base = reinterpret_cast<uint8_t *>(const_cast<mach_header_64 *>(mh));
	const segment_command_64 *text = nullptr, *link = nullptr;
	const symtab_command *st = nullptr;
	auto lc = reinterpret_cast<const load_command *>(mh + 1);
	for (uint32_t i = 0; i < mh->ncmds; i++, lc = reinterpret_cast<const load_command *>(reinterpret_cast<const uint8_t *>(lc) + lc->cmdsize)) {
		auto seg = reinterpret_cast<const segment_command_64 *>(lc);
		if (lc->cmd == LC_SEGMENT_64 && !strcmp(seg->segname, SEG_TEXT)) text = seg;
		if (lc->cmd == LC_SEGMENT_64 && !strcmp(seg->segname, SEG_LINKEDIT)) link = seg;
		if (lc->cmd == LC_SYMTAB) st = reinterpret_cast<const symtab_command *>(lc);
	}
	if (!text || !link || !st) { puts("unexpected Mach-O layout"); return 2; }

	size_t whole = 0, paged = 0;
	for (size_t o = 0; (o = findVendorCheck(base, text->vmsize, o)) != text->vmsize; o += kCheckSize) whole++;
	for (size_t pg = 0; pg < text->vmsize; pg += kPage)
		for (size_t o = 0; (o = findVendorCheck(base + pg, kPage, o)) != kPage; o += kCheckSize) {
			paged++;
			if (!patch) continue;
			auto at = reinterpret_cast<vm_address_t>(base + pg);
			if (vm_protect(mach_task_self(), at, kPage, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) { puts("vm_protect failed"); return 2; }
			patchVendorCheck(base + pg + o);
			vm_protect(mach_task_self(), at, kPage, false, VM_PROT_READ | VM_PROT_EXECUTE);
		}
	printf("CPU checks: %zu, seen page by page: %zu\n", whole, paged);
	if (whole != paged) { puts("FAILED: a check is cut by a page border"); return 1; }
	if (!whole) puts("none found: the kext has patched them, or this Krisp needs another pattern and MKL ends the process now");

	auto linkedit = base + (link->vmaddr - text->vmaddr) - link->fileoff;
	auto syms = reinterpret_cast<const nlist_64 *>(linkedit + st->symoff);
	auto strs = reinterpret_cast<const char *>(linkedit + st->stroff);
	uint8_t *sgemm = nullptr;
	for (uint32_t i = 0; i < st->nsyms && !sgemm; i++)
		if ((syms[i].n_type & N_TYPE) == N_SECT && !strcmp(strs + syms[i].n_un.n_strx, "_cblas_sgemm"))
			sgemm = base + (syms[i].n_value - text->vmaddr);
	if (!sgemm) { puts("cblas_sgemm not found"); return 2; }

	const int N = 259;
	static float a[N * N], b[N * N], r[N * N];
	for (int i = 0; i < N * N; i++) { a[i] = 1 + (i % 17) * .25f; b[i] = 2 + (i % 13) * .5f; }
	reinterpret_cast<void (*)(int, int, int, int, int, int, float, const float *, int, const float *, int, float, float *, int)>(sgemm)(101, 111, 111, N, N, N, 1, a, N, b, N, 0, r, N);
	for (int i = 0; i < N; i++)
		for (int j = 0; j < N; j++) {
			double s = 0;
			for (int k = 0; k < N; k++) s += static_cast<double>(a[i * N + k]) * b[k * N + j];
			if (fabs(r[i * N + j] - s) > 1e-4 * s) { puts("FAILED: wrong result"); return 1; }
		}
	puts("OK: MKL computes correctly");
	return 0;
}
