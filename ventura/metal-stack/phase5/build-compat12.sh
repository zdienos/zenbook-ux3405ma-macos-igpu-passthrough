#!/bin/bash
# build-compat12.sh -- VENTURA, the fix for the stage-4 panic (see phase2/xgcompat/xgcompat.cpp, header):
#   XgCompat13.kext 1.2.0  (PE_parse_boot_arg_str + createMappingInTask wrapper that enters every page: asm touch,
#                          verified with pmap_find_phys, wireRange fallback)
#   XeGfx.kext 0.0.48      the prebuilt binary with ONE import renamed to that wrapper (phase4/patch-import.py) and the
#                          Info.plist dependency on org.local.XgCompat13; re-signed ad hoc. No code byte changes.
# into ~/src/XeGfx-build/kexts/XeGfx13-v12/ (the 1.0.0 pair that is installed now stays in kexts/XeGfx13/).
# BUILD ONLY. Then a link test into a throw-away collection FILE (nothing installed, nothing loaded), with a control.
#   bash ~/metal-stack/phase4/build-compat12.sh
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; C="$H/../phase2/xgcompat"; SRC=${1:-$HOME/src/prebuilt/XeGfx.kext}; P=/opt/local/bin/python3.14
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX13.3.sdk; K="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
KX=$HOME/src/XeGfx-build; O=$KX/kexts/XeGfx13-v12; rm -rf "$O"; mkdir -p "$O/XgCompat13.kext/Contents/MacOS"
F=(-arch x86_64 -mmacosx-version-min=13.0 -fapple-kext -mkernel -nostdinc -isysroot "$SDK" -I"$K" -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT
   -std=c++17 -fno-rtti -fno-exceptions -fno-builtin -fno-common -O2 -Wall -Werror -Wno-unused-parameter -Wno-inconsistent-missing-override -Wno-deprecated-declarations)
xcrun clang++ "${F[@]}" -c "$C/xgcompat.cpp" -o "$O/xgcompat.o"
xcrun clang++ -arch x86_64 -mmacosx-version-min=13.0 -fapple-kext -nostdlib -Xlinker -kext -lkmodc++ -lkmod -lcc_kext "$O/xgcompat.o" \
  -o "$O/XgCompat13.kext/Contents/MacOS/XgCompat13" 2>&1 | grep -v 'was built for newer macOS version' || true
sed -e 's#<string>1.0.0</string>#<string>1.2.0</string>#' -e 's#<key>OSBundleCompatibleVersion</key><string>1.2.0</string>#<key>OSBundleCompatibleVersion</key><string>1.0.0</string>#' \
    -e 's#<key>com.apple.kpi.bsd</key><string>8.0</string>#<key>com.apple.kpi.bsd</key><string>8.0</string>\n\t\t<key>com.apple.kpi.iokit</key><string>8.0</string>\n\t\t<key>com.apple.kpi.unsupported</key><string>8.0</string>#' "$C/Info.plist" > "$O/XgCompat13.kext/Contents/Info.plist"
