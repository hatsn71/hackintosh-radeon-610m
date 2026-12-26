// One TSC sync for the Ryzen 5 7520U, in place of AmdTscSync. Zen 2 has no TSC_ADJUST and the firmware leaves the cores'
// TSCs apart ("time went backwards" with 8 CPUs). AmdTscSync 2.0 rendezvoused every CPU with interrupts off every 5 s, for
// as long as the machine ran, and set each TSC to a value read before the rendezvous (backwards by its latency); two boots
// panicked about 7 s in with a CPU that did not answer a TLB shootdown while it ran (2026-12-19, 2026-12-20).
//
// Here: once all logical CPUs are up, and again after each wake, one rendezvous with interrupts off. Each CPU reads its
// TSC and all meet; only when they are more than kTscSkewLimit apart does each write the largest value read plus a margin,
// so no TSC goes backwards. A second round then measures what is left. `-rmbnotscsync` turns it off.
//
// 0.4.5: the same thread reads, on every CPU and only reading, the MSRs that say which C-state the C2 port read (0x414)
// enters, and publishes them as MendocinoCStates. On Zen 2 an I/O read of CStateBaseAddr + n (MSR C001_0073) runs C-state
// action n, which enters CC6 when CStateCfg (MSR C001_0296) has CCRn_CC6EN (bits 6, 14, 22); PmgtMisc (MSR C001_0292)
// bit 32 lets the package go to PC6 (the bits ZenStates reads). Read with mp_cpus_call, as the CPPC client does.
//
// 0.4.7: after S3 the firmware hands CPU 0 back with a TSC just below 2^64 (-0.41 to -0.52 s in 22 of 22 panic reports)
// and the other CPUs ~0.87 s ahead. XNU's locks compare start + timeout with the TSC as unsigned numbers: in the last
// 0.12 s before the wrap a lock CPU 0 has to wait for times out at once and panics ("RWLock"/"Ticket spinlock timeout
// after ~50000 ticks", 0.33 to 0.37 s after 4 wakes). HasPoweredOn is too late for that, so CPU 0's TSC is set to 0 in
// rtc_nanotime_init: XNU calls it only in acpi_sleep_kernel, at the wake, with interrupts off, the other CPUs still
// down, and just before it takes the TSC as its new time base.

#include "MendocinoPowerManagement.hpp"

#include <Headers/kern_api.hpp>
#include <Headers/kern_patcher.hpp>
#include <IOKit/IOLib.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/RootDomain.h>
#include <kern/thread.h>

using MpmRendezvousNoIntrs = void (*)(void (*)(void *), void *);
using MpmMsrWrite = int (*)(uint32_t, uint64_t);
using MpmSysctlByName = int (*)(const char *, void *, size_t *, void *, size_t);
using MpmSleepWakeInterest = IONotifier *(*)(IOServiceInterestHandler, void *, void *);
using MpmMsrRead = int (*)(uint32_t, uint32_t *, uint32_t *);
using MpmCpusCall = uint32_t (*)(uint64_t, int, void (*)(void *), void *);

static constexpr const char *kTscOffArgument = "-rmbnotscsync";
static constexpr uint32_t kTscMsr = 0x10U;
static constexpr uint64_t kTscSkewLimit = 20000ULL;       // cycles, ~7 us at 2.8 GHz: above the rendezvous' own spread
static constexpr uint64_t kTscMargin = 60000ULL;          // covers the meeting between the last read and the writes
static constexpr uint64_t kTscMeetLimit = 28000000ULL;    // ~10 ms: a CPU stops waiting and writes nothing

