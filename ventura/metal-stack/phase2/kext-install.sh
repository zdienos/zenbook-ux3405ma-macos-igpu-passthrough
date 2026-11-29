#!/bin/bash
# kext-install.sh -- VENTURA: puts the 13-built kernel side into /Library/Extensions and rebuilds the auxiliary kernel
# collection, the way upstream's tools/install.sh and the lab's build-install.sh do it on Sequoia
# (kmutil create -n aux ... -A <new> ; inspect ; mv ; kcditto). The previous collection (if any) and kexts are kept in
# /Library/XeGfx/backup-<time>. Nothing here touches firmware or the OpenCore image.
#   bash kext-install.sh install     XgCompat13, XeGfx 0.0.48 (prebuilt + dependency), XeGfxAccel 0.9.6, XeGfxAGDC,
#                                    XeGfxIntelFB 0.10.8-lab, XgFbMove 1.2.1
#   bash kext-install.sh uninstall   removes them and rebuilds the collection without them
#   bash kext-install.sh status
# A restart is needed afterwards (the kernel maps the auxiliary collection at boot).
set -uo pipefail
MODE=${1:-status}
KX=$HOME/src/XeGfx-build
# XgCompat13 + XeGfx pair: the 1.1.0 build (phase4/build-compat11.sh: createMappingInTask wrapper, fix for the stage-4
# panic) when it exists, else the first one (1.0.0). XG13=<folder name under kexts/> picks one explicitly.
# newest first: 1.2.0, then 1.1.0 (its touch did nothing), then 1.0.0. (Plain loop: macOS bash 3.2 cannot parse braces inside ${..:-$(..)}.)
if [ -z "${XG13:-}" ]; then
  for d in XeGfx13-v12 XeGfx13-v11 XeGfx13; do
    if [ -d "$KX/kexts/$d/XeGfx.kext" ]; then XG13=$d; break; fi
  done
fi
SRC=( "$KX/kexts/$XG13/XgCompat13.kext" "$KX/kexts/$XG13/XeGfx.kext" "$KX/kexts/XeGfxAccel/xeflip/XeGfxAccel.kext"
      "$KX/kexts/XeGfxAGDC-worktree/XeGfxAGDC/XeGfxAGDC.kext" "$KX/kexts-lab13/XeGfxIntelFB/XeGfxIntelFB.kext" "$KX/kexts-lab13/XgFbMove/XgFbMove.kext" )
IDS="org.local.XgCompat13 org.watchthelight.XeGfx org.watchthelight.XeGfxAccel org.watchthelight.XeGfxAGDC org.watchthelight.XeGfxIntelFB org.local.XgFbMove"
EXT=/Library/Extensions; KC=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
KB=/System/Library/KernelCollections/BootKernelExtensions.kc; KS=/System/Library/KernelCollections/SystemKernelExtensions.kc
K=/System/Library/Kernels/kernel; KARG=(--allow-missing-kdk); [ -f "$K" ] && KARG+=(--kernel "$K")
die() { echo "kext-install: $*" >&2; exit 1; }
status() {
  echo "== /Library/Extensions"; ls "$EXT"
  echo "== auxiliary collection"; ls -la "$KC" 2>&1; [ -f "$KC" ] && kmutil inspect -a x86_64 -A "$KC" 2>/dev/null | awk -F'\t' '$1 ~ /^[a-z]+\./ {print "   " $1 "  " $2}'
  echo "== loaded, non-Apple"; kmutil showloaded --list-only 2>/dev/null | grep -v com.apple | sed -E 's/^ *[0-9]+ +[0-9]+ +0x[0-9a-f]+ +0x[0-9a-f]+ +0x[0-9a-f]+ +/   /' | cut -c1-90
}
[ "$MODE" = status ] && { status; exit 0; }
echo "XgCompat13/XeGfx pair taken from kexts/$XG13 (XgCompat13 $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$KX/kexts/$XG13/XgCompat13.kext/Contents/Info.plist" 2>/dev/null))"
BK=/Library/XeGfx/backup-$(date +%Y%m%d-%H%M%S); sudo mkdir -p "$BK"
[ -f "$KC" ] && sudo cp -p "$KC" "$BK/"
OLD=""; [ -f "$KC" ] && OLD=$(kmutil inspect -a x86_64 -A "$KC" 2>/dev/null | awk -F'\t' '$1 ~ /^[a-z]+\.[A-Za-z0-9.-]+$/ {print $1}')
for s in "${SRC[@]}"; do n=$(basename "$s"); [ -d "$EXT/$n" ] && sudo ditto --norsrc --noextattr "$EXT/$n" "$BK/$n"; sudo rm -rf "$EXT/$n"; done
if [ "$MODE" = install ]; then
  for s in "${SRC[@]}"; do
    [ -d "$s" ] || die "missing $s"
    n=$(basename "$s"); sudo ditto --norsrc --noextattr "$s" "$EXT/$n"; sudo chown -R root:wheel "$EXT/$n"; sudo chmod -R 755 "$EXT/$n"
  done
fi
NEW="$KC.new"; sudo rm -f "$NEW"; sudo mkdir -p "$(dirname "$KC")"
REPOS=(--repository "$EXT"); [ -d /Library/Apple/System/Library/Extensions ] && REPOS+=(--repository /Library/Apple/System/Library/Extensions)
echo "== kmutil create (log $BK/kmutil.log)"
sudo kmutil create -n aux --volume-root / "${KARG[@]}" -B "$KB" -S "$KS" "${REPOS[@]}" -A "$NEW" -z > /tmp/kmutil-ventura.log 2>&1; rc=$?
sudo cp /tmp/kmutil-ventura.log "$BK/kmutil.log"
if [ $rc -ne 0 ]; then
  grep -i -E 'error|unresolved|symbol|not found|fail' /tmp/kmutil-ventura.log | head -30
  # back to what was there
  for s in "${SRC[@]}"; do n=$(basename "$s"); sudo rm -rf "$EXT/$n"; [ -d "$BK/$n" ] && sudo ditto --norsrc --noextattr "$BK/$n" "$EXT/$n"; done
  die "collection build failed (exit $rc); /Library/Extensions restored, collection untouched"
fi
INS=$(kmutil inspect -a x86_64 -A "$NEW" 2>/dev/null) || die "cannot inspect the new collection"
for b in $OLD; do
  case " $IDS " in *" $b "*) continue ;; esac
  printf '%s\n' "$INS" | grep "^$b[[:space:]]" > /dev/null || die "$b would be lost from the collection -- not replacing it"
done
if [ "$MODE" = install ]; then for b in $IDS; do printf '%s\n' "$INS" | grep "^$b[[:space:]]" > /dev/null || die "the new collection lacks $b"; done; fi
sudo mv -f "$NEW" "$KC"; sudo kcditto > /tmp/kcditto-ventura.log 2>&1 || true; sync
echo "$MODE done; backup in $BK. Collection now:"; printf '%s\n' "$INS" | awk -F'\t' '$1 ~ /^[a-z]+\./ {print "   " $1 "  " $2}'
echo "restart to apply."
