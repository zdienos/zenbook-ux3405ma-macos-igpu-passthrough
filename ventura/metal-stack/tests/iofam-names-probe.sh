#!/bin/bash
# iofam-names-probe.sh -- VENTURA, read-only. XeGfxAccel built for 13 has seven undefined IOAcceleratorFamily2 symbols
# that `kmutil libraries` does not find on macOS 13.7.8 (IOAcceleratorFamily2 475.40.6): the methods whose parameters the
# headers type as eLockType / eIOAccelSurfaceShapeBits / eDoSwap / IOAccelStereoMode, which iofam_types.h typedefs to
# unsigned int (the Sequoia names; upstream says Tahoe "retyped" them to enums). This probe asks whether Ventura
# exports them under the ENUM-typed names: a throw-away kext that only references the candidate names, given to
# `kmutil libraries -p` (which lists the symbols it can resolve). Nothing is loaded or installed.
. "$(dirname "$0")/../common.sh"
T=$SRC/ventura-tests/nameprobe; rm -rf "$T"; mkdir -p "$T/P.kext/Contents/MacOS"
K="$SDKROOT/System/Library/Frameworks/Kernel.framework/Headers"
cat > "$T/probe.cpp" <<'EOF'
#include <mach/mach_types.h>
#include <mach/kmod.h>
extern "C" kern_return_t _start(kmod_info_t *ki, void *d); extern "C" kern_return_t _stop(kmod_info_t *ki, void *d);
extern "C" { KMOD_EXPLICIT_DECL(org.local.iofamprobe, "0.1", _start, _stop) }
extern "C" kern_return_t _start(kmod_info_t *ki, void *d) { return KERN_SUCCESS; }
extern "C" kern_return_t _stop(kmod_info_t *ki, void *d)  { return KERN_SUCCESS; }
enum eLockType : unsigned int { kL0 }; enum eIOAccelSurfaceShapeBits : unsigned int { kS0 };
enum eDoSwap : unsigned int { kD0 }; enum IOAccelStereoMode : unsigned int { kM0 };
class IOAccelSurfaceInformation; class IOAccelDeviceRegion;
struct IOAccelSurface {
  void surface_lock_options(eLockType, unsigned int, IOAccelSurfaceInformation*, unsigned long long);
  void surface_lock_options(unsigned int, unsigned int, IOAccelSurfaceInformation*, unsigned long long);
  void surface_unlock_options(eLockType, unsigned int);
  void surface_unlock_options(unsigned int, unsigned int);
  void set_shape(eIOAccelSurfaceShapeBits, unsigned int, IOAccelDeviceRegion*, unsigned long long);
  void set_shape(unsigned int, unsigned int, IOAccelDeviceRegion*, unsigned long long);
  void set_shape_backing_length_ext(eIOAccelSurfaceShapeBits, unsigned int, unsigned long long, unsigned int, unsigned long long, IOAccelDeviceRegion*, unsigned long long);
  void set_shape_backing_length_ext(unsigned int, unsigned int, unsigned long long, unsigned int, unsigned long long, IOAccelDeviceRegion*, unsigned long long);
  void update_shape();                       // control: known to resolve on 13
};
struct IOAccelGLContext2 { void processSwap(eDoSwap); void processSwap(unsigned int); };
struct IOAccelLegacyDisplayPipe { void setStereo(IOAccelStereoMode); void setStereo(unsigned int); };
struct IOAccelLegacyDisplayMachine { void setStereo(unsigned int, IOAccelStereoMode); void setStereo(unsigned int, unsigned int); };
void probe(IOAccelSurface *s, IOAccelGLContext2 *g, IOAccelLegacyDisplayPipe *p, IOAccelLegacyDisplayMachine *m) {
  s->surface_lock_options(kL0, 0u, nullptr, 0ull); s->surface_lock_options(0u, 0u, nullptr, 0ull);
  s->surface_unlock_options(kL0, 0u); s->surface_unlock_options(0u, 0u);
  s->set_shape(kS0, 0u, nullptr, 0ull); s->set_shape(0u, 0u, nullptr, 0ull);
  s->set_shape_backing_length_ext(kS0, 0u, 0ull, 0u, 0ull, nullptr, 0ull); s->set_shape_backing_length_ext(0u, 0u, 0ull, 0u, 0ull, nullptr, 0ull);
  s->update_shape();
  g->processSwap(kD0); g->processSwap(0u);
  p->setStereo(kM0); p->setStereo(0u);
  m->setStereo(0u, kM0); m->setStereo(0u, 0u);
}
EOF
xcrun clang++ -mmacosx-version-min=$MIN -arch x86_64 -fapple-kext -mkernel -nostdinc -I"$K" -DKERNEL -DKERNEL_PRIVATE -DAPPLE -DNeXT \
  -std=c++17 -fno-rtti -fno-exceptions -fno-builtin -fno-common -O0 -c "$T/probe.cpp" -o "$T/probe.o"
xcrun clang++ -mmacosx-version-min=$MIN -arch x86_64 -fapple-kext -nostdlib -Xlinker -kext -lkmodc++ -lkmod -lcc_kext "$T/probe.o" \
  -o "$T/P.kext/Contents/MacOS/P" 2> "$T/ld.err"
sed -e 's/org.watchthelight.XeGfxAccel/org.local.iofamprobe/g' -e 's/>XeGfxAccel</>P</g' "$WTL/kexts/XeGfxAccel/accel/xe/Info.plist" > "$T/P.kext/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Delete :IOKitPersonalities' "$T/P.kext/Contents/Info.plist" 2>/dev/null
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' -c 'Print :CFBundleExecutable' "$T/P.kext/Contents/Info.plist"
kmutil libraries -p "$T/P.kext" > "$T/kmutil.txt" 2>&1; echo "kmutil libraries exit code: $?"
grep -E ' in /| in multiple:' "$T/kmutil.txt" | sed -E 's/^[[:space:]]+//' | cut -d' ' -f1 | sort -u > "$T/resolved.txt"
for s in $(nm -u "$T/P.kext/Contents/MacOS/P" | grep IOAccel | sort -u); do
  if grep -qx -- "$s" "$T/resolved.txt"; then r="EXPORTED on this macOS"; else r="not found"; fi
  printf '%-22s %s\n' "$r" "$(echo "$s" | c++filt)"
done
