#!/bin/bash
# build XgHoleProbe.kext for macOS 15 into ~/src/holeprobe/XgHoleProbe.kext (build only)
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; SDK=$(xcrun --show-sdk-path); K="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
O="$H/XgHoleProbe.kext"; rm -rf "$O"; mkdir -p "$O/Contents/MacOS"
F=(-arch x86_64 -mmacosx-version-min=15.0 -fapple-kext -mkernel -nostdinc -isysroot "$SDK" -I"$K" -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT
   -std=c++17 -fno-rtti -fno-exceptions -fno-builtin -fno-common -O2 -Wall -Werror -Wno-unused-parameter -Wno-inconsistent-missing-override -Wno-deprecated-declarations -Wno-unused-function)
xcrun clang++ "${F[@]}" -c "$H/xgholeprobe.cpp" -o "$H/xgholeprobe.o"
xcrun clang++ -arch x86_64 -mmacosx-version-min=15.0 -fapple-kext -nostdlib -Xlinker -kext -lkmodc++ -lkmod -lcc_kext "$H/xgholeprobe.o" -o "$O/Contents/MacOS/XgHoleProbe"
cp "$H/Info.plist" "$O/Contents/Info.plist"; plutil -lint "$O/Contents/Info.plist"
codesign -s - -f "$O" >/dev/null 2>&1
otool -tV "$O/Contents/MacOS/XgHoleProbe" > "$H/dis.txt"
echo "touches: $(grep -A1 -E '[[:space:]]lock$' "$H/dis.txt" | grep -c -E 'orb[[:space:]]+\$0x0, \(%r[a-z0-9]+\)')  stack fences: $(grep -A1 -E '[[:space:]]lock$' "$H/dis.txt" | grep -c -E 'or[bl][[:space:]]+\$0x0, \(%rsp\)')"
echo "imports: $(nm -u "$O/Contents/MacOS/XgHoleProbe" | tr '\n' ' ')"
