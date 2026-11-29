#!/bin/bash
# kext-symbols.sh -- VENTURA, read-only: for each kext built by 4-kexts.sh, which of its undefined symbols this
# macOS (kernel + the kexts in the installed collections) can supply, per `kmutil libraries -p`. Nothing is loaded,
# installed or added to a kernel collection.
K=$HOME/src/XeGfx-build/kexts; T=$HOME/src/ventura-tests/kextsym; mkdir -p "$T"
for k in XeGfxAccel/13/XeGfxAccel XeGfxAGDC/XeGfxAGDC XeGfxIntelFB/XeGfxIntelFB NMIntelFB/NMIntelFB; do
  n=$(basename "$k"); b="$K/$k.kext/Contents/MacOS/$n"
  echo "## $n"
  kmutil libraries -p "$K/$k.kext" > "$T/$n.kmutil.txt" 2>&1; echo "kmutil libraries exit code: $?"
  nm -u "$b" | awk '{print $NF}' | sort -u > "$T/$n.undef.txt"
  grep ' in /' "$T/$n.kmutil.txt" | awk '{print $1}' | sort -u > "$T/$n.resolved.txt"
  comm -23 "$T/$n.undef.txt" "$T/$n.resolved.txt" > "$T/$n.unresolved.txt"
  echo "undefined in the binary: $(wc -l < "$T/$n.undef.txt" | tr -d ' ')   supplied by this macOS: $(comm -12 "$T/$n.undef.txt" "$T/$n.resolved.txt" | wc -l | tr -d ' ')   NOT supplied: $(wc -l < "$T/$n.unresolved.txt" | tr -d ' ')"
  echo "suppliers:"; grep ' in /' "$T/$n.kmutil.txt" | sed -E 's/.*: (com\.[^ ]+) \(([^)]*)\).*/\1 \2/' | sort | uniq -c | sed 's/^/  /'
  grep -v ' in /' "$T/$n.kmutil.txt" | grep -v -E '^No variant|^For arch|For extension' | head -20 | cut -c1-220
  if [ -s "$T/$n.unresolved.txt" ]; then echo "NOT supplied (first 60, demangled):"; head -60 "$T/$n.unresolved.txt" | c++filt | sed 's/^/  /' | cut -c1-200; fi
done
