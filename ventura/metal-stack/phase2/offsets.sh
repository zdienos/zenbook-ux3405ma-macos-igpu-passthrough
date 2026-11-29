#!/bin/bash
# offsets.sh -- evidence for every raw member offset XeGfxAccel (v0.0.48 + samwu's patches) reads out of Apple objects:
# IOAcceleratorFamily2 485.2 (15.8.1, KDK 24H32 = A) against 475.40.6 (13.7.7, KDK 22H722 = B, same version as 13.7.8).
# 1. all functions of the two builds compared (identical / same member offsets / different)
# 2. per (class, offset): the Apple methods that touch that displacement in A and in B (kfunc.py off)
# 3. every raw "+ 0x.." read in our sources, so that none goes unlisted
P=/opt/local/bin/python3.14; H="$(cd "$(dirname "$0")" && pwd)"; O=$HOME/kabi
for b in 24H32 22H722; do
  [ -f "$O/$b-iofam.fn.json" ] || $P "$H/kfunc.py" dump "$HOME/kdk/$b/System/Library/Extensions/IOAcceleratorFamily2.kext/Contents/MacOS/IOAcceleratorFamily2" "$O/$b-iofam.fn.json"
done
A=$O/24H32-iofam.fn.json; B=$O/22H722-iofam.fn.json
echo "===== 1. IOAcceleratorFamily2 functions, 15.8.1 (A) vs 13.7.7 (B)"
$P "$H/kfunc.py" cmp "$A" "$B"
echo; echo "===== 2. raw offsets used by XeGfxAccel"
o() { $P "$H/kfunc.py" off "$A" "$B" "$@"; }
o IOAccelResource2 0xc 0x14 0x30 0x88 0xb0 0xb2 0xb8 0xc0 0xe0
o IOAccelMemory+IOAccelSysMemory+IOAccelVidMemory 0x40 0xc8
o IOAccelMemoryMap 0x80
o IOAccelDisplayPipe+IOAccelLegacyDisplayPipe 0x98 0x282 0x298
o IOAccelDisplayMachine+IOAccelLegacyDisplayMachine 0x88 0x108 0x10c
o IOGraphicsAccelerator2 0x88 0x90 0xc78 0xcb0
echo; echo "===== 3. every raw offset expression in our accelerator sources (stock tree, then samwu's patched copy)"
for f in "$HOME/src/WTLIntelGfx/kexts/XeGfxAccel/accel/nvrm-accel.cpp" "$HOME/src/XeGfxAccel-xeflip/kexts/XeGfxAccel/accel/nvrm-accel.cpp" \
         "$HOME/src/XeGfxAccel-xeflip/kexts/XeGfxAccel/accel/xeflip_glue.inc" "$HOME/src/XeGfxAccel-xeflip/kexts/XeGfxAccel/accel/xeflip_core.h" \
         "$HOME/src/XeGfxAccel-xeflip/kexts/XeGfxAGDC/nvrm-agdc.cpp" "$HOME/src/XeGfxIntelFB-bootvram/kexts/XeGfxIntelFB/intelfb.cpp"; do
  [ -f "$f" ] || continue
  echo "--- ${f#$HOME/src/}: $(grep -c '+ *0x[0-9a-fA-F]*)' "$f") line(s) with a raw offset"
  grep -o '(\(const \)\?\(volatile \)\?\(unsigned char\|uint8_t\) \*)\([a-zA-Z_]*\) + 0x[0-9a-f]*\|(\([a-z]*\) + 0x[0-9a-f]*)' "$f" | sed -E 's/.*\)?\(?([a-zA-Z_]+) \+ (0x[0-9a-f]+).*/\1+\2/' | sort | uniq -c | sort -k2 | tr '\n' ' '; echo
done
