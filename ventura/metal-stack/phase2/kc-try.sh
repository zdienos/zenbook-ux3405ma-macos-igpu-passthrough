#!/bin/bash
# kc-try.sh -- scratch experiments: which kmutil create invocation builds a throw-away aux collection FILE from a
# staging folder (nothing installed; outputs only under ~/src/ventura-tests/auxtest).
T=$HOME/src/ventura-tests/auxtest; cd "$T" || exit 1
C=(kmutil create -n aux --volume-root / --allow-missing-kdk --kernel /System/Library/Kernels/kernel -B /System/Library/KernelCollections/BootKernelExtensions.kc -S /System/Library/KernelCollections/SystemKernelExtensions.kc)
run() { local n=$1; shift; rm -f "$T/$n.kc"; "${C[@]}" "$@" -A "$T/$n.kc" -z > "$T/$n.log" 2>&1; echo "--- $n: exit $? $(ls -la "$T/$n.kc" 2>/dev/null | awk '{print $5 " bytes"}')"; grep -v 'No variant' "$T/$n.log" | tail -3 | cut -c1-260
      [ -f "$T/$n.kc" ] && kmutil inspect -a x86_64 -A "$T/$n.kc" 2>/dev/null | awk -F'\t' '$1 ~ /^[a-z]+\./ {print "      " $1 "  " $2}'; }
run a --no-authentication --repository "$T/repo" -b org.local.XgCompat13 -b org.watchthelight.XeGfx
run b --repository /Library/Extensions
run c --no-authentication --repository /Library/Extensions --repository "$T/repo"
run d --no-authentication --repository "$T/repo" -b org.local.XgCompat13 -b org.watchthelight.XeGfx -b org.watchthelight.XeGfxAccel -b org.watchthelight.XeGfxAGDC -b org.watchthelight.XeGfxIntelFB -b org.local.XgFbMove
# e/f: the same staging folder copied root:wheel 755 under /private/var/tmp (still not an install location)
R=/private/var/tmp/xg-auxtest; sudo rm -rf "$R"; sudo mkdir -p "$R/repo"
for k in "$T"/repo/*.kext; do sudo ditto --norsrc --noextattr "$k" "$R/repo/$(basename "$k")"; done
sudo chown -R root:wheel "$R"; sudo chmod -R 755 "$R"
run e --repository "$R/repo"
run f --repository "$R/repo" -b org.local.XgCompat13 -b org.watchthelight.XeGfx -b org.watchthelight.XeGfxAccel -b org.watchthelight.XeGfxAGDC -b org.watchthelight.XeGfxIntelFB -b org.local.XgFbMove
