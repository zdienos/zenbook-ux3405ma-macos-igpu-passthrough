#!/bin/bash
# 6-samwu-patches.sh -- VENTURA: samwu07's patches on top of the stock builds, for the macOS 13 target. Combines the
# build halves of the original 10-mesa-hostptr.sh and 9-wsmark-plugin.sh (their collect halves need 5-collect.sh's
# out/ folder with kexts, which this run does not build):
#   Mesa:   xemesa/hostptr-mesa.patch, incremental rebuild of libvulkan_intel.dylib -> ~/src/xe-userland/prefix/lib
#           (the stock one is kept as libvulkan_intel.dylib.stock)
#   plugin: xeflip/wtl-worktree.patch, then the seven xeflip/*-plugin.patch files, on a copy of the plugin source as it is in ~/src/WTLIntelGfx
#           (wtl-ventura.patch included) -> ~/src/XeGfx-build/wsmark/plugin/NVMTLDriver, then
#           ~/src/XeGfx-build/plugin/NVMTLDriver.bundle gets it (the stock binary is kept as NVMTLDriver.stock)
#   bash ~/metal-stack/6-samwu-patches.sh
. "$(dirname "$0")/common.sh"
MS="$X/mesa"; P="$SRC/NVMTL-wsmark"; B="$OUTROOT/wsmark"
PP=(wsmark-plugin hostsync-plugin renderfix-plugin framelog-plugin barrier-region-plugin surfpin-plugin hostalias-plugin)

mesa_prepare() {
  if grep -q host_ptr_stub "$MS/src/intel/vulkan/anv_private.h"; then echo "patch already in the tree"
  else (cd "$MS" && patch -p1 -N < "$HERE/xemesa/hostptr-mesa.patch"); fi
  [ "$(grep -c anv_execbuf_use_host_ptr_stubs "$MS/src/intel/vulkan/i915/anv_batch_chain.c")" = 3 ]
}
mesa_build() {
  export MACOSX_DEPLOYMENT_TARGET=$MIN PATH=$X/host/bin:$PATH PKG_CONFIG_LIBDIR=$X/prefix/lib/pkgconfig:$X/sdk-pc
  unset PKG_CONFIG_PATH
  [ -f "$X/prefix/lib/libvulkan_intel.dylib.stock" ] || cp -p "$X/prefix/lib/libvulkan_intel.dylib" "$X/prefix/lib/libvulkan_intel.dylib.stock"
  ninja -C "$MS/build" -j "$JOBS" src/intel/vulkan/libvulkan_intel.dylib
  strings "$MS/build/src/intel/vulkan/libvulkan_intel.dylib" | grep "a blank object takes its place" > /dev/null || { echo "the binary has no hostptr code"; return 1; }
  cp "$MS/build/src/intel/vulkan/libvulkan_intel.dylib" "$X/prefix/lib/libvulkan_intel.dylib"
  otool -l "$X/prefix/lib/libvulkan_intel.dylib" | grep -A4 LC_BUILD_VERSION | grep -E 'minos|sdk'
}
plugin_prepare() {
  grep -q nvmtl_sdk_compat.h "$WTL/plugin/NVMTLDevice.m" || { echo "run 3-plugin.sh first (wtl-ventura.patch is not in the tree)"; return 1; }
  rm -rf "$P"; mkdir -p "$P/build"
  ditto --norsrc --noextattr "$WTL/plugin" "$P/plugin"; ditto --norsrc --noextattr "$WTL/kexts" "$P/kexts"
  cp "$WTL/build/build_plugin.sh" "$P/build/"
  # xeflip/wtl-worktree.patch first: samwu's uncommitted edits the released plugin was built with
  # (release/THIRD-PARTY.txt). It also touches kexts/, hence the copy of kexts/ next to plugin/ (unused here).
  echo "--- wtl-worktree"; (cd "$P" && patch -p1 -N < "$HERE/xeflip/wtl-worktree.patch")
  local n; for n in "${PP[@]}"; do echo "--- $n"; (cd "$P" && patch -p1 -N < "$HERE/xeflip/$n.patch"); done
  [ -z "$(find "$P" -name '*.rej')" ]
  echo "wsmark hooks in nvmtl_vk.c: $(grep -c 'nvmtl_xgdr_gpu_mark' "$P/plugin/nvmtl_vk.c") (want 2)"
  [ "$(grep -c 'nvmtl_xgdr_gpu_mark' "$P/plugin/nvmtl_vk.c")" = 2 ]
}
plugin_build() {
  # build_plugin.sh prints the commit of the tree it sits in; the copy is not a git tree, hence "|| true" upstream-side
  XEGFX_MINOS=$MIN XEGFX_DEPS="$DEPS" XEGFX_OUT="$B" bash "$P/build/build_plugin.sh" || [ -f "$B/plugin/NVMTLDriver" ]
  [ -f "$B/plugin/NVMTLDriver" ]
  local s
  for s in "WindowServer marks: on the accelerator" "behind a live no-copy buffer" "refreshed current snapshot" "WSFRAME t=" nobarrierregion nosurfpin "mapped again at"; do
    strings "$B/plugin/NVMTLDriver" | grep -- "$s" > /dev/null || { echo "the binary lacks: $s"; return 1; }
  done
  local M="$OUTROOT/plugin/NVMTLDriver.bundle/Contents/MacOS"
  [ -f "$OUTROOT/plugin/NVMTLDriver.stock" ] || cp -p "$M/NVMTLDriver" "$OUTROOT/plugin/NVMTLDriver.stock"
  cp "$B/plugin/NVMTLDriver" "$M/NVMTLDriver"
  codesign -s - -f "$OUTROOT/plugin/NVMTLDriver.bundle"
  otool -l "$M/NVMTLDriver" | grep -A4 LC_BUILD_VERSION | grep -E 'minos|sdk'
  grep -c ': warning:' "$B/plugin/NVMTLDriver.err" | xargs echo "warnings:"
}
step samwu-mesa-prepare mesa_prepare
step samwu-mesa-build mesa_build
step samwu-plugin-prepare plugin_prepare
step samwu-plugin-build plugin_build
cat "$LOGS/samwu-mesa-build.log" | tail -2; tail -3 "$LOGS/samwu-plugin-build.log"