plutil -lint "$O/XgCompat13.kext/Contents/Info.plist"; /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' -c 'Print :OSBundleCompatibleVersion' -c 'Print :OSBundleLibraries' "$O/XgCompat13.kext/Contents/Info.plist" | tr '\n' ' '; echo
codesign -s - -f "$O/XgCompat13.kext" >/dev/null 2>&1 || true
# the 1.1.0 lesson: the page touch must really be an access through a register, not a fence on the stack
otool -tV "$O/XgCompat13.kext/Contents/MacOS/XgCompat13" > "$O/XgCompat13.dis.txt"
echo "page-touch instructions in the binary (lock orb \$0,(%reg)): $(grep -A1 -E '[[:space:]]lock$' "$O/XgCompat13.dis.txt" | grep -c -E 'orb[[:space:]]+\$0x0, \(%r[a-z0-9]+\)')   fences on the stack (must be 0): $(grep -A1 -E '[[:space:]]lock$' "$O/XgCompat13.dis.txt" | grep -c -E 'or[bl][[:space:]]+\$0x0, \(%rsp\)')"
[ "$(grep -A1 -E '[[:space:]]lock$' "$O/XgCompat13.dis.txt" | grep -c -E 'orb[[:space:]]+\$0x0, \(%r[a-z0-9]+\)')" -ge 1 ] || { echo "the touch was compiled away again: stop"; exit 1; }
[ "$(grep -A1 -E '[[:space:]]lock$' "$O/XgCompat13.dis.txt" | grep -c -E 'or[bl][[:space:]]+\$0x0, \(%rsp\)')" = 0 ] || { echo "a folded touch (stack fence) is in the binary: stop"; exit 1; }
grep -B1 -A1 -E 'orb[[:space:]]+\$0x0, \(%r' "$O/XgCompat13.dis.txt" | head -6 | cut -c1-90
echo "XgCompat13 exports:"; nm -gU "$O/XgCompat13.kext/Contents/MacOS/XgCompat13" | awk '{print "   " $3}'
echo "XgCompat13 imports: $(nm -u "$O/XgCompat13.kext/Contents/MacOS/XgCompat13" | tr '\n' ' ')"
ditto --norsrc --noextattr "$SRC" "$O/XeGfx.kext"
codesign --remove-signature "$O/XeGfx.kext" 2>/dev/null || true
cp "$SRC/Contents/MacOS/XeGfx" "$O/XeGfx.prebuilt"; codesign --remove-signature "$O/XeGfx.prebuilt" 2>/dev/null || true
$P "$H/../phase4/patch-import.py" "$O/XeGfx.kext/Contents/MacOS/XeGfx"
echo "bytes differing from the (unsigned) prebuilt binary: $(cmp -l "$O/XeGfx.prebuilt" "$O/XeGfx.kext/Contents/MacOS/XeGfx" | wc -l | tr -d ' ')"
echo "createMappingInTask imports now: $(nm -u "$O/XeGfx.kext/Contents/MacOS/XeGfx" | grep createMappingInTask | tr '\n' ' ')"
/usr/libexec/PlistBuddy -c 'Add :OSBundleLibraries:org.local.XgCompat13 string 1.0.0' "$O/XeGfx.kext/Contents/Info.plist"
codesign -s - -f "$O/XeGfx.kext" >/dev/null 2>&1 || true; codesign -v "$O/XeGfx.kext" && echo "XeGfx.kext signature valid (ad hoc)"
# ---- link test: throw-away aux collection FILE from root-owned copies under /private/var/tmp (kmutil ignores user-owned kexts)
T=$HOME/src/ventura-tests/auxtest12; mkdir -p "$T"; R=/private/var/tmp/xg-auxtest12
sudo rm -rf "$R"; sudo mkdir -p "$R/repo" "$R/ctl"
for s in "$O/XgCompat13.kext" "$O/XeGfx.kext" "$KX/kexts/XeGfxAccel/xeflip/XeGfxAccel.kext" "$KX/kexts/XeGfxAGDC-worktree/XeGfxAGDC/XeGfxAGDC.kext" \
         "$KX/kexts-lab13/XeGfxIntelFB/XeGfxIntelFB.kext" "$KX/kexts-lab13/XgFbMove/XgFbMove.kext"; do sudo ditto --norsrc --noextattr "$s" "$R/repo/$(basename "$s")"; done
# control: the patched XeGfx with the FIRST compat kext (1.0.0, no wrapper) must fail to bind the renamed import
sudo ditto --norsrc --noextattr "$O/XeGfx.kext" "$R/ctl/XeGfx.kext"; sudo ditto --norsrc --noextattr "$KX/kexts/XeGfx13/XgCompat13.kext" "$R/ctl/XgCompat13.kext"
sudo chown -R root:wheel "$R"; sudo chmod -R 755 "$R"
C2=(kmutil create -n aux --volume-root / --allow-missing-kdk --kernel /System/Library/Kernels/kernel
    -B /System/Library/KernelCollections/BootKernelExtensions.kc -S /System/Library/KernelCollections/SystemKernelExtensions.kc)
rm -f "$T/test.kc" "$T/ctl.kc"
set +e
"${C2[@]}" --repository "$R/repo" -A "$T/test.kc" -z > "$T/kmutil.log" 2>&1; echo "link test (six kexts, compat 1.2.0 + patched XeGfx): kmutil exit $?"
grep -i -E 'error|unresolved|undefined|fail' "$T/kmutil.log" | head -10 | cut -c1-240
[ -f "$T/test.kc" ] && kmutil inspect -a x86_64 -A "$T/test.kc" 2>/dev/null | awk -F'\t' '$1 ~ /^[a-z]+\./ {print "   " $1 "  " $2}'
"${C2[@]}" --repository "$R/ctl" -A "$T/ctl.kc" -z > "$T/kmutil-ctl.log" 2>&1; echo "control (patched XeGfx + compat 1.0.0): kmutil exit $? (must fail)"
grep -v 'No variant' "$T/kmutil-ctl.log" | grep -i -E 'Failed to bind' | head -2 | cut -c1-260
sudo rm -rf "$R"
echo "installed collection unchanged:"; kmutil inspect -a x86_64 -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc 2>/dev/null | awk -F'\t' '$1 ~ /^(org\.local|org\.watchthelight)\./ {print "   " $1 "  " $2}'
