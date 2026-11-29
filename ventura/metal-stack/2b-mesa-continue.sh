#!/bin/bash
# 2b-mesa-continue.sh -- VENTURA helper: continues the Mesa target build of 2-userland.sh in place (same environment,
# no reconfigure, no re-patch), keeps going past failures (-k 0) so that every compile error for the macOS 13 SDK shows
# up in one run, then installs and checks when the build is complete.
#   bash ~/metal-stack/2b-mesa-continue.sh
. "$(dirname "$0")/common.sh"
mesa_continue() {
  export MACOSX_DEPLOYMENT_TARGET=$MIN PATH=$X/host/bin:$PATH PKG_CONFIG_LIBDIR=$X/prefix/lib/pkgconfig:$X/sdk-pc
  unset PKG_CONFIG_PATH
  ninja -C "$X/mesa/build" -j "$JOBS" -k 0
  meson install -C "$X/mesa/build"
}
check() {
  local f
  for f in libvulkan_intel.dylib libdrm.2.dylib; do
    ls -l "$X/prefix/lib/$f"; otool -l "$X/prefix/lib/$f" | grep -A4 LC_BUILD_VERSION | grep -E 'minos|sdk'; otool -L "$X/prefix/lib/$f"
  done
  nm -gU "$X/prefix/lib/libvulkan_intel.dylib" | { grep -c vk_icd || true; } | xargs echo "vk_icd exports:"
  nm -gU "$X/prefix/lib/libdrm.2.dylib" | { grep -i -c nmx || true; } | xargs echo "libdrm NMX (XeGfx patch) exports:"
}
step build-mesa-continue mesa_continue
step check-userland check
cat "$LOGS/check-userland.log"
