// XgCompat13.kext 1.2.0 -- VENTURA. Two things the prebuilt XeGfx.kext 0.0.48 (built for and proven on macOS 15) needs
// on the macOS 13.7.8 kernel, supplied from outside so XeGfx's code stays the release binary:
//
// 1. PE_parse_boot_arg_str (since 1.0.0). XeGfx imports it; the 13 kernel has the function but exports it to no KPI a
//    third-party kext may link. Here: same behaviour for name=value tunables, read from the kern.bootargs sysctl.
//
// 2. Kernel mappings fully entered before use (new in 1.1.0; the stage-4 panic of 2026-11-29 13:02).
//    XeGfx's vmap() (shim/src/fbsd/xg_vm.c xg_vm_vmap_pa -> shim/src/xnu/xg_vm.cpp xg_vm_map_ranges) builds a physical
//    IOMemoryDescriptor from the pages' addresses (adjacent pages merged into one range) and maps it into the kernel
//    with createMappingInTask(). IOKit enters only the FIRST page of each physical segment into the page tables at
//    map time (IOMemoryDescriptor::populateDevicePager, one vm_fault per segment; same code in xnu-8796 and
//    xnu-11417); every other page is entered by a page fault on first touch. A descriptor with exactly one range is
//    a "contiguous" device pager and that one fault block-maps the whole range; one with all pages apart has every
//    page pre-faulted. The hole is the MIXED case: several ranges of which one is longer than a page. Its later
//    pages stay un-entered, and if their first touch happens under a spinlock, vm_fault() returns KERN_FAILURE
//    (preemption disabled) and the kernel panics. That is the panic: _ct_write wrote the first GuC CT message to
//    page 1 of the CT blob under lck_spin (panic line "PL: 1, VF: 5", CR2 = blob + 0x1000, error code 2).
//    Which pages end up adjacent depends on the order the kernel hands out single pages, which differs between 13
//    and 15; the bug is latent in XeGfx's shim on both.
//    Fix without rebuilding XeGfx: XeGfx's import of IOMemoryDescriptor::createMappingInTask is renamed (same
//    length, in the Mach-O string table; phase4/build-compat11.sh) to the wrapper below, which calls the real method
//    and then, for a kernel mapping of a multi-segment physical descriptor, touches every page once in thread context
//    (lock or $0 = a write access that changes nothing), so no page is left for a later fault.
//    1.1.0 DID NOT WORK (session 3, 2026-11-29 13:25, caught by the self-test: "1 0 1" before and after). Its touch
//    was __sync_fetch_and_or(page, 0); the compiler knows that changes nothing and emitted "lock orl $0,(%rsp)" (a
//    fence on the stack) instead -- the page was never accessed (phase5/why-touch-failed.sh shows the instruction).
//    1.2.0 touches with inline assembly ("lock orb $0,(%reg)", cannot be folded; the build greps the disassembly for
//    it), checks with pmap_find_phys afterwards, and if a page is still not entered falls back to
//    IOMemoryMap::wireRange (vm_map_wire enters every page) followed at once by the unwire (the entries stay, the
//    mapping can be unmapped normally). Splitting the ranges into single pages would NOT help: getPhysicalSegment
//    merges adjacent ranges again.
//    Off switch: sysctl debug.xgcompat13_prefault=0. Counters: debug.xgcompat13_stats. The first 48 multi-segment
//    mappings are logged (kprintf -> serial.log, IOLog -> dmesg) with address, length, segment layout and how many
//    pages the kernel had NOT entered (pmap_find_phys on kernel_pmap) before and after the touch.
//    Proof without a GPU: `sysctl debug.xgcompat13_selftest` builds a mixed case on purpose (3 adjacent pages + 1
//    + 5 adjacent, the three runs apart from each other), and reports which of the 9 pages are entered
//      kernel:   after the kernel's own createMappingInTask        (expected on 13: 1 0 0 1 1 0 0 0 0)
//      touch:    after the asm touch alone                          (expected 1 x 9)
//      wrapper:  after the wrapper XeGfx is bound to                (must be 1 x 9)
//    then writes a different word to every page through the wrapper's mapping and reads it back through the
//    pages' own kernel addresses (data 9/9), and finally -- only if pmap_find_phys reports all 9 entered -- writes
//    to every page again with an IOSimpleLock held (preemption disabled: the condition of the stage-4 panic).
//    `sysctl debug.xgcompat13_selftest_wire` tests the wireRange fallback on its own (run it in the window VM only).
#include <mach/mach_types.h>
#include <mach/kmod.h>
#include <sys/types.h>
#include <sys/sysctl.h>
#include <string.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <libkern/OSAtomic.h>
extern "C" {
typedef struct pmap *xgc_pmap_t;
extern xgc_pmap_t kernel_pmap;                              // com.apple.kpi.unsupported
extern ppnum_t pmap_find_phys(xgc_pmap_t pmap, addr64_t va);   // 0 = no translation entered for va
int sysctlbyname(const char *, void *, size_t *, void *, size_t);
void kprintf(const char *, ...);
kern_return_t _start(kmod_info_t *ki, void *d); kern_return_t _stop(kmod_info_t *ki, void *d);
static kern_return_t xgc_start(kmod_info_t *ki, void *d); static kern_return_t xgc_stop(kmod_info_t *ki, void *d);
KMOD_EXPLICIT_DECL(org.local.XgCompat13, "1.2.0", _start, _stop)
kern_return_t _start(kmod_info_t *ki, void *d) { return xgc_start(ki, d); }
kern_return_t _stop(kmod_info_t *ki, void *d)  { return xgc_stop(ki, d); }

// ---------------------------------------------------------------- 1. boot arguments
// returns 1 and the value as a string when the boot arguments contain  name=value ; 1 and "" for a bare  name ; else 0
__attribute__((visibility("default")))
int PE_parse_boot_arg_str(const char *arg_string, char *arg_ptr, int size)
{
    static char args[1024];              // boot arguments do not change after boot; filled once
    static volatile int have;
    if (!arg_string || !arg_ptr || size <= 0) return 0;
    if (!have) {
        char tmp[1024]; size_t n = sizeof(tmp) - 1;
        memset(tmp, 0, sizeof(tmp));
        if (sysctlbyname("kern.bootargs", tmp, &n, NULL, 0) != 0) return 0;
        tmp[sizeof(tmp) - 1] = 0;
        memcpy(args, tmp, sizeof(args)); have = 1;
    }
    const size_t alen = strlen(arg_string);
    const char *p = args;
    while (*p) {
        while (*p == ' ' || *p == '\t') p++;
        if (!*p) break;
        const char *tok = p;
        while (*p && *p != ' ' && *p != '\t') p++;
        const size_t tlen = (size_t)(p - tok);
        if (tlen >= alen && !strncmp(tok, arg_string, alen) && (tlen == alen || tok[alen] == '=')) {
            size_t vlen = tlen == alen ? 0 : tlen - alen - 1;
            if (vlen > (size_t)size - 1) vlen = (size_t)size - 1;
            if (vlen) memcpy(arg_ptr, tok + alen + 1, vlen);
            arg_ptr[vlen] = 0;
            return 1;
        }
    }
    return 0;
}

// ---------------------------------------------------------------- 2. kernel mappings entered completely
static int gPrefault = 1;                 // debug.xgcompat13_prefault
static volatile SInt32 gCalls, gKernel, gSingle, gMulti, gSkippedBMD, gLogged, gStillOut, gWired, gWireErr;
static volatile SInt64 gPages, gHoles;
static char gStats[256];
// One access with write intent to the byte at p that leaves it unchanged, atomically. Inline assembly on purpose: the
// 1.1.0 touch (__sync_fetch_and_or(p, 0)) was folded by the compiler into a fence on the stack and touched nothing.
static inline __attribute__((always_inline)) void xgc_touch_w(volatile UInt8 *p) { __asm__ __volatile__("lock; orb $0, (%0)" : : "r"(p) : "memory", "cc"); }
static inline __attribute__((always_inline)) void xgc_touch_r(volatile UInt8 *p) { UInt8 x; __asm__ __volatile__("movb (%1), %0" : "=q"(x) : "r"(p) : "memory"); (void)x; }
// enters every page of a kernel mapping: 1 = touch, 2 = wire + unwire, 3 = touch, then wire + unwire if a page is left
static unsigned xgc_not_entered(mach_vm_address_t va, mach_vm_size_t total);
static unsigned xgc_enter_all(IOMemoryMap *map, bool readonly, int mode)
{
    const mach_vm_address_t va = map->getAddress(); const mach_vm_size_t total = map->getLength();
    if (mode & 1) {
        for (mach_vm_size_t o = 0; o < total; o += PAGE_SIZE) {
            if (readonly) xgc_touch_r((volatile UInt8 *)(va + o)); else xgc_touch_w((volatile UInt8 *)(va + o));
            OSIncrementAtomic64(&gPages);
        }
    }
    unsigned left = xgc_not_entered(va, total);
    if ((mode & 2) && (left || mode == 2)) {
        IOReturn kr = map->wireRange(readonly ? kIODirectionIn : kIODirectionOutIn, 0, total);   // vm_map_wire: enters every page
        if (kr == kIOReturnSuccess) { OSIncrementAtomic(&gWired); map->wireRange(kIODirectionNone, 0, total); }   // unwire; the entries stay
        else { OSIncrementAtomic(&gWireErr); kprintf("XgCompat13: wireRange(%p, 0x%llx) failed 0x%x\n", (void *)va, (unsigned long long)total, kr); }
        left = xgc_not_entered(va, total);
    }
    return left;
}
// sysctl(8) asks for the length first and reads second: keep the length constant between the two calls
static void xgc_pad(char *b, size_t n) { size_t l = strlen(b); while (l < n - 1) b[l++] = ' '; b[n - 1] = 0; }
static unsigned xgc_not_entered(mach_vm_address_t va, mach_vm_size_t total)
{
    unsigned n = 0;
    for (mach_vm_size_t o = 0; o < total; o += PAGE_SIZE) if (pmap_find_phys(kernel_pmap, (addr64_t)(va + o)) == 0) n++;
    return n;
}

static int xgc_stats_sysctl SYSCTL_HANDLER_ARGS
{
    snprintf(gStats, sizeof(gStats), "v1.2.0 prefault=%d calls=%d kernel=%d single-seg=%d multi-seg=%d pages-touched=%lld not-entered-before=%lld not-entered-after=%d wired=%d wire-errors=%d bmd-skipped=%d",
        gPrefault, (int)gCalls, (int)gKernel, (int)gSingle, (int)gMulti, (long long)gPages, (long long)gHoles, (int)gStillOut, (int)gWired, (int)gWireErr, (int)gSkippedBMD);
    xgc_pad(gStats, sizeof(gStats));
    return sysctl_handle_string(oidp, gStats, sizeof(gStats), req);
}
SYSCTL_INT(_debug, OID_AUTO, xgcompat13_prefault, CTLFLAG_RW | CTLFLAG_LOCKED, &gPrefault, 0, "XgCompat13: 0 off, 1 touch, 2 wire+unwire, 3 touch then wire+unwire if needed (the wrapper uses 3 for any non-zero value)");
SYSCTL_PROC(_debug, OID_AUTO, xgcompat13_stats, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xgc_stats_sysctl, "A", "XgCompat13 counters");

// Bound in place of IOMemoryDescriptor::createMappingInTask(task*, unsigned long long, unsigned int, unsigned long long,
// unsigned long long) by XeGfx (the symbol name is patched to this one, same length). Same calling convention: the
// descriptor is the first argument.
IOMemoryMap *xgc13_createMappingInTask(IOMemoryDescriptor *md, task_t task, mach_vm_address_t at, IOOptionBits options,
    mach_vm_size_t offset, mach_vm_size_t length) __asm("__ZN18XgCompat13MemDescr19createMappingInTaskEP4taskyjyy");
__attribute__((visibility("default")))
IOMemoryMap *xgc13_createMappingInTask(IOMemoryDescriptor *md, task_t task, mach_vm_address_t at, IOOptionBits options,
    mach_vm_size_t offset, mach_vm_size_t length)
{
    IOMemoryMap *map = md->createMappingInTask(task, at, options, offset, length);
    OSIncrementAtomic(&gCalls);
    if (map == nullptr || task != kernel_task) return map;
    OSIncrementAtomic(&gKernel);
    // XeGfx's kva reservations are pageable IOBufferMemoryDescriptors: not physical descriptors, nothing to enter
    if (OSDynamicCast(IOBufferMemoryDescriptor, md) != nullptr) { OSIncrementAtomic(&gSkippedBMD); return map; }
    const mach_vm_size_t total = map->getLength();
    IOByteCount seg0 = 0;
    const addr64_t p0 = md->getPhysicalSegment(offset, &seg0, kIOMemoryMapperNone);
    if (p0 == 0 || seg0 >= total || total <= PAGE_SIZE) { OSIncrementAtomic(&gSingle); return map; }   // one segment: block-mapped by IOKit's own fault
    OSIncrementAtomic(&gMulti);
    const mach_vm_address_t va = map->getAddress();
    const unsigned holes = xgc_not_entered(va, total);
    OSAddAtomic64((SInt64)holes, &gHoles);
    if (OSIncrementAtomic(&gLogged) < 48) {
        // segment layout: lengths in pages of the first 12 segments
        char lay[96]; size_t n = 0; mach_vm_size_t o = 0; unsigned segs = 0; lay[0] = 0;
        while (o < total) {
            IOByteCount sl = 0;
            if (md->getPhysicalSegment(offset + o, &sl, kIOMemoryMapperNone) == 0 || sl == 0) break;
            if (segs < 12 && n < sizeof(lay) - 8) n += (size_t)snprintf(lay + n, sizeof(lay) - n, "%s%llu", segs ? "+" : "", (unsigned long long)((sl + PAGE_SIZE - 1) / PAGE_SIZE));
            segs++; o += sl;
        }
        kprintf("XgCompat13: kernel map %p len 0x%llx pa0 0x%llx: %u segment(s), pages %s%s, %u page(s) NOT entered by the kernel -> %s\n", (void *)va,
            (unsigned long long)total, (unsigned long long)p0, segs, lay, segs > 12 ? "+..." : "", holes, gPrefault ? "entering every page" : "LEFT AS IS (prefault off)");
        IOLog("XgCompat13: kernel map len 0x%llx: %u segment(s), pages %s%s, %u not entered -> %s\n", (unsigned long long)total, segs, lay, segs > 12 ? "+..." : "",
            holes, gPrefault ? "touching every page" : "left as is");
    }
    if (!gPrefault) return map;
    const unsigned left = xgc_enter_all(map, (options & kIOMapReadOnly) != 0, 3);
    if (left) { OSAddAtomic((SInt32)left, &gStillOut); kprintf("XgCompat13: kernel map %p: %u page(s) STILL not entered after touch and wire\n", (void *)va, left); }
    return map;
}

// ---------------------------------------------------------------- self-test (no GPU)
// Mixed case on purpose: runs of 3, 1 and 5 adjacent pages, the runs not adjacent to each other = 9 pages, 3 segments.
enum { XGC_NP = 9 };
static const unsigned kRun[3] = { 3, 1, 5 };
static char gSelf[640];
static void xgc_probe(IOMemoryMap *m, char *out)      // "1 0 0 1 ..." for the 9 pages
{
    for (int i = 0; i < XGC_NP; i++) { out[2 * i] = pmap_find_phys(kernel_pmap, (addr64_t)(m->getAddress() + (mach_vm_address_t)i * PAGE_SIZE)) ? '1' : '0'; out[2 * i + 1] = i < XGC_NP - 1 ? ' ' : 0; }
}
struct xgc_case { IOBufferMemoryDescriptor *run[3]; IOBufferMemoryDescriptor *spare[8]; addr64_t pa[3]; IOMemoryDescriptor *md; };
static void xgc_case_free(xgc_case *c)
{
    if (c->md) c->md->release();
    for (int i = 0; i < 3; i++) if (c->run[i]) c->run[i]->release();
    for (int i = 0; i < 8; i++) if (c->spare[i]) c->spare[i]->release();
}
static const char *xgc_case_make(xgc_case *c)
{
    memset(c, 0, sizeof(*c)); int ns = 0;
    for (int r = 0; r < 3; r++) {
        for (;;) {
            IOByteCount l = 0;
            IOBufferMemoryDescriptor *d = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(kernel_task, kIODirectionInOut | kIOMemoryPhysicallyContiguous | kIOMemoryMapperNone,
                (mach_vm_size_t)kRun[r] * PAGE_SIZE, ~0ULL);
            addr64_t p = d ? d->getPhysicalSegment(0, &l, kIOMemoryMapperNone) : 0;
            if (!d || !p || l < kRun[r] * PAGE_SIZE) { if (d) d->release(); return "allocation failed"; }
            bool adj = false;      // must not touch the end of the previous run nor sit right before any earlier run
            for (int k = 0; k < r; k++) if (p == c->pa[k] + (addr64_t)kRun[k] * PAGE_SIZE || p + (addr64_t)kRun[r] * PAGE_SIZE == c->pa[k]) adj = true;
            if (!adj) { c->run[r] = d; c->pa[r] = p; break; }
            if (ns >= 8) { d->release(); return "could not get runs that are apart"; }
            c->spare[ns++] = d;    // keep it allocated so the next try gets other pages
        }
    }
    IOAddressRange rg[3] = { { c->pa[0], (mach_vm_size_t)kRun[0] * PAGE_SIZE }, { c->pa[1], (mach_vm_size_t)kRun[1] * PAGE_SIZE }, { c->pa[2], (mach_vm_size_t)kRun[2] * PAGE_SIZE } };
    c->md = IOMemoryDescriptor::withAddressRanges(rg, 3, kIODirectionInOut | kIOMemoryTypePhysical64 | kIOMemoryMapperNone, nullptr);
    return c->md ? nullptr : "no descriptor";
}
static int xgc_selftest_sysctl SYSCTL_HANDLER_ARGS
{
    if (req->oldptr == USER_ADDR_NULL) { xgc_pad(gSelf, sizeof(gSelf)); return sysctl_handle_string(oidp, gSelf, sizeof(gSelf), req); }   // length probe: no test run
    xgc_case c; IOMemoryMap *m1 = nullptr, *m2 = nullptr, *m3 = nullptr;
    char rk[2 * XGC_NP + 2] = "-", rt[2 * XGC_NP + 2] = "-", rw[2 * XGC_NP + 2] = "-"; const char *lockres = "skipped";
    int data = 0; unsigned left = XGC_NP; const mach_vm_size_t len = (mach_vm_size_t)XGC_NP * PAGE_SIZE;
    const char *why = xgc_case_make(&c);
    if (!why) {
        // exactly what XeGfx's xg_vm_map_ranges does, with the kernel's own method: which pages does IOKit enter?
        m1 = c.md->createMappingInTask(kernel_task, 0, kIOMapAnywhere | kIOMapCopybackCache, 0, len);
        if (!m1) why = "plain mapping failed"; else xgc_probe(m1, rk);
    }
    if (!why) {      // the asm touch alone, on a fresh mapping
        m2 = c.md->createMappingInTask(kernel_task, 0, kIOMapAnywhere | kIOMapCopybackCache, 0, len);
        if (!m2) why = "second mapping failed"; else { xgc_enter_all(m2, false, 1); xgc_probe(m2, rt); }
    }
    if (!why) {      // the wrapper XeGfx is bound to, on a fresh mapping
        m3 = xgc13_createMappingInTask(c.md, kernel_task, 0, kIOMapAnywhere | kIOMapCopybackCache, 0, len);
        if (!m3) why = "wrapped mapping failed";
        else {
            xgc_probe(m3, rw); left = xgc_not_entered(m3->getAddress(), len);
            // a different word into every page through the mapping, read back through the pages' own kernel addresses
            volatile UInt32 *w = (volatile UInt32 *)m3->getAddress(); int pg = 0;
            for (int i = 0; i < XGC_NP; i++) w[(size_t)i * PAGE_SIZE / 4 + 3] = 0x58670100u + (UInt32)i;
            for (int r = 0; r < 3; r++) { UInt32 *k = (UInt32 *)c.run[r]->getBytesNoCopy(); for (unsigned j = 0; j < kRun[r]; j++, pg++) if (k[(size_t)j * PAGE_SIZE / 4 + 3] == 0x58670100u + (UInt32)pg) data++; }
            // the condition of the stage-4 panic: a write to every page with preemption disabled. Only when every page
            // is reported entered (otherwise this is exactly the panic, and the line above already says so).
            if (left == 0) {
                IOSimpleLock *lk = IOSimpleLockAlloc();
                if (lk) {
                    IOSimpleLockLock(lk);
                    for (int i = 0; i < XGC_NP; i++) w[(size_t)i * PAGE_SIZE / 4 + 5] = 0x58670200u + (UInt32)i;
                    IOSimpleLockUnlock(lk); IOSimpleLockFree(lk); lockres = "9 pages written with preemption disabled";
                } else lockres = "no lock";
            } else lockres = "NOT DONE (pages not entered)";
        }
    }
    const bool pass = !why && left == 0 && data == XGC_NP;
    snprintf(gSelf, sizeof(gSelf), "v1.2.0 %s | 3+1+5 pages (pa 0x%llx 0x%llx 0x%llx) | kernel: %s | touch: %s | wrapper(prefault=%d): %s | data %d/%d | under lock: %s",
        why ? why : (pass ? "PASS" : "FAIL"), (unsigned long long)c.pa[0], (unsigned long long)c.pa[1], (unsigned long long)c.pa[2], rk, rt, gPrefault, rw, data, (int)XGC_NP, lockres);
    kprintf("XgCompat13 selftest: %s\n", gSelf); IOLog("XgCompat13 selftest: %s\n", gSelf);
    xgc_pad(gSelf, sizeof(gSelf));
    if (m3) m3->release(); if (m2) m2->release(); if (m1) m1->release();
    xgc_case_free(&c);
    return sysctl_handle_string(oidp, gSelf, sizeof(gSelf), req);
}
SYSCTL_PROC(_debug, OID_AUTO, xgcompat13_selftest, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xgc_selftest_sysctl, "A", "XgCompat13: which pages of a mixed kernel mapping are entered (kernel / touch / wrapper), data and under-lock write");

// the wireRange fallback on its own (the wrapper only uses it when the touch leaves a page out). Window VM only.
static char gSelfW[320];
static int xgc_selftest_wire_sysctl SYSCTL_HANDLER_ARGS
{
    if (req->oldptr == USER_ADDR_NULL) { xgc_pad(gSelfW, sizeof(gSelfW)); return sysctl_handle_string(oidp, gSelfW, sizeof(gSelfW), req); }
    xgc_case c; IOMemoryMap *m = nullptr; char rk[2 * XGC_NP + 2] = "-", rw[2 * XGC_NP + 2] = "-"; unsigned left = XGC_NP;
    const char *why = xgc_case_make(&c);
    if (!why) {
        m = c.md->createMappingInTask(kernel_task, 0, kIOMapAnywhere | kIOMapCopybackCache, 0, (mach_vm_size_t)XGC_NP * PAGE_SIZE);
        if (!m) why = "mapping failed";
        else { xgc_probe(m, rk); kprintf("XgCompat13 selftest_wire: before %s, wiring\n", rk); left = xgc_enter_all(m, false, 2); xgc_probe(m, rw); }
    }
    snprintf(gSelfW, sizeof(gSelfW), "v1.2.0 %s | 3+1+5 pages | kernel: %s | after wireRange + unwire: %s | wired=%d wire-errors=%d",
        why ? why : (left == 0 ? "PASS" : "FAIL"), rk, rw, (int)gWired, (int)gWireErr);
    kprintf("XgCompat13 selftest_wire: %s\n", gSelfW); xgc_pad(gSelfW, sizeof(gSelfW));
    if (m) m->release();
    xgc_case_free(&c);
    return sysctl_handle_string(oidp, gSelfW, sizeof(gSelfW), req);
}
SYSCTL_PROC(_debug, OID_AUTO, xgcompat13_selftest_wire, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, nullptr, 0, xgc_selftest_wire_sysctl, "A", "XgCompat13: the wireRange fallback alone");

static kern_return_t xgc_start(kmod_info_t *ki, void *d)
{
    sysctl_register_oid(&sysctl__debug_xgcompat13_prefault);
    sysctl_register_oid(&sysctl__debug_xgcompat13_stats);
    sysctl_register_oid(&sysctl__debug_xgcompat13_selftest);
    sysctl_register_oid(&sysctl__debug_xgcompat13_selftest_wire);
    kprintf("XgCompat13 1.2.0: PE_parse_boot_arg_str + complete kernel mappings for XeGfx (debug.xgcompat13_prefault=%d)\n", gPrefault);
    return KERN_SUCCESS;
}
static kern_return_t xgc_stop(kmod_info_t *ki, void *d)
{
    sysctl_unregister_oid(&sysctl__debug_xgcompat13_prefault);
    sysctl_unregister_oid(&sysctl__debug_xgcompat13_stats);
    sysctl_unregister_oid(&sysctl__debug_xgcompat13_selftest);
    sysctl_unregister_oid(&sysctl__debug_xgcompat13_selftest_wire);
    return KERN_SUCCESS;
}
}
