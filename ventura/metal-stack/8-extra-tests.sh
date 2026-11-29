#!/bin/bash
# 8-extra-tests.sh -- VENTURA: checks beyond the dlopen milestone that need no Intel GPU. Nothing here is part of the
# original pipeline; the ANV part follows upstream userland/BUILD.md steps 5-6 and scripts/vk_chip_matrix_intel.sh.
#   futex     patches/futex-apple-block.c (the code of mesa-futex-ulock.patch) + tests/futex-test-main.c, built for 13.0
#   classes   tests/plugin-classes.m against the installed plugin: every Objective-C class of the image is realized
#   anv-shim  Khronos Vulkan loader v1.4.328 + upstream vkprobe, run through Mesa's noop drm-shim with the installed
#             libvulkan_intel.dylib as the only ICD: instance, physical device, vkCreateDevice and a compute pipeline
#             compile for simulated Meteor Lake (mtl, 0x7d55, 0x7dd5) and Arrow Lake. No GPU work is submitted.
#   bash ~/metal-stack/8-extra-tests.sh
. "$(dirname "$0")/common.sh"
T=$SRC/ventura-tests; mkdir -p "$T"
GB=/Library/GPUBundles/nvmtl; PB=/Library/GPUBundles/NVMTLDriver.bundle
futex() {
  { printf '#include <stdint.h>\n#if 0\n'; cat "$HERE/patches/futex-apple-block.c"; printf '#endif\n'; cat "$HERE/tests/futex-test-main.c"; } > "$T/futex-test.c"
  /usr/bin/clang -O2 -Wall -mmacosx-version-min=$MIN -o "$T/futex-test" "$T/futex-test.c"
  nm -u "$T/futex-test" | grep -E 'ulock|os_sync'
  "$T/futex-test"
}
classes() {
  /usr/bin/clang -fobjc-arc -O1 -mmacosx-version-min=$MIN -o "$T/plugin-classes" "$HERE/tests/plugin-classes.m" -framework Foundation -framework Metal
  : > /tmp/nvmtl.log 2>/dev/null || true
  "$T/plugin-classes" "$PB/Contents/MacOS/NVMTLDriver"
  echo "--- /tmp/nvmtl.log"; cat /tmp/nvmtl.log
}
loader() {
  local L=$X/loader-prefix d=$X/Vulkan-Loader
  if [ -f "$L/lib/libvulkan.dylib" ]; then echo "loader already built"; return; fi
  [ -d "$d/.git" ] || { git init -q "$d"; git -C "$d" remote add origin https://github.com/KhronosGroup/Vulkan-Loader.git; }
  git -C "$d" fetch -q --depth 1 origin "refs/tags/$VK_TAG"; git -C "$d" checkout -q --force FETCH_HEAD
  export MACOSX_DEPLOYMENT_TARGET=$MIN
  cmake -S "$X/Vulkan-Headers" -B "$X/Vulkan-Headers/build" -G Ninja -DCMAKE_INSTALL_PREFIX="$L"
  cmake --install "$X/Vulkan-Headers/build"
  cmake -S "$d" -B "$d/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$L" \
    -DVULKAN_HEADERS_INSTALL_DIR="$L" -DCMAKE_PREFIX_PATH="$L" -DBUILD_TESTS=OFF -DCMAKE_OSX_SYSROOT="$SDKROOT" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN -DCMAKE_IGNORE_PREFIX_PATH=/usr/local
  ninja -C "$d/build" -j "$JOBS"
  cmake --install "$d/build"
}
vkprobe() {
  local L=$X/loader-prefix U=$WTL/userland/tools
  glslangValidator -V --target-env vulkan1.3 -o "$T/fill.spv" "$U/fill.comp"
  ( cd "$T" && xxd -i fill.spv | sed -e 's/fill_spv_len/fill_spv_len/' > fill_spv.h )   # names: fill_spv, fill_spv_len
  /usr/bin/clang -O2 -mmacosx-version-min=$MIN -I"$L/include" -I"$T" -o "$T/vkprobe" "$U/vkprobe.c" -L"$L/lib" -lvulkan -Wl,-rpath,"$L/lib"
}
matrix() {
  local SHIM=$X/prefix/lib/libintel_noop_drm_shim.dylib ICD=$GB/intel_icd.json pass=0 fail=0 g o rc
  ls -l "$SHIM"; vtool -show-build "$SHIM" | grep -E 'minos|sdk' | tr -s ' '
  mkdir -p "$T/matrix"
  ls "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | sort > "$T/crash-before.txt"
  for g in INTEL_STUB_GPU_PLATFORM=mtl INTEL_STUB_GPU_DEVICE_ID=7d55 INTEL_STUB_GPU_DEVICE_ID=7dd5 INTEL_STUB_GPU_PLATFORM=arl INTEL_STUB_GPU_PLATFORM=tgl; do
    o="$T/matrix/${g#INTEL_STUB_GPU_}.txt"
    set +e
    env -i HOME="$HOME" PATH=/usr/bin:/bin MESA_SHADER_CACHE_DISABLE=true "$g" DYLD_INSERT_LIBRARIES="$SHIM" VK_ICD_FILENAMES="$ICD" VK_DRIVER_FILES="$ICD" \
      VK_LOADER_LAYERS_DISABLE='~all~' "$T/vkprobe" > "$o" 2>&1
    rc=$?
    set -e
    if grep -q "vkCreateDevice: OK" "$o" && grep -q "compute pipeline: OK" "$o"; then pass=$((pass+1)); echo "OK   $g rc=$rc | $(grep -m1 '^device' "$o")"
    else fail=$((fail+1)); echo "FAIL $g rc=$rc"; tail -15 "$o"; fi
  done
  sleep 8
  ls "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | sort > "$T/crash-after.txt"
  echo "new crash reports: $(comm -13 "$T/crash-before.txt" "$T/crash-after.txt" | tr '\n' ' ')"
  echo "matrix: $pass device+pipeline OK, $fail failed"
  [ $fail -eq 0 ]
}
step test-futex futex;        cat "$LOGS/test-futex.log"
step test-classes classes;    cat "$LOGS/test-classes.log"
step test-vulkan-loader loader
step test-vkprobe-build vkprobe
step test-anv-shim matrix;    cat "$LOGS/test-anv-shim.log"
