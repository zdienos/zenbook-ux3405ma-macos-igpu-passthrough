#!/bin/bash
# VENTURA autostart.sh (fase 9): dijalankan launchd saat macOS 13 boot (LaunchDaemon lab.igpu.autostart, sebagai root).
# Turunan lab/guest-tools/autostart.sh, tetapi TIDAK memuat driver sendiri: ia menjalankan skrip yang sama dengan
# jalur host (SSH) -- guest-test.sh (XgCompat13 >= 1.2.0 + uji-diri, XgFbMove, XeGfx, stage 1..7, mtlprobe, gerbang
# tiga pipeline CoreDisplay; baris terakhir "GERBANG-DESKTOP: LOLOS") lalu guest-desktop-on.sh (dengan penjaga
# crash-loop yang me-reboot guest ke jalur CPU) -- supaya layar login tidak menunggu host. Satu kode, dua pemanggil.
# Host (igpu-ventura.sh load_guest) membaca /var/run/igpu-lab-auto:
#   running            sedang bekerja, host menunggu (sampai ~3 menit)
#   done               selesai, host tidak memuat apa pun (/var/run/igpu-lab-loaded juga dibuat)
#   skipped: <sebab>   tidak dikerjakan, host memakai jalur SSH
#   failed: <sebab>    berhenti di tengah, host TIDAK mengulang (lihat log)
# Pengaman (semuanya berakhir di layar login CPU dengan SSH hidup; skrip ini tidak pernah me-reboot):
#   - tidak jalan tanpa iGPU (mode jendela), di Safe Mode, dengan boot-arg -igpunoauto, kalau ada autostart-off, atau
#     kalau seseorang sudah login;
#   - gpu-desktop-failed (ditulis penjaga sebelum me-reboot): dilewati; host menghapusnya di awal sesi baru;
#   - autostart-blocked: percobaan otomatis sebelumnya gagal, macet, atau tidak pernah selesai (panic). Selama berkas
#     itu ada TIDAK ada percobaan otomatis lagi, berapa kali pun guest boot. Hanya host yang menghapusnya, di awal sesi
#     baru, dan hanya kalau berkas itu bukan dari boot ini (/var/run/igpu-lab-autoblock-new) -- jadi setelah satu
#     kegagalan paling sedikit satu sesi penuh berjalan lewat host sebelum autostart dicoba lagi;
#   - tiap tahap punya batas waktu sendiri.
# Log: /Library/XeGfx/lab/autostart.log, autostart-test.log (keluaran guest-test.sh), autostart-desktop-on.log
PATH=/usr/bin:/bin:/usr/sbin:/sbin
D=/Library/XeGfx/lab; L=$D/autostart.log; S=/var/run/igpu-lab-auto; U=${LAB_USER:-macuser}; P=$D/autostart-pending
BL=$D/autostart-blocked; FM=$D/gpu-desktop-failed
mkdir -p "$D"; [ -f "$L" ] && tail -300 "$L" > "$L.tmp" 2>/dev/null && mv -f "$L.tmp" "$L"
st() { echo "$1" > "$S"; echo "$(date '+%F %T') $1" >> "$L"; }
block() { echo "$(date '+%F %T') $1" > "$BL"; touch /var/run/igpu-lab-autoblock-new; sync; }
# run_limited <detik> <berkas keluaran> <skrip>: skrip dijalankan sebagai $U; 0 = selesai, 124 = melewati batas (dihentikan)
killtree() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do killtree "$c" "$2"; done; kill -"$2" "$1" 2>/dev/null; }
run_limited() {
  local lim=$1 out=$2 scr=$3 t=0 pid
  sudo -u "$U" -H /bin/bash "$scr" > "$out" 2>&1 &
  pid=$!
  while kill -0 $pid 2>/dev/null && [ $t -lt "$lim" ]; do sleep 1; t=$((t + 1)); done
  if kill -0 $pid 2>/dev/null; then killtree $pid TERM; sleep 1; killtree $pid KILL; return 124; fi
  wait $pid 2>/dev/null; return 0
}
t0=$(date +%s)
# Shut Down / Restart saat skrip ini masih bekerja: launchd mengirim TERM. Itu bukan macet dan bukan panic, jadi penanda
# pending dibuang (tanpa blokir) dan skrip langsung keluar supaya shutdown tidak menunggu.
trap 'rm -f "$P"; st "failed: dihentikan (TERM: shutdown/restart saat autostart bekerja)"; exit 0' TERM
[ -e "$D/autostart-off" ] && { st "skipped: autostart-off"; exit 0; }
[ "$(sysctl -n kern.safeboot 2>/dev/null)" = 1 ] && { st "skipped: Safe Mode"; exit 0; }
case " $(sysctl -n kern.bootargs) " in *" -igpunoauto "*) st "skipped: boot-arg -igpunoauto"; exit 0 ;; esac
for f in guest-test.sh guest-desktop-on.sh; do [ -f "$D/$f" ] || { st "skipped: tidak ada $D/$f"; exit 0; }; done
# perangkat PCI sudah terdaftar jauh sebelum launchd menjalankan daemon; 5 kali cukup (lab: 20), supaya di mode jendela
# daemon selesai dalam beberapa detik
found=0; for i in $(seq 1 5); do ioreg -l -w0 -r -c IOPCIDevice | grep -F '"device-id" = <557d0000>' > /dev/null && { found=1; break; }; sleep 1; done
[ $found = 1 ] || { st "skipped: tidak ada iGPU 8086:7d55 (mode jendela)"; exit 0; }
# penjaga crash-loop me-reboot guest saat guest-desktop-on.sh mungkin belum selesai: penanda pending dari boot itu bukan macet
[ -e "$FM" ] && { rm -f "$P"; st "skipped: gpu-desktop-failed ($(head -1 "$FM" | cut -c1-90))"; exit 0; }
if [ -e "$P" ]; then rm -f "$P"; block "percobaan otomatis sebelumnya tidak pernah selesai (macet/panic)"; st "skipped: percobaan otomatis sebelumnya tidak pernah selesai; diblokir sampai sesi baru"; exit 0; fi
[ -e "$BL" ] && { st "skipped: autostart-blocked ($(head -1 "$BL" | cut -c1-90))"; exit 0; }
st running
# keadaan yang sama seperti saat host memuat lewat SSH: WindowServer hidup dan panel sudah di framebuffer XeGfxIntelFB
for i in $(seq 1 90); do pgrep -x WindowServer > /dev/null && break; sleep 1; done
for i in $(seq 1 90); do ioreg -r -c XeGfxIntelFramebuffer -d 2 | grep -F display0 > /dev/null && break; sleep 1; done
cu=$(stat -f %Su /dev/console 2>/dev/null)
case "$cu" in ""|root|_*) ;; *) st "skipped: $cu sudah login"; exit 0 ;; esac
touch "$P"; sync
echo "$(date '+%F %T') mulai memuat ($(( $(date +%s) - t0 )) dtk setelah launchd)" >> "$L"
# bisa ditulis semua proses (WindowServer menambah barisnya sendiri); guest-test.sh melakukan hal yang sama lewat sudo
rm -f /tmp/nvmtl.log; touch /tmp/nvmtl.log; chmod 666 /tmp/nvmtl.log
run_limited 240 "$D/autostart-test.log" "$D/guest-test.sh"; rc=$?
g=$(grep -a '^GERBANG-DESKTOP: ' "$D/autostart-test.log" | tail -1)
echo "$(date '+%F %T') guest-test.sh rc $rc; $(grep -a 'results s0' "$D/autostart-test.log" | tail -1 | tr -s ' '); ${g:-tanpa baris gerbang}" >> "$L"
if [ $rc != 0 ] || ! grep -qax 'GERBANG-DESKTOP: LOLOS' "$D/autostart-test.log"; then
  rm -f "$P"; block "guest-test.sh: rc $rc, ${g:-tanpa baris gerbang}"
  st "failed: guest-test.sh (rc $rc; ${g:-tanpa baris gerbang}); desktop tetap di CPU"; exit 0
fi
run_limited 150 "$D/autostart-desktop-on.log" "$D/guest-desktop-on.sh"; rc=$?
rm -f "$P"; sync
if [ $rc = 0 ] && grep -q 'desktop-on SELESAI' "$D/autostart-desktop-on.log"; then touch /var/run/igpu-lab-loaded; st done
else block "guest-desktop-on.sh: rc $rc, $(grep -a 'GAGAL' "$D/autostart-desktop-on.log" | tail -1 | cut -c1-120)"
  st "failed: guest-desktop-on.sh (rc $rc) $(grep -a 'GAGAL' "$D/autostart-desktop-on.log" | tail -1 | cut -c1-120)"; fi
echo "$(date '+%F %T') total $(( $(date +%s) - t0 )) dtk" >> "$L"
