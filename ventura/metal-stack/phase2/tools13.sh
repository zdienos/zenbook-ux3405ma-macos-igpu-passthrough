#!/bin/bash
# tools13.sh -- VENTURA: the user-space helpers a passthrough session uses, built for 13 (BUILD ONLY, into
# ~/src/XeGfx-build/tools13): upstream's mtlprobe (userland/tools/mtlprobe.m) and xgprobe (tools/xgprobe.c), and the
# lab's guest-tools (dispmode, fps-gaps, wscap; sources copied read-only from /home/USER/VMs/macos/lab/guest-tools).
H="$(cd "$(dirname "$0")" && pwd)"; W=$HOME/src/WTLIntelGfx; O=$HOME/src/XeGfx-build/tools13; mkdir -p "$O"
c() { local n=$1; shift; if "$@" 2> "$O/$n.err"; then echo "$n: built ($(grep -c ': warning:' "$O/$n.err") warnings)"; else echo "$n: FAILED"; grep ': error:' "$O/$n.err" | head -8 | cut -c1-200; fi; }
c mtlprobe clang -fobjc-arc -O1 -mmacosx-version-min=13.0 -o "$O/mtlprobe" "$W/userland/tools/mtlprobe.m" -framework Foundation -framework Metal -framework IOKit
c xgprobe clang -O1 -mmacosx-version-min=13.0 -I"$HOME/src/xe-userland/prefix/include/libdrm" -I"$HOME/src/xe-userland/drm/include/drm" -o "$O/xgprobe" "$W/tools/xgprobe.c"
for t in dispmode fps-gaps wscap; do
  c "$t" clang -O2 -mmacosx-version-min=13.0 -o "$O/$t" "$H/lab-src/guest-tools/$t.c" -framework CoreGraphics -framework CoreFoundation -framework IOKit -framework ApplicationServices -framework IOSurface -framework CoreVideo
done
ls -la "$O" | grep -v '\.err' | awk '{print $5, $9}'
