#include "MendocinoPowerManagement.hpp"

#include <Headers/kern_api.hpp>
#include <Headers/kern_patcher.hpp>

static void pluginStart(void) {
	lilu.onPatcherLoadForce([](void *, KernelPatcher &patcher) {
		mpmResolveAndRegister(patcher);
	});
}

PluginConfiguration ADDPR(config) {
	xStringify(PRODUCT_NAME),
	parseModuleVersion(xStringify(MODULE_VERSION)),
	LiluAPI::AllowNormal,
	nullptr, 0,
	nullptr, 0,
	nullptr, 0,
	KernelVersion::Sequoia,
	// Local change (hackintosh-radeon-610m): Tahoe too. XNU's pmDispatch ABI (PM_DISPATCH_VERSION 102,
	// osfmk/i386/pmCPU.h) is identical in xnu-11417.140.69 and xnu-12377.121.6. With Sequoia..Sequoia
	// Lilu never started the plugin on Tahoe 26.7.3 (mendocino-pmctl: state=pending).
	KernelVersion::Tahoe,
	pluginStart
};

