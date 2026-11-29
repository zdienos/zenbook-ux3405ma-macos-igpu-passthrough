#!/bin/bash
# install-session-files.sh -- VENTURA, dijalankan DI DALAM guest (jendela biasa, tanpa GPU) dari folder staging
# ~/ventura-session-stage. Memasang berkas sisi-guest yang dipakai sesi passthrough. Semuanya TIDAK berbuat apa-apa
# selama kext belum terpasang / iGPU tidak ada: skrip hanya dipanggil host lewat SSH saat sesi, alat hanya dijalankan
# tangan. TIDAK memasang kext (itu ~/metal-stack/phase2/kext-install.sh, dijalankan pengguna) dan TIDAK mengaktifkan
# LaunchDaemon autostart (berkasnya hanya disimpan di /Library/XeGfx/lab/staged, plus penanda autostart-off).
#   bash ~/ventura-session-stage/install-session-files.sh            pasang
#   bash ~/ventura-session-stage/install-session-files.sh status     lihat apa yang sudah ada
#   bash ~/ventura-session-stage/install-session-files.sh autostart on|off|status    (fase 9) muat driver saat boot
set -uo pipefail
S="$(cd "$(dirname "$0")" && pwd)"; D=/Library/XeGfx/lab; T=$HOME/src/XeGfx-build/tools13
PB=/Library/GPUBundles/NVMTLDriver.bundle; PRIV=/Library/XeGfx/metal/NVMTLDriver.bundle
status() {
  for f in "$D/first-step.sh" "$D/guest-desktop-on.sh" "$D/autostart.sh" "$D/autostart-off" "$D/staged/lab.igpu.autostart.plist" \
           /Library/LaunchDaemons/lab.igpu.autostart.plist /usr/local/bin/gfx /usr/local/bin/ringan /usr/local/bin/xgprobe /usr/local/bin/dispmode \
           /usr/local/bin/fps-gaps /usr/local/bin/wscap "$HOME/src/XeGfx-build/mtlprobe/mtlprobe" "$PRIV/Contents/MacOS/NVMTLDriver" \
           "$PRIV/Contents/MacOS/air-runtime/libLLVM.dylib" "$PB/Contents/MacOS/NVMTLDriver"; do
    [ -e "$f" ] && echo "ada    $f" || echo "tidak  $f"
  done
  echo "pmset: $(pmset -g | grep -E '^ (sleep|displaysleep|disksleep|powernap)' | tr -s ' ' | tr '\n' ';')"
  echo "koleksi kext: $(kmutil inspect -a x86_64 -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc 2>/dev/null | awk -F'\t' '$1 ~ /^(org\.watchthelight|org\.local)\./ {printf "%s ", $1}')"
}
[ "${1:-}" = status ] && { status; exit 0; }
# ---- autostart on|off|status (fase 9): driver + desktop GPU dimuat macOS sendiri saat boot (LaunchDaemon). Bukan kext.
#   on   : skrip ke /Library/XeGfx/lab, plist ke /Library/LaunchDaemons, autostart-off + blokir lama dihapus. Berlaku
#          mulai boot berikutnya (daemon TIDAK dijalankan sekarang).
#   off  : autostart-off dibuat (autostart.sh berhenti di baris pertama) dan plist dicabut dari /Library/LaunchDaemons.
LD=/Library/LaunchDaemons/lab.igpu.autostart.plist
autostart_status() {
  echo "LaunchDaemon : $([ -f "$LD" ] && echo terpasang || echo tidak)"
  echo "autostart-off: $([ -e "$D/autostart-off" ] && echo ada || echo tidak)   => autostart $([ -f "$LD" ] && [ ! -e "$D/autostart-off" ] && echo HIDUP || echo MATI)"
  echo "blokir       : $(cat "$D/autostart-blocked" 2>/dev/null || echo tidak)"
  echo "desktop gagal: $(cat "$D/gpu-desktop-failed" 2>/dev/null || echo tidak)"
  echo "boot ini     : $(cat /var/run/igpu-lab-auto 2>/dev/null || echo '(belum ada status)')"
  echo "log terakhir :"; sudo tail -6 "$D/autostart.log" 2>/dev/null | sed 's/^/   /'
}
if [ "${1:-}" = autostart ]; then
  case "${2:-status}" in
    on)
      for f in guest-test.sh guest-desktop-on.sh guest-tools/autostart.sh guest-tools/lab.igpu.autostart.plist; do [ -f "$S/$f" ] || { echo "kurang: $S/$f"; exit 1; }; done
      for f in guest-test.sh guest-desktop-on.sh guest-tools/autostart.sh; do /bin/bash -n "$S/$f" || { echo "sintaks salah: $f; tidak dipasang"; exit 1; }; done
      plutil -lint "$S/guest-tools/lab.igpu.autostart.plist" > /dev/null || { echo "plist rusak; tidak dipasang"; exit 1; }
      sudo mkdir -p "$D"
      for f in guest-test.sh guest-desktop-on.sh guest-tools/autostart.sh; do sudo cp "$S/$f" "$D/.new" && sudo chmod 755 "$D/.new" && sudo mv -f "$D/.new" "$D/$(basename "$f")"; done
      sudo cp "$S/guest-tools/lab.igpu.autostart.plist" "$LD"; sudo chown root:wheel "$LD"; sudo chmod 644 "$LD"
      sudo rm -f "$D/autostart-off" "$D/autostart-blocked" "$D/autostart-pending"
      echo "autostart HIDUP mulai boot berikutnya."; autostart_status ;;
    off)
      sudo mkdir -p "$D"; sudo touch "$D/autostart-off"
      sudo launchctl bootout system/lab.igpu.autostart 2>/dev/null
      sudo rm -f "$LD" "$D/autostart-pending"
      echo "autostart MATI (host memuat driver lewat SSH seperti sebelumnya)."; autostart_status ;;
    status) autostart_status ;;
    *) echo "pakai: $0 autostart on|off|status"; exit 2 ;;
  esac
  exit 0
