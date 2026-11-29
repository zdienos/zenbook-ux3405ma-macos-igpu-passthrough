#!/bin/bash
# build.sh -- builds XgCompat13.kext and a copy of the prebuilt XeGfx.kext whose Info.plist additionally depends on it,
# into ~/src/XeGfx-build/kexts/XeGfx13/. Then asks kmutil (read-only) whether every import of both resolves on this macOS.
#   bash ~/metal-stack/phase2/xgcompat/build.sh [path to prebuilt XeGfx.kext, default ~/src/prebuilt/XeGfx.kext]
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; SRC=${1:-$HOME/src/prebuilt/XeGfx.kext}
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX13.3.sdk; K="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
O=$HOME/src/XeGfx-build/kexts/XeGfx13; rm -rf "$O"; mkdir -p "$O/XgCompat13.kext/Contents/MacOS"
F=(-arch x86_64 -mmacosx-version-min=13.0 -fapple-kext -mkernel -nostdinc -isysroot "$SDK" -I"$K" -DKERNEL -DKERNEL_PRIVATE -DAPPLE -DNeXT
   -std=c++17 -fno-rtti -fno-exceptions -fno-builtin -fno-common -O2 -Wall -Werror -Wno-unused-parameter)
xcrun clang++ "${F[@]}" -c "$H/xgcompat.cpp" -o "$O/xgcompat.o"
xcrun clang++ -arch x86_64 -mmacosx-version-min=13.0 -fapple-kext -nostdlib -Xlinker -kext -lkmodc++ -lkmod -lcc_kext "$O/xgcompat.o" \
  -o "$O/XgCompat13.kext/Contents/MacOS/XgCompat13" 2>&1 | grep -v 'was built for newer macOS version' || true
cp "$H/Info.plist" "$O/XgCompat13.kext/Contents/Info.plist"
codesign -s - -f "$O/XgCompat13.kext" >/dev/null 2>&1 || true
nm -gU "$O/XgCompat13.kext/Contents/MacOS/XgCompat13" | grep -E 'PE_parse_boot_arg_str|kmod_info'
ditto --norsrc --noextattr "$SRC" "$O/XeGfx.kext"
/usr/libexec/PlistBuddy -c 'Add :OSBundleLibraries:org.local.XgCompat13 string 1.0.0' "$O/XeGfx.kext/Contents/Info.plist"
codesign --remove-signature "$O/XeGfx.kext" 2>/dev/null || true; codesign -s - -f "$O/XeGfx.kext" >/dev/null 2>&1 || true
echo "XeGfx.kext: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$O/XeGfx.kext/Contents/Info.plist"), binary sha256 $(shasum -a 256 "$O/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-16) (prebuilt: $(shasum -a 256 "$SRC/Contents/MacOS/XeGfx" | cut -c1-16); differs only by the new ad-hoc signature)"
for k in XgCompat13 XeGfx; do
  kmutil libraries -p "$O/$k.kext" --repository "$O" > "$O/$k.kmutil.txt" 2>&1 || kmutil libraries -p "$O/$k.kext" > "$O/$k.kmutil.txt" 2>&1 || true
  grep -E ' in /| in multiple:' "$O/$k.kmutil.txt" | sed -E 's/^[[:space:]]+//' | cut -d' ' -f1 | sort -u > "$O/$k.resolved.txt"
  nm -u "$O/$k.kext/Contents/MacOS/$k" | sort -u | comm -23 - "$O/$k.resolved.txt" > "$O/$k.unresolved.txt"
  echo "$k: $(nm -u "$O/$k.kext/Contents/MacOS/$k" | sort -u | wc -l | tr -d ' ') imports, not supplied by this macOS's kernel/kexts: $(wc -l < "$O/$k.unresolved.txt" | tr -d ' ') $(tr '\n' ' ' < "$O/$k.unresolved.txt")"
done
