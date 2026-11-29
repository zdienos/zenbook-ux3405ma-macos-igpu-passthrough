#!/bin/bash
# abi-table.sh -- measures the Apple graphics kexts of both KDKs with kabi.py and prints:
#   1. instance sizes hardcoded in XeGfxAccel's headers (Sequoia) vs measured 15.8.1 (24H32) vs measured 13.7.7 (22H722)
#   2. vtable diff 15.8.1 <-> 13.7.7 for every class in IOAcceleratorFamily2, IOGraphicsFamily, IONDRVSupport, AGDC
#   3. our 13-built kexts' vtables checked slot by slot against the 13.7.7 Apple base classes (and the 15 build's
#      against 15.8.1 as the control that the check itself is sound)
# Read-only. Results in ~/kabi/.
P=/opt/local/bin/python3.14; H="$(cd "$(dirname "$0")" && pwd)"; O=$HOME/kabi; mkdir -p "$O"
W=$HOME/src/WTLIntelGfx/kexts/XeGfxAccel/accel
for b in 22H722 24H32; do
  E=$HOME/kdk/$b/System/Library/Extensions
  [ -d "$E" ] || { echo "no KDK $b"; continue; }
  for spec in "iofam IOAcceleratorFamily2.kext/Contents/MacOS/IOAcceleratorFamily2" "iogfx IOGraphicsFamily.kext/IOGraphicsFamily" \
              "ndrv IONDRVSupport.kext/Contents/MacOS/IONDRVSupport" "agdc AppleGraphicsControl.kext/Contents/PlugIns/AppleGraphicsDeviceControl.kext/Contents/MacOS/AppleGraphicsDeviceControl" \
              "iosurf IOSurface.kext/Contents/MacOS/IOSurface"; do
    set -- $spec
    f="$E/$2"; [ -f "$f" ] || f=$(find "$E" -path "*$(basename "$2")" -type f | head -1)
    [ -f "$f" ] || { echo "$b: no $2"; continue; }
    $P "$H/kabi.py" dump "$f" --out "$O/$b-$1.json" | sed "s#$HOME/kdk/##"
    for pl in "$(dirname "$f")/Info.plist" "$(dirname "$(dirname "$f")")/Info.plist"; do [ -f "$pl" ] && echo "   version: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$pl")"; done
  done
  K=$HOME/kdk/$b/System/Library/Kernels/kernel
  [ -f "$K" ] && $P "$H/kabi.py" dump "$K" --out "$O/$b-kernel.json" | sed "s#$HOME/kdk/##"
done
echo; echo "===== 1. instance sizes: header (Sequoia) / measured 15.8.1 / measured 13.7.7"
$P - "$W" "$O" <<'EOF'
import json, re, sys, glob, os
W, O = sys.argv[1:3]
def load(b):
    c = {}
    for f in glob.glob(os.path.join(O, b + "-*.json")): c.update(json.load(open(f))["classes"])
    return c
S, V = load("24H32"), load("22H722")
same = diff = unk = 0
for f in sorted(glob.glob(W + "/iofam/*.h") + glob.glob(W + "/re/*.h")):
    for m in re.finditer(r"k(IO\w+?)Size = (0x[0-9a-f]+)", open(f).read()):
        cls, want = m.group(1), int(m.group(2), 16)
        s = S.get(cls, {}).get("size"); v = V.get(cls, {}).get("size")
        st = "same" if v == want and (s is None or s == want) else ("NOT MEASURED" if v is None else "DIFFERENT")
        same += st == "same"; diff += st == "DIFFERENT"; unk += st == "NOT MEASURED"
        print("%-30s header %-7s 15.8.1 %-7s 13.7.7 %-7s %s" % (cls, hex(want), hex(s) if s is not None else "?", hex(v) if v is not None else "?", st))
print("sizes: %d same, %d different, %d not measured" % (same, diff, unk))
EOF
echo; echo "===== 2. vtables 15.8.1 (A) vs 13.7.7 (B)"
for n in iofam iogfx ndrv agdc iosurf kernel; do
  [ -f "$O/24H32-$n.json" ] && [ -f "$O/22H722-$n.json" ] && { echo "--- $n"; $P "$H/kabi.py" diff "$O/24H32-$n.json" "$O/22H722-$n.json"; }
done
echo; echo "===== 3. our kexts against Apple's base classes"
KX=$HOME/src/XeGfx-build/kexts
for spec in "accel13 XeGfxAccel/13/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" "accel-xeflip13 XeGfxAccel/xeflip/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" \
            "agdc13 XeGfxAGDC-worktree/XeGfxAGDC/XeGfxAGDC.kext/Contents/MacOS/XeGfxAGDC" "fb13 XeGfxIntelFB-bootvram/XeGfxIntelFB/XeGfxIntelFB.kext/Contents/MacOS/XeGfxIntelFB" \
            "nmfb13 NMIntelFB/NMIntelFB.kext/Contents/MacOS/NMIntelFB"; do
  set -- $spec; [ -f "$KX/$2" ] || { echo "missing $2"; continue; }
  $P "$H/kabi.py" dump "$KX/$2" --out "$O/our-$1.json" | sed "s#$KX/##"
  for b in 22H722 24H32; do
    [ -f "$O/$b-iofam.json" ] || continue
    echo "--- $1 against $b"; $P "$H/kabi.py" check "$O/our-$1.json" "$O/$b"-{iofam,iogfx,ndrv,agdc,iosurf,kernel}.json
  done
done
