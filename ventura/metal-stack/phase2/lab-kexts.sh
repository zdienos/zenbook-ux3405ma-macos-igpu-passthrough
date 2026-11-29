#!/bin/bash
# lab-kexts.sh -- VENTURA: the two kexts the Sequoia lab guest uses that are not in samwu's package as-is, built for 13
# (BUILD ONLY) from copies of the lab's sources (phase2/lab-src, copied read-only from /home/USER/VMs/macos/lab/xegfx):
#   XeGfxIntelFB 0.10.8-lab  lab/xegfx/xeintelfb-lab/intelfb.cpp + the 0.10 package's Info.plist, personalities edited
#                            exactly as the lab's build-install.sh does (IOPCIMatch 7d55+7d67, XeGfxBacklight on APP0002)
#   XgFbMove 1.2.1           lab/xegfx/xgfbmove-lab (samwu's 6-xgfbmove.sh command line)
# Output: ~/src/XeGfx-build/kexts-lab13/. Then kabi.py vtable check against the 13.7.7 KDK and the kmutil import check.
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; . "$H/../common.sh"
P=/opt/local/bin/python3.14; B=$OUTROOT/kexts-lab13; rm -rf "$B"; mkdir -p "$B"
K="$SDKROOT/System/Library/Frameworks/Kernel.framework/Headers"
# --- XeGfxIntelFB (upstream build script, 15.0 -> 13.0)
S=$SRC/xeintelfb-lab13; rm -rf "$S"; mkdir -p "$S/kexts/XeGfxIntelFB" "$S/build"
cp "$H/lab-src/xeintelfb/intelfb.cpp" "$H/lab-src/xeintelfb/Info.plist" "$S/kexts/XeGfxIntelFB/"
sed -e "s/-mmacosx-version-min=15\.0/-mmacosx-version-min=$MIN/g" "$WTL/build/build_xegfxintelfb.sh" > "$S/build/build_xegfxintelfb.sh"
OUTROOT="$B" bash "$S/build/build_xegfxintelfb.sh" 2>&1 | grep -v 'was built for newer macOS version'
k="$B/XeGfxIntelFB/XeGfxIntelFB.kext"; VER=0.10.8
plutil -replace CFBundleVersion -string $VER "$k/Contents/Info.plist"; plutil -replace CFBundleShortVersionString -string $VER "$k/Contents/Info.plist"
for s in 'boot vram: console' 'backlight: handler on' 'firmware framebuffer' 'VBL: from pipe' 'hw cursor waiting' 'aux backlight: Intel nits' 'backlight: offered display'; do
  strings "$k/Contents/MacOS/XeGfxIntelFB" | grep "$s" > /dev/null || { echo "binary lacks: $s"; exit 1; }; done
plutil -replace IOKitPersonalities.XeGfxIntelFramebuffer.IOPCIMatch -string "0x7d558086 0x7d678086" "$k/Contents/Info.plist"
KP=IOKitPersonalities.XeGfxBacklight
plutil -insert "$KP" -dictionary "$k/Contents/Info.plist"
plutil -insert "$KP.CFBundleIdentifier" -string org.watchthelight.XeGfxIntelFB "$k/Contents/Info.plist"
plutil -insert "$KP.IOClass" -string XeGfxBacklight "$k/Contents/Info.plist"
plutil -insert "$KP.IOProviderClass" -string IOACPIPlatformDevice "$k/Contents/Info.plist"
plutil -insert "$KP.IONameMatch" -string APP0002 "$k/Contents/Info.plist"
plutil -insert "$KP.IOProbeScore" -integer 1000 "$k/Contents/Info.plist"
codesign -s - -f "$k" 2>/dev/null
# --- XgFbMove
S2="$H/lab-src/xgfbmove"; mkdir -p "$B/XgFbMove/XgFbMove.kext/Contents/MacOS"
xcrun clang++ -arch x86_64 -mmacosx-version-min=$MIN -fapple-kext -mkernel -nostdinc -isysroot "$SDKROOT" -I"$K" -I"$S2" \
  -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT -std=c++17 -fno-rtti -fno-exceptions -fno-builtin -fno-common -O2 -Wall -Wno-unused-parameter -g0 \
  -Wno-deprecated-declarations -Wno-inconsistent-missing-override -Wno-overloaded-virtual -Wno-unused-function -c "$S2/xgfbmove.cpp" -o "$B/XgFbMove/xgfbmove.o"
xcrun clang++ -arch x86_64 -mmacosx-version-min=$MIN -fapple-kext -nostdlib -Xlinker -kext -lkmodc++ -lkmod -lcc_kext "$B/XgFbMove/xgfbmove.o" \
  -o "$B/XgFbMove/XgFbMove.kext/Contents/MacOS/XgFbMove" 2>&1 | grep -v 'was built for newer macOS version' || true
cp "$S2/Info.plist" "$B/XgFbMove/XgFbMove.kext/Contents/Info.plist"; plutil -lint "$B/XgFbMove/XgFbMove.kext/Contents/Info.plist"
codesign -s - -f "$B/XgFbMove/XgFbMove.kext" 2>/dev/null
# --- checks
for n in XeGfxIntelFB XgFbMove; do
  b="$B/$n/$n.kext/Contents/MacOS/$n"
  kmutil libraries -p "$B/$n/$n.kext" > "$B/$n.kmutil.txt" 2>&1 || true
  grep -E ' in /| in multiple:' "$B/$n.kmutil.txt" | sed -E 's/^[[:space:]]+//' | cut -d' ' -f1 | sort -u > "$B/$n.resolved.txt"
  echo "$n $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$B/$n/$n.kext/Contents/Info.plist"): $(nm -u "$b" | sort -u | wc -l | tr -d ' ') imports, NOT supplied by this macOS: $(nm -u "$b" | sort -u | comm -23 - "$B/$n.resolved.txt" | tr '\n' ' ')"
  $P "$H/kabi.py" dump "$b" --out "$HOME/kabi/our-lab-$n.json" > /dev/null
  $P "$H/kabi.py" check "$HOME/kabi/our-lab-$n.json" "$HOME"/kabi/22H722-{iofam,iogfx,ndrv,agdc,iosurf,kernel}.json
done
