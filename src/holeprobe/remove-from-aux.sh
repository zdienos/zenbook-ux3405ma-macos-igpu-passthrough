#!/bin/bash
set -u
sudo kmutil unload -b org.local.XgHoleProbe 2>&1 | tail -1
EXT=/Library/Extensions; KC=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
KB=/System/Library/KernelCollections/BootKernelExtensions.kc; KS=/System/Library/KernelCollections/SystemKernelExtensions.kc
K=/System/Library/Kernels/kernel; KARG=(--allow-missing-kdk); [ -f "$K" ] && KARG+=(--kernel "$K")
BK=/Library/XeGfx/backup-holeprobe-$(date +%Y%m%d-%H%M%S); sudo mkdir -p "$BK"; sudo cp -p "$KC" "$BK/"
[ -d $EXT/XgHoleProbe.kext ] && sudo ditto --norsrc --noextattr $EXT/XgHoleProbe.kext "$BK/XgHoleProbe.kext"
OLD=$(kmutil inspect -a x86_64 -A "$KC" 2>/dev/null | awk -F'\t' '$1 ~ /^[a-z]+\.[A-Za-z0-9.-]+$/ {print $1}' | grep -v XgHoleProbe)
[ -n "$OLD" ] || { echo "koleksi tak terbaca"; exit 1; }
sudo rm -rf $EXT/XgHoleProbe.kext
REPOS=(--repository "$EXT"); [ -d /Library/Apple/System/Library/Extensions ] && REPOS+=(--repository /Library/Apple/System/Library/Extensions)
NEW="$KC.lab-new"; sudo rm -f "$NEW"
put_back() { sudo rm -f "$NEW"; [ -d "$BK/XgHoleProbe.kext" ] && sudo ditto --norsrc --noextattr "$BK/XgHoleProbe.kext" $EXT/XgHoleProbe.kext; echo "TIDAK DIGANTI: $1"; exit 1; }
sudo kmutil create -n aux --volume-root / "${KARG[@]}" -B "$KB" -S "$KS" "${REPOS[@]}" -A "$NEW" -z > /tmp/kmutil-hp.log 2>&1 || put_back kmutil
INS=$(kmutil inspect -a x86_64 -A "$NEW" 2>/dev/null) || put_back inspect
for b in $OLD; do printf '%s\n' "$INS" | grep -q "^$b[[:space:]]" || put_back "hilang $b"; done
printf '%s\n' "$INS" | grep -q XgHoleProbe && put_back "probe masih ada"
sudo mv -f "$NEW" "$KC"; sudo kcditto >/dev/null 2>&1 || true; sync; echo "KOLEKSI DIGANTI (cadangan $BK)"
kmutil inspect -a x86_64 -A "$KC" 2>/dev/null | awk -F'\t' '$1 ~ /^(org|com)\./ {print "  " $1, $2}'
sudo nvram xeintelfb-curtest=1 && echo "nvram: $(nvram xeintelfb-curtest)"
