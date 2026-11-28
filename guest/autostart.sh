#!/bin/bash
# autostart.sh: dijalankan launchd saat macOS lab boot (LaunchDaemon lab.igpu.autostart, sebagai root).
# Memuat driver iGPU (XgFbMove + XeGfx stage 1..7) lalu guest-desktop-on.sh TANPA menunggu host lewat SSH, supaya
# layar login tidak lama di jalur software. Host (igpu-lab.sh) membaca /var/run/igpu-lab-auto:
#   running            sedang bekerja, host menunggu
#   done               selesai, host tidak memuat apa pun
#   skipped: <sebab>   tidak dikerjakan, host memakai cara lama (SSH)
#   failed: <sebab>    berhenti di tengah, host TIDAK mengulang (lihat log)
# Pengaman: tidak jalan tanpa iGPU (mode jendela), di Safe Mode, kalau ada /Library/XeGfx/lab/autostart-off, kalau
# seseorang sudah login, atau kalau percobaan otomatis sebelumnya tidak pernah selesai (macet/panic): boot itu dilewati
# sekali dan host yang memuat. Log: /Library/XeGfx/lab/autostart.log
PATH=/usr/bin:/bin:/usr/sbin:/sbin
D=/Library/XeGfx/lab; L=$D/autostart.log; S=/var/run/igpu-lab-auto; U=${LAB_USER:-macuser}; P=$D/autostart-pending
mkdir -p "$D"; [ -f "$L" ] && tail -300 "$L" > "$L.tmp" 2>/dev/null && mv -f "$L.tmp" "$L"
st() { echo "$1" > "$S"; echo "$(date '+%F %T') $1" >> "$L"; }
t0=$(date +%s)
[ -e "$D/autostart-off" ] && { st "skipped: autostart-off"; exit 0; }
[ "$(sysctl -n kern.safeboot 2>/dev/null)" = 1 ] && { st "skipped: Safe Mode"; exit 0; }
case " $(sysctl -n kern.bootargs) " in *" -igpunoauto "*) st "skipped: boot-arg -igpunoauto"; exit 0 ;; esac
[ -f "$D/guest-desktop-on.sh" ] || { st "skipped: tidak ada $D/guest-desktop-on.sh"; exit 0; }
found=0; for i in $(seq 1 20); do ioreg -l -w0 -r -c IOPCIDevice | grep -F '"device-id" = <557d0000>' > /dev/null && { found=1; break; }; sleep 1; done
[ $found = 1 ] || { st "skipped: tidak ada iGPU 8086:7d55 (mode jendela)"; exit 0; }
if [ -e "$P" ]; then rm -f "$P"; sync; st "skipped: percobaan otomatis sebelumnya tidak pernah selesai"; exit 0; fi
st running
# keadaan yang sama seperti saat host memuat lewat SSH: WindowServer hidup dan panel sudah di framebuffer XeGfxIntelFB
for i in $(seq 1 90); do pgrep -x WindowServer > /dev/null && break; sleep 1; done
for i in $(seq 1 90); do ioreg -r -c XeGfxIntelFramebuffer -d 2 | grep -F display0 > /dev/null && break; sleep 1; done
cu=$(stat -f %Su /dev/console 2>/dev/null)
case "$cu" in ""|root|_*) ;; *) st "skipped: $cu sudah login"; exit 0 ;; esac
touch "$P"; sync
echo "$(date '+%F %T') mulai memuat ($(( $(date +%s) - t0 )) dtk setelah launchd)" >> "$L"
kmutil load -b org.local.XgFbMove >> "$L" 2>&1
kmutil load -b org.watchthelight.XeGfx >> "$L" 2>&1
kmutil showloaded 2>/dev/null | grep -F 'org.watchthelight.XeGfx (' > /dev/null || { rm -f "$P"; st "failed: XeGfx tidak termuat"; exit 0; }
for s in 1 2 3 4 5 6 7; do
  sync; sysctl debug.xegfx_stage=$s >> "$L" 2>&1; rc=$?
  t=0; while [ "$(sysctl -n debug.xegfx_running 2>/dev/null)" != 0 ] && [ $t -lt 90 ]; do sleep 1; t=$((t + 1)); done
  if [ $rc != 0 ] || [ "$(sysctl -n debug.xegfx_running)" != 0 ] || [ "$(sysctl -n debug.xegfx_stage)" -lt $s ]; then
    rm -f "$P"; st "failed: stage $s (rc $rc, stage $(sysctl -n debug.xegfx_stage))"; exit 0; fi
done
echo "$(date '+%F %T') stage 7 lolos, menjalankan desktop-on" >> "$L"
rm -f /tmp/nvmtl.log
sudo -u "$U" -H bash "$D/guest-desktop-on.sh" > "$D/autostart-desktop-on.log" 2>&1
rm -f "$P"; sync
if grep -q 'desktop-on SELESAI' "$D/autostart-desktop-on.log"; then touch /var/run/igpu-lab-loaded; st done
else st "failed: $(grep 'GAGAL' "$D/autostart-desktop-on.log" | tail -1 | cut -c1-120)"; fi
echo "$(date '+%F %T') total $(( $(date +%s) - t0 )) dtk" >> "$L"
