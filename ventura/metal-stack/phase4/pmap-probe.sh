#!/bin/bash
# pmap-probe.sh -- read-only: does this macOS export pmap_find_phys / kernel_pmap to third-party kexts (kmutil libraries)?
T=$HOME/src/ventura-tests/pmapprobe; rm -rf "$T"; mkdir -p "$T/P.kext/Contents/MacOS"
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX13.3.sdk; K="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
cat > "$T/p.c" <<'C'
#include <mach/mach_types.h>
#include <mach/kmod.h>
extern unsigned int pmap_find_phys(void *pmap, unsigned long long va); extern void *kernel_pmap;
extern int get_preemption_level(void); extern void *IOSimpleLockAlloc(void);
kern_return_t _start(kmod_info_t *ki, void *d); kern_return_t _stop(kmod_info_t *ki, void *d);
KMOD_EXPLICIT_DECL(org.local.pmapprobe, "0.1", _start, _stop)
kern_return_t _start(kmod_info_t *ki, void *d) { return pmap_find_phys(kernel_pmap, 0) + get_preemption_level() + (IOSimpleLockAlloc() != 0); }
kern_return_t _stop(kmod_info_t *ki, void *d)  { return KERN_SUCCESS; }
C
xcrun clang -arch x86_64 -mmacosx-version-min=13.0 -mkernel -nostdinc -isysroot "$SDK" -I"$K" -DKERNEL -DKERNEL_PRIVATE -O0 -c "$T/p.c" -o "$T/p.o"
xcrun clang -arch x86_64 -mmacosx-version-min=13.0 -nostdlib -Xlinker -kext -lkmod -lcc_kext "$T/p.o" -o "$T/P.kext/Contents/MacOS/P" 2>/dev/null
cat > "$T/P.kext/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>P</string><key>CFBundleIdentifier</key><string>org.local.pmapprobe</string>
<key>CFBundlePackageType</key><string>KEXT</string><key>CFBundleVersion</key><string>0.1</string><key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>OSBundleLibraries</key><dict><key>com.apple.kpi.mach</key><string>8.0</string><key>com.apple.kpi.libkern</key><string>8.0</string>
<key>com.apple.kpi.unsupported</key><string>8.0</string><key>com.apple.kpi.iokit</key><string>8.0</string><key>com.apple.kpi.bsd</key><string>8.0</string></dict></dict></plist>
P
kmutil libraries -p "$T/P.kext" > "$T/k.txt" 2>&1
for s in _pmap_find_phys _kernel_pmap _get_preemption_level _IOSimpleLockAlloc; do printf '%-24s %s\n' "$s" "$(grep -E "^[[:space:]]+$s " "$T/k.txt" | sed -E 's/.*: (com\.[^ ]+).*/exported by \1/' | head -1)"; done