static MpmRendezvousNoIntrs gRendezvous;
static MpmMsrWrite gMsrWrite;
static MpmSysctlByName gSysctl;
static MpmSleepWakeInterest gSleepWakeInterest;
static IONotifier *gTscNotifier;
static IOService *gTscService;  // the kext's own service, for the ioreg property (the boot's msgbuf lines are lost)
static char gTscBoot[160], gTscWake[200];
static mach_vm_address_t gRtcNanotimeInit;  // XNU's own
static int64_t gTscWakeRaw;                 // CPU 0's TSC as the firmware left it at the last wake
static int gTscWakeError = -1;              // -1 not needed, 0 set to 0, else the write failed
static MpmMsrRead gMsrRead;
static MpmCpusCall gCpusCall;
static char gCStates[256];

static constexpr uint32_t kCStateBaseMsr = 0xC0010073U, kPmgtMiscMsr = 0xC0010292U, kCStatePolicyMsr = 0xC0010294U,
                          kCStateCfgMsr = 0xC0010296U;
static constexpr uint32_t kCStateMsrs[] = {kCStateBaseMsr, kCStateCfgMsr, kPmgtMiscMsr, kCStatePolicyMsr};
struct CStateRead {
	volatile uint32_t cpus, faults, differ;
	uint64_t first[4];
};

static void cstateAction(void *arg) {  // SYNC: one CPU after the other
	auto *c = static_cast<CStateRead *>(arg);
	uint64_t v[4] {};
	for (int i = 0; i < 4; i++) {
		uint32_t lo = 0, hi = 0;
		if (gMsrRead(kCStateMsrs[i], &lo, &hi) != 0)
			c->faults++;
		v[i] = (static_cast<uint64_t>(hi) << 32) | lo;
	}
	if (c->cpus++ == 0)
		bcopy(v, c->first, sizeof(v));
	else if (bcmp(v, c->first, sizeof(v)) != 0)
		c->differ++;
}

static void cstateRead(void) {
	if (!gMsrRead || !gCpusCall) {
		snprintf(gCStates, sizeof(gCStates), "not read (symbols: rdmsr_carefully %d, mp_cpus_call %d)", !!gMsrRead, !!gCpusCall);
		return;
	}
	CStateRead c {};
	const uint32_t n = gCpusCall(~0ULL, 0, cstateAction, &c);
	const uint64_t base = c.first[0] & 0xffffU, cfg = c.first[1], misc = c.first[2];
	const int cc6[3] = {static_cast<int>((cfg >> 6) & 1), static_cast<int>((cfg >> 14) & 1), static_cast<int>((cfg >> 22) & 1)};
	const int port414 = base && base <= 0x414 && 0x414 - base < 3 ? static_cast<int>(0x414 - base) : -1;
	snprintf(gCStates, sizeof(gCStates),
	    "C2 port 0x414 = action %d -> %s; CStateBase 0x%llx, CStateCfg 0x%llx (CC6 on actions 0/1/2: %d%d%d), PmgtMisc 0x%llx (PC6 %s), "
	    "CStatePolicy 0x%llx; %u CPUs read (%u faults, %u differ)",
	    port414, port414 < 0 ? "not a C-state port" : cc6[port414] ? "CC6" : "CC1 only", base, cfg, cc6[0], cc6[1], cc6[2], misc,
	    (misc >> 32) & 1 ? "allowed" : "off", c.first[3], n, c.faults, c.differ);
	MPM_TRACE("cstates: %s", gCStates);
}

struct TscRound {
	uint32_t cpus;
	bool write;
	volatile uint32_t arrived;
	volatile uint64_t min, max;
	volatile uint32_t written, failed, gaveUp;
};

static inline uint64_t tscNow(void) {
	uint32_t lo = 0, hi = 0;
	__asm__ volatile("lfence; rdtsc; lfence" : "=a"(lo), "=d"(hi) : : "memory");
	return (static_cast<uint64_t>(hi) << 32) | lo;
}

