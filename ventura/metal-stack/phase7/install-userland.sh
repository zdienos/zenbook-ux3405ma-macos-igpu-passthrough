#!/bin/bash
# install-userland.sh -- VENTURA phase 7: installs USERLAND only (no kext, no kernel collection):
#   /Library/GPUBundles/nvmtl/libnvmtl_translate.dylib   <- ~/src/XeGfx-build/xlate/libnvmtl_translate.dylib (with the
#        Metal-31001 sampler pass). The one before is kept next to it as libnvmtl_translate.dylib.pre-sampler.
#   ~/src/XeGfx-build/mtlprobe/caprobe                   <- built here from ~/ventura-session-stage/caprobe.m
# The plugin bundles (/Library/GPUBundles/NVMTLDriver.bundle, /Library/XeGfx/metal/NVMTLDriver.bundle) are NOT changed:
# both load the translator from /Library/GPUBundles/nvmtl.
set -euo pipefail
GB=/Library/GPUBundles/nvmtl; X=$HOME/src/XeGfx-build/xlate; S=$HOME/ventura-session-stage
[ -f "$GB/libnvmtl_translate.dylib.pre-sampler" ] || sudo cp -p "$GB/libnvmtl_translate.dylib" "$GB/libnvmtl_translate.dylib.pre-sampler"
sudo cp "$X/libnvmtl_translate.dylib" "$GB/libnvmtl_translate.dylib.new"
sudo install_name_tool -id "$GB/libnvmtl_translate.dylib" "$GB/libnvmtl_translate.dylib.new"
sudo codesign -s - -f "$GB/libnvmtl_translate.dylib.new" 2>/dev/null; sudo chown root:wheel "$GB/libnvmtl_translate.dylib.new"; sudo chmod 755 "$GB/libnvmtl_translate.dylib.new"
sudo mv -f "$GB/libnvmtl_translate.dylib.new" "$GB/libnvmtl_translate.dylib"
mkdir -p "$HOME/src/XeGfx-build/mtlprobe"
clang -fobjc-arc -O1 -mmacosx-version-min=13.0 -o "$HOME/src/XeGfx-build/mtlprobe/caprobe" "$S/caprobe.m" -framework Foundation -framework Metal -framework IOKit
ls -la "$GB" "$HOME/src/XeGfx-build/mtlprobe" | awk '{print $1, $3, $5, $9}'
vtool -show-build "$GB/libnvmtl_translate.dylib" | grep -E 'minos' | tr -s ' '
F="$GB/libnvmtl_translate.dylib" /usr/bin/perl -MDynaLoader -e 'DynaLoader::dl_load_file($ENV{F},0) or die DynaLoader::dl_error(); print "translator dlopen ok\n"'
strings "$GB/libnvmtl_translate.dylib" | grep -c 'struct.metal::sampler' | xargs echo "sampler-pass strings in the installed translator:"
echo "caprobe without a GPU (must say no NMXAccel, exit 2):"; set +e; NM_TEST_PLUGIN=/Library/XeGfx/metal/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver "$HOME/src/XeGfx-build/mtlprobe/caprobe"; echo "exit $?"
