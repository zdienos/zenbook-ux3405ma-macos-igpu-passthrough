#!/bin/bash
# kc-linktest.sh -- VENTURA: link test WITHOUT installing anything. Builds a throw-away auxiliary kernel collection
# FILE (~/src/ventura-tests/auxtest/test-aux.kc) from a staging folder holding copies of the six 13-built kexts,
# against this macOS's boot and system collections. /Library/Extensions and /Library/KernelCollections are not
# touched, nothing is loaded, no restart is involved. It is the real kernel linker (kmutil create), so unresolved
# symbols and missing dependencies show up here exactly as they would at install time.
# kmutil silently ignores kexts that are not root:wheel ("No binaries or codeless kexts were provided"), so the
# staging copies live root-owned under /private/var/tmp/xg-auxtest (sudo for that copy only).
#   bash ~/metal-stack/phase2/kc-linktest.sh
set -uo pipefail
KX=$HOME/src/XeGfx-build; T=$HOME/src/ventura-tests/auxtest; mkdir -p "$T"; R=/private/var/tmp/xg-auxtest
sudo rm -rf "$R"; sudo mkdir -p "$R/repo" "$R/repo-noc"
for s in "$KX/kexts/XeGfx13/XgCompat13.kext" "$KX/kexts/XeGfx13/XeGfx.kext" "$KX/kexts/XeGfxAccel/xeflip/XeGfxAccel.kext" \
         "$KX/kexts/XeGfxAGDC-worktree/XeGfxAGDC/XeGfxAGDC.kext" "$KX/kexts-lab13/XeGfxIntelFB/XeGfxIntelFB.kext" "$KX/kexts-lab13/XgFbMove/XgFbMove.kext"; do
  [ -d "$s" ] || { echo "missing $s"; exit 1; }
  sudo ditto --norsrc --noextattr "$s" "$R/repo/$(basename "$s")"
done
sudo ditto --norsrc --noextattr "$HOME/src/prebuilt/XeGfx.kext" "$R/repo-noc/XeGfx.kext"
sudo chown -R root:wheel "$R"; sudo chmod -R 755 "$R"
C=(kmutil create -n aux --volume-root / --allow-missing-kdk --kernel /System/Library/Kernels/kernel
   -B /System/Library/KernelCollections/BootKernelExtensions.kc -S /System/Library/KernelCollections/SystemKernelExtensions.kc)
rm -f "$T/test-aux.kc" "$T/test-noc.kc"
"${C[@]}" --repository "$R/repo" -A "$T/test-aux.kc" -z > "$T/kmutil.log" 2>&1; rc=$?
echo "kmutil create (six kexts) exit code: $rc"
grep -i -E 'error|unresolved|undefined|not found|fail|warn' "$T/kmutil.log" | head -30 | cut -c1-240
if [ $rc -eq 0 ] && [ -f "$T/test-aux.kc" ]; then
  ls -la "$T/test-aux.kc" | awk '{print "collection file: " $5 " bytes " $9}'
  kmutil inspect -a x86_64 -A "$T/test-aux.kc" 2>/dev/null | awk -F'\t' '$1 ~ /^[a-z]+\./ {print "   " $1 "  " $2}'
fi
# control: the prebuilt XeGfx.kext alone, without XgCompat13, must FAIL on _PE_parse_boot_arg_str
"${C[@]}" --repository "$R/repo-noc" -A "$T/test-noc.kc" -z > "$T/kmutil-noc.log" 2>&1
echo "control (prebuilt XeGfx.kext alone, no XgCompat13): exit code $?"; grep -v 'No variant' "$T/kmutil-noc.log" | grep -i -E 'PE_parse|unresolved|undefined|error|symbol' | head -6 | cut -c1-300
sudo rm -rf "$R"
echo "installed state unchanged:"; ls /Library/Extensions | tr '\n' ' '; echo; kmutil inspect -a x86_64 -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc 2>/dev/null | awk -F'\t' '$1 ~ /^[a-z]+\./ {print "   " $1 "  " $2}'
