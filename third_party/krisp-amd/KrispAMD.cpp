// SPDX-License-Identifier: GPL-2.0-only
// Part of the Radeon 610M macOS port by Roger Luft: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
// Lilu plugin: Discord's Krisp noise suppression on AMD CPUs. Its Intel MKL ends the process with
// "CPU 0 is not supported" when cpuid does not say GenuineIntel. The check is patched in memory, in the pages
// the kernel has just validated; the file on disk and its signature stay as they are.

#include <Headers/kern_api.hpp>
#include <Headers/kern_devinfo.hpp>
#include <Headers/kern_mach.hpp>
#include <Headers/plugin_start.hpp>
#include <sys/vnode.h>
#include "krisp_patch.hpp"

static mach_vm_address_t orgCsValidatePage;

// Not inlined: its 1 KB path buffer would sit on the stack of every page validation.
static __attribute__((noinline)) bool isKrisp(vnode_t vp) {
	static constexpr char name[] = "/discord_krisp.node";
	char path[PATH_MAX];
	int len = sizeof(path);  // on return it counts the terminating NUL, like sizeof(name)
	return vn_getpath(vp, path, &len) == 0 && len >= static_cast<int>(sizeof(name)) &&
	       !strcmp(path + len - sizeof(name), name);
}

static void wrapCsValidatePage(vnode_t vp, memory_object_t pager, memory_object_offset_t off, const void *data,
                               int *validated, int *tainted, int *nx) {
	FunctionCast(wrapCsValidatePage, orgCsValidatePage)(vp, pager, off, data, validated, tainted, nx);
	if (!vp || !data || !validated || !*validated || !tainted || *tainted)
		return;

	auto page = static_cast<uint8_t *>(const_cast<void *>(data));
	size_t o = findVendorCheck(page, PAGE_SIZE, 0);
	// The path is only looked up for a page that has the check: this runs for every code page of the system.
	if (o == PAGE_SIZE || !isKrisp(vp))
		return;

	if (MachInfo::setKernelWriting(true, KernelPatcher::kernelWriteLock) != KERN_SUCCESS) {
		SYSLOG("krispamd", "no write access, page 0x%llx not patched", off);
		return;
	}
	size_t n = 0;
	for (; o != PAGE_SIZE; o = findVendorCheck(page, PAGE_SIZE, o + kCheckSize), n++)
		patchVendorCheck(page + o);
	MachInfo::setKernelWriting(false, KernelPatcher::kernelWriteLock);
	SYSLOG("krispamd", "%lu CPU checks patched, page 0x%llx", n, off);
}

static void pluginStart() {
	lilu.onPatcherLoadForce([](void *, KernelPatcher &patcher) {
		if (BaseDeviceInfo::get().cpuVendor != CPUInfo::CpuVendor::AMD) {
			SYSLOG("krispamd", "not an AMD CPU, nothing to do");
			return;
		}
		// Long: other plugins (RembrandtGfx, AirportMtkBtPatcher) route the same function.
		KernelPatcher::RouteRequest req("_cs_validate_page", wrapCsValidatePage, orgCsValidatePage);
		if (patcher.routeMultipleLong(KernelPatcher::KernelID, &req, 1))
			SYSLOG("krispamd", "ready");
		else
			SYSLOG("krispamd", "failed to route cs_validate_page (err %d)", patcher.getError());
		patcher.clearError();
	});
}

static const char *bootargOff[] {"-krispamdoff"};
static const char *bootargDebug[] {"-krispamddbg"};
static const char *bootargBeta[] {"-krispamdbeta"};

PluginConfiguration ADDPR(config) {
	xStringify(PRODUCT_NAME),
	parseModuleVersion(xStringify(MODULE_VERSION)),
	LiluAPI::AllowNormal,
	bootargOff, arrsize(bootargOff),
	bootargDebug, arrsize(bootargDebug),
	bootargBeta, arrsize(bootargBeta),
	KernelVersion::Sequoia,
	KernelVersion::Tahoe,
	pluginStart
};