fi
[ -d "$PB" ] || { echo "plugin $PB belum ada (7-install-test.sh)"; exit 1; }
for f in first-step.sh guest-desktop-on.sh guest-tools/autostart.sh guest-tools/gfx guest-tools/ringan guest-tools/lab.igpu.autostart.plist; do [ -f "$S/$f" ] || { echo "kurang: $S/$f"; exit 1; }; done
for f in mtlprobe xgprobe dispmode fps-gaps wscap; do [ -x "$T/$f" ] || { echo "kurang: $T/$f (phase2/tools13.sh)"; exit 1; }; done
sudo mkdir -p "$D/staged" /usr/local/bin /Library/XeGfx/desktop "$HOME/src/XeGfx-build/mtlprobe"
sudo chown "$(id -un)" "$HOME/src/XeGfx-build/mtlprobe"
# skrip sesi (host juga mengirim ulang versi terbarunya tiap sesi)
for f in first-step.sh guest-test.sh guest-desktop-on.sh guest-tools/autostart.sh; do sudo cp "$S/$f" "$D/$(basename "$f")"; sudo chmod 755 "$D/$(basename "$f")"; done
# autostart: disimpan saja, TIDAK dipasang ke /Library/LaunchDaemons; penanda autostart-off membuat autostart.sh berhenti
# di baris pertama kalau suatu saat dipasang tanpa sengaja
sudo cp "$S/guest-tools/lab.igpu.autostart.plist" "$D/staged/"
# fase 9: keadaan autostart tidak diubah oleh pemasangan biasa; hanya `autostart on|off` yang mengubahnya
if [ -e /Library/LaunchDaemons/lab.igpu.autostart.plist ]; then echo "autostart: LaunchDaemon terpasang (keadaan tidak diubah)"; else sudo touch "$D/autostart-off"; fi
# alat
for f in gfx ringan; do sudo cp "$S/guest-tools/$f" /usr/local/bin/$f; sudo chmod 755 /usr/local/bin/$f; done
for f in xgprobe dispmode fps-gaps wscap; do sudo cp "$T/$f" /usr/local/bin/$f; sudo chmod 755 /usr/local/bin/$f; done
cp "$T/mtlprobe" "$HOME/src/XeGfx-build/mtlprobe/mtlprobe"
# salinan privat plugin untuk mtlprobe (NM_TEST_PLUGIN), termasuk air-runtime
sudo rm -rf "$PRIV"; sudo mkdir -p "$(dirname "$PRIV")"; sudo ditto --norsrc --noextattr "$PB" "$PRIV"
sudo codesign -s - -f "$PRIV" > /dev/null 2>&1; sudo chown -R root:wheel /Library/XeGfx/metal; sudo chmod -R u=rwX,go=rX /Library/XeGfx/metal; sudo chmod 755 /Library/XeGfx
# seperti guest lab: jangan tidur selama sesi
sudo pmset -a sleep 0 disksleep 0 powernap 0 displaysleep 0
echo "== terpasang =="; status
echo "Belum dikerjakan skrip ini (sengaja): pemasangan kext (kext-install.sh) dan LaunchDaemon autostart."
