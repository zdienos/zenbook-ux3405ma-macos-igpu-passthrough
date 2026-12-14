#!/bin/bash
# Bangun XeGfxIntelFB 0.10.10-lab (0.10.9 + tinjauan #24: port AUX dari DDI yang menyala, OUI setelah cek 0x701, tulis DPCD hanya dengan -xeintelfbdpcdw) (0.10.8 + uji kursor PR #25: NVRAM xeintelfb-curtest, baris "hw cursor off" lama) (0.9.7 samwu + kursor 0.10 upstream + coba-ulang lab) dan pasang ke AuxKC.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
P=$HOME/src/xeintelfb-lab; VER=0.10.10; NAME=XeGfxIntelFB; ID=org.watchthelight.XeGfxIntelFB
B=$HOME/src/XeGfx-build/kexts-lab; k="$B/XeGfxIntelFB/XeGfxIntelFB.kext"
kmutil showloaded 2>/dev/null | grep -q 'org.watchthelight.XeGfx ' && { echo "XeGfx termuat: jangan bangun di boot ini"; exit 1; }
OUTROOT="$B" bash "$P/build/build_xegfxintelfb.sh"
[ -f "$k/Contents/MacOS/XeGfxIntelFB" ]
plutil -replace CFBundleVersion -string $VER "$k/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string $VER "$k/Contents/Info.plist"
for s in 'boot vram: console' 'backlight: handler on' 'firmware framebuffer' 'VBL: from pipe' 'hw cursor waiting' 'aux backlight: Intel nits' 'backlight: offered display' 'hw cursor test: %s set' 'hw cursor off: display not as the GOP left it' 'source OUI already Intel' 'writes need -xeintelfbdpcdw'; do
  strings "$k/Contents/MacOS/XeGfxIntelFB" | grep "$s" > /dev/null || { echo "biner tidak memuat: $s"; exit 1; }; done
plutil -replace IOKitPersonalities.XeGfxIntelFramebuffer.IOPCIMatch -string "0x7d558086 0x7d678086" "$k/Contents/Info.plist"   # 7d55 = Meteor Lake 155H (seperti 0.9.7 samwu)
KP=IOKitPersonalities.XeGfxBacklight
plutil -insert "$KP" -dictionary "$k/Contents/Info.plist"
plutil -insert "$KP.CFBundleIdentifier" -string $ID "$k/Contents/Info.plist"
plutil -insert "$KP.IOClass" -string XeGfxBacklight "$k/Contents/Info.plist"
plutil -insert "$KP.IOProviderClass" -string IOACPIPlatformDevice "$k/Contents/Info.plist"
plutil -insert "$KP.IONameMatch" -string APP0002 "$k/Contents/Info.plist"
plutil -insert "$KP.IOProbeScore" -integer 1000 "$k/Contents/Info.plist"
codesign -s - -f "$k"
echo "== beda Info.plist dengan yang terpasang =="; diff <(plutil -p /Library/Extensions/$NAME.kext/Contents/Info.plist) <(plutil -p "$k/Contents/Info.plist") || true
[ "${1:-}" = install ] || { echo "BANGUN OK (tanpa pasang)"; exit 0; }

EXT=/Library/Extensions; KC=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
KB=/System/Library/KernelCollections/BootKernelExtensions.kc; KS=/System/Library/KernelCollections/SystemKernelExtensions.kc
K=/System/Library/Kernels/kernel; KARG=(--allow-missing-kdk); [ -f "$K" ] && KARG+=(--kernel "$K")
BK=/Library/XeGfx/backup-xegfxintelfb-$(date +%Y%m%d-%H%M%S); sudo mkdir -p "$BK"
sudo cp -p "$KC" "$BK/"; sudo ditto --norsrc --noextattr "$EXT/$NAME.kext" "$BK/$NAME.kext"
OLD=$(kmutil inspect -a x86_64 -A "$KC" 2>/dev/null | awk -F'\t' '$1 ~ /^[a-z]+\.[A-Za-z0-9.-]+$/ {print $1}')
[ -n "$OLD" ] || { echo "tidak bisa membaca koleksi sekarang"; exit 1; }
restore() { sudo rm -rf "$EXT/$NAME.kext"; sudo ditto --norsrc --noextattr "$BK/$NAME.kext" "$EXT/$NAME.kext"; echo "GAGAL: kext lama dikembalikan, koleksi tidak diganti"; exit 1; }
sudo rm -rf "$EXT/$NAME.kext"; sudo ditto --norsrc --noextattr "$k" "$EXT/$NAME.kext"
sudo chown -R root:wheel "$EXT/$NAME.kext"; sudo chmod -R 755 "$EXT/$NAME.kext"
NEW="$KC.lab-new"; sudo rm -f "$NEW"
REPOS=(--repository "$EXT"); [ -d /Library/Apple/System/Library/Extensions ] && REPOS+=(--repository /Library/Apple/System/Library/Extensions)
sudo kmutil create -n aux --volume-root / "${KARG[@]}" -B "$KB" -S "$KS" "${REPOS[@]}" -A "$NEW" -z > /tmp/kmutil-lab.log 2>&1 || { grep -i -E 'error|unresolved|symbol' /tmp/kmutil-lab.log | head -20; restore; }
INS=$(kmutil inspect -a x86_64 -A "$NEW" 2>/dev/null) || restore
for b in $OLD; do printf '%s\n' "$INS" | grep "^$b[[:space:]]" > /dev/null || { echo "$b hilang dari koleksi baru"; restore; }; done
printf '%s\n' "$INS" | awk -F'\t' -v id="$ID" -v v="$VER" '$1 == id && $2 == v {f=1} END {exit !f}' || { echo "koleksi baru tidak memuat $NAME $VER"; restore; }
sudo mv -f "$NEW" "$KC"; sudo kcditto > /tmp/kcditto-lab.log 2>&1 || true; sync
echo "TERPASANG: $NAME $VER. Cadangan: $BK"
echo "Batal: sudo cp -p $BK/AuxiliaryKernelExtensions.kc $KC && sudo rm -rf $EXT/$NAME.kext && sudo ditto $BK/$NAME.kext $EXT/$NAME.kext && sudo kcditto"