static void tscAction(void *arg) {
	auto *r = static_cast<TscRound *>(arg);
	const uint64_t t = tscNow();
	uint64_t seen = __atomic_load_n(&r->min, __ATOMIC_RELAXED);
	while (t < seen && !__atomic_compare_exchange_n(&r->min, &seen, t, true, __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {}
	seen = __atomic_load_n(&r->max, __ATOMIC_RELAXED);
	while (t > seen && !__atomic_compare_exchange_n(&r->max, &seen, t, true, __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {}
	__atomic_fetch_add(&r->arrived, 1U, __ATOMIC_ACQ_REL);
	while (__atomic_load_n(&r->arrived, __ATOMIC_ACQUIRE) < r->cpus) {
		if (tscNow() - t > kTscMeetLimit) {
			__atomic_fetch_add(&r->gaveUp, 1U, __ATOMIC_RELAXED);
			return;
		}
		__asm__ volatile("pause");
	}
	const uint64_t lo = __atomic_load_n(&r->min, __ATOMIC_ACQUIRE), hi = __atomic_load_n(&r->max, __ATOMIC_ACQUIRE);
	if (!r->write || hi - lo < kTscSkewLimit)
		return;
	if (gMsrWrite(kTscMsr, hi + kTscMargin) == 0)
		__atomic_fetch_add(&r->written, 1U, __ATOMIC_RELAXED);
	else
		__atomic_fetch_add(&r->failed, 1U, __ATOMIC_RELAXED);
}

static void wrapRtcNanotimeInit(uint64_t base) {
	const int64_t t = static_cast<int64_t>(tscNow());
	gTscWakeRaw = t;
	gTscWakeError = t < 0 ? gMsrWrite(kTscMsr, 0) : -1;
	FunctionCast(wrapRtcNanotimeInit, gRtcNanotimeInit)(base);
}

static int sysctlInt(const char *name) {
	int v = 0;
	size_t len = sizeof(v);
	return gSysctl(name, &v, &len, nullptr, 0) == 0 && len == sizeof(v) ? v : -1;
}

static void tscSync(const char *why) {
	const int cpus = sysctlInt("hw.activecpu");
	if (cpus < 2) {
		MPM_TRACE("tsc: %s: %d active CPUs, nothing to sync", why, cpus);
		return;
	}
	TscRound r {};
	r.cpus = static_cast<uint32_t>(cpus), r.write = true, r.min = ~0ULL;
	gRendezvous(tscAction, &r);
	TscRound v {};
	v.cpus = r.cpus, v.min = ~0ULL;
	if (r.written || r.failed)
		gRendezvous(tscAction, &v);
	const bool boot = why[0] == 'b';
	char *out = boot ? gTscBoot : gTscWake;
	const size_t size = boot ? sizeof(gTscBoot) : sizeof(gTscWake);
	const int n = snprintf(out, size, "%d CPUs %llu cycles apart -> %s (%u written, %u failed, %u gave up)%s%llu", cpus, r.max - r.min,
	    r.written || r.failed ? "synced" : "left alone", r.written, r.failed, r.gaveUp,
	    r.written || r.failed ? "; now cycles apart " : "", r.written || r.failed ? v.max - v.min : 0ULL);
	if (!boot && gRtcNanotimeInit && n > 0 && static_cast<size_t>(n) < size)
		snprintf(out + n, size - n, "; CPU 0 woke at %lld%s", gTscWakeRaw,
		    gTscWakeError < 0 ? "" : gTscWakeError ? ", NOT set to 0" : ", set to 0");
	MPM_TRACE("tsc: %s: %s", why, out);
	if (gTscService)
		gTscService->setProperty(boot ? "MendocinoTscSyncBoot" : "MendocinoTscSyncWake", out);
}

static IOReturn tscPower(void *, void *, UInt32 type, IOService *, void *, vm_size_t) {
	if (type == kIOMessageSystemHasPoweredOn) {
		mpmCppcSystemWoke();
		tscSync("wake");
	}
	return kIOReturnSuccess;  // the notification's returnValue stays 0: acknowledged at once, no time asked
}

static void tscThread(void *, wait_result_t) {
	int active = -1, max = -1;
	for (int i = 0; i < 1200; i++) {  // all CPUs are up a few seconds into the boot; 2 min at most
		active = sysctlInt("hw.activecpu"), max = sysctlInt("hw.logicalcpu_max");
		if (active > 0 && active == max)
			break;
		IOSleep(100);
	}
	if (active > 0 && active == max)
		tscSync("boot");
	if (active > 0 && active == max)
		cstateRead();
	else
		snprintf(gTscBoot, sizeof(gTscBoot), "only %d of %d CPUs up after 2 min, not synced", active, max);
	for (int i = 0; i < 600 && !IOService::getPMRootDomain(); i++)
		IOSleep(100);
	if (IOService::getPMRootDomain())
		gTscNotifier = gSleepWakeInterest(tscPower, nullptr, nullptr);
	MPM_TRACE("tsc: sync after wake %s", gTscNotifier ? "registered" : "NOT registered (no root domain)");
	gTscService = IOService::waitForMatchingService(IOService::serviceMatching("MendocinoPowerManagement"), 60ULL * NSEC_PER_SEC);
	if (gTscService) {  // kept (retained) for the wake results
		gTscService->setProperty("MendocinoTscSyncBoot", gTscBoot[0] ? gTscBoot : "not run");
		gTscService->setProperty("MendocinoTscSyncWake", gTscNotifier ? "registered, no wake yet" : "NOT registered (no root domain)");
		gTscService->setProperty("MendocinoCStates", gCStates[0] ? gCStates : "not read (CPUs not all up)");
	}
	thread_terminate(current_thread());
}

void mpmTscInitialize(KernelPatcher &patcher) {
	static bool once;
	if (once)
		return;
	once = true;
	if (checkKernelArgument(kTscOffArgument)) {
		MPM_TRACE("tsc: %s: no TSC sync", kTscOffArgument);
		return;
	}
	gRendezvous = reinterpret_cast<MpmRendezvousNoIntrs>(patcher.solveSymbol(KernelPatcher::KernelID, "_mp_rendezvous_no_intrs"));
	gMsrWrite = reinterpret_cast<MpmMsrWrite>(patcher.solveSymbol(KernelPatcher::KernelID, "_wrmsr_carefully"));
	gSysctl = reinterpret_cast<MpmSysctlByName>(patcher.solveSymbol(KernelPatcher::KernelID, "_sysctlbyname"));
	gSleepWakeInterest = reinterpret_cast<MpmSleepWakeInterest>(patcher.solveSymbol(KernelPatcher::KernelID, "_registerSleepWakeInterest"));
	gMsrRead = reinterpret_cast<MpmMsrRead>(patcher.solveSymbol(KernelPatcher::KernelID, "_rdmsr_carefully"));
	gCpusCall = reinterpret_cast<MpmCpusCall>(patcher.solveSymbol(KernelPatcher::KernelID, "_mp_cpus_call"));
	patcher.clearError();
	if (!gRendezvous || !gMsrWrite || !gSysctl || !gSleepWakeInterest) {
		MPM_TRACE("tsc: symbols missing (rendezvous %d, msr %d, sysctl %d, sleep/wake %d): no TSC sync", !!gRendezvous, !!gMsrWrite,
		    !!gSysctl, !!gSleepWakeInterest);
		return;
	}
	KernelPatcher::RouteRequest wake("_rtc_nanotime_init", wrapRtcNanotimeInit, gRtcNanotimeInit);
	if (!patcher.routeMultipleShort(KernelPatcher::KernelID, &wake, 1))
		MPM_TRACE("tsc: rtc_nanotime_init not routed: CPU 0's TSC stays negative for ~0.4 s after a wake");
	patcher.clearError();
	thread_t thread = nullptr;
	if (kernel_thread_start(tscThread, nullptr, &thread) == KERN_SUCCESS)
		thread_deallocate(thread);
	else
		MPM_TRACE("tsc: thread not started: no TSC sync");
}
