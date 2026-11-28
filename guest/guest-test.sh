#!/bin/bash
# Dijalankan DI DALAM macOS lewat SSH oleh igpu-lab.sh (stdin -> bash -s).
# Memuat XeGfx lalu menjalankan stage 1..MAX_STAGE satu per satu.
# Kalau guest panic di tengah jalan, keluaran driver tetap ada di serial.log (host).
MAX_STAGE=7          # 1 shim, 2 probe GPU, 3 newbus/DMA, 4 init drm+i915, 5-6 lanjutan, 7 serahkan GPU ke XeGfxAccel
STAGE_WAIT=90        # detik; driver sendiri panic kalau satu stage > debug.xegfx_wdog (60s)
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
txt() { tr -cd '\11\12\15\40-\176'; }
results() { sudo sysctl -b debug.xegfx_results 2>/dev/null | od -An -v -t d4 | tr -s ' \n' ' '; }

echo "== sistem =="; sw_vers | tr '\n' ' '; echo; nvram boot-args; csrutil status | head -1
echo "== perangkat PCI Intel kelas display (IORegistry) =="
ioreg -l -w0 -r -c IOPCIDevice | awk '
  /\+-o / {name=$0; v=0; d=""; c=0}
  /"vendor-id" = <86800000>/ {v=1}
  /"device-id" = /          {d=$0}
  /"class-code" = <0000(00|80)03>/ {c=1}
  /"IOName" = / { if (v && c && !p[name]++) { print name; print d; print $0 } }' | cut -c1-200
ioreg -l -w0 -r -c IOPCIDevice | grep -E '"(device-id|vendor-id|class-code|IOName|pcidebug)" = ' | paste - - - - - 2>/dev/null | grep -i '86800000' | grep -iE '557d|class-code" = <00000003>|class-code" = <00800003>' | cut -c1-300
echo "== system_profiler =="; system_profiler SPDisplaysDataType 2>&1 | head -40

rm -f /tmp/xegfx-log.old /tmp/xegfx-log.new; touch /tmp/xegfx-log.old
echo "== memindahkan framebuffer boot keluar dari area atas GGTT (XgFbMove lab) =="
sudo kmutil load -b org.local.XgFbMove; echo "kmutil rc=$?"
ioreg -l -w0 -r -c IOPCIDevice | grep -o '"xgfbmove-result" = "[^"]*"' | head -1
sudo dmesg | grep -i xgfbmove | tail -2 | cut -c1-300
echo "== memuat XeGfx =="
sudo kmutil load -b org.watchthelight.XeGfx; echo "kmutil rc=$?"
kmutil showloaded 2>/dev/null | grep -i watchthelight || { echo "XeGfx TIDAK termuat, berhenti."; exit 1; }
sysctl debug.xegfx_env debug.xegfx_wdog

for s in $(seq 1 "$MAX_STAGE"); do
  echo; echo "================ STAGE $s ================"
  sync
  sudo sysctl debug.xegfx_stage="$s"; rc=$?
  t=0; while [ "$(sysctl -n debug.xegfx_running 2>/dev/null)" != 0 ] && [ $t -lt "$STAGE_WAIT" ]; do sleep 1; t=$((t+1)); done
  echo "rc=$rc tunggu=${t}s $(sysctl debug.xegfx_running debug.xegfx_progress | tr '\n' ' ')"
  echo "-- results s0..s7:$(results)"
  sudo sysctl -b debug.xegfx_log | txt > /tmp/xegfx-log.new
  echo "-- log baru:"; diff /tmp/xegfx-log.old /tmp/xegfx-log.new 2>/dev/null | sed -n 's/^> //p' | tail -150; cp /tmp/xegfx-log.new /tmp/xegfx-log.old
  if [ "$s" = 2 ]; then echo "-- XeGfxProbe:"; ioreg -l -w0 | grep -E '"XeGfxProbe"|"xegfx-' | cut -c1-3000; fi
  [ $rc = 0 ] || { echo "stage $s ditolak, berhenti."; break; }
  [ "$(sysctl -n debug.xegfx_running)" = 0 ] || { echo "stage $s belum selesai setelah ${STAGE_WAIT}s, berhenti."; break; }
  [ "$(sysctl -n debug.xegfx_stage)" -ge "$s" ] || { echo "stage $s GAGAL (stage tetap $(sysctl -n debug.xegfx_stage)), berhenti."; break; }
done

echo; echo "================ METAL ================"
PL=/Library/XeGfx/metal/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver
B=$HOME/src/XeGfx-build/mtlprobe/mtlprobe
echo "-- kext:"; kmutil showloaded 2>/dev/null | grep -i watchthelight | awk '{print $6,$7}'
echo "-- NMXAccel:"; ioreg -r -c NMXAccel -d 1 | grep -E 'NMXAccel|IOClass|"model"|VRAM' | head -8
if [ "$(sysctl -n debug.xegfx_stage)" = 7 ] && ioreg -r -c NMXAccel -d 1 | grep NMXAccel >/dev/null && [ -x "$B" ]; then
  rm -f /tmp/nvmtl.log
  echo "-- mtlprobe:"; sync
  rm -f /tmp/mtlprobe.out /tmp/mtlprobe.rc
  ( NM_TEST_PLUGIN="$PL" "$B" > /tmp/mtlprobe.out 2>&1; echo $? > /tmp/mtlprobe.rc ) &
  t=0; while [ ! -f /tmp/mtlprobe.rc ] && [ $t -lt 120 ]; do sleep 1; t=$((t+1)); done
  [ -f /tmp/mtlprobe.rc ] || { echo "mtlprobe macet >120s, dihentikan"; pkill -9 -x mtlprobe; }
  txt < /tmp/mtlprobe.out | tail -60
  echo "mtlprobe exit $(cat /tmp/mtlprobe.rc 2>/dev/null || echo macet) (0 = compute + draw Metal terverifikasi di GPU Intel)"
  echo "-- /tmp/nvmtl.log:"; tail -40 /tmp/nvmtl.log 2>/dev/null | txt
else
  echo "Metal dilewati: stage=$(sysctl -n debug.xegfx_stage), mtlprobe $([ -x "$B" ] && echo ada || echo TIDAK ADA)"
fi

echo; echo "================ LAYAR ================"
echo "-- WindowServer: $(pgrep -x WindowServer >/dev/null && echo jalan || echo TIDAK jalan), loginwindow: $(pgrep -x loginwindow >/dev/null && echo jalan || echo TIDAK jalan)"
echo "-- framebuffer di IORegistry:"; ioreg -l -w0 | grep -E '\+-o .*(Framebuffer|NDRV|AppleDisplay|AppleBacklightDisplay|UEFIGraphics)' | cut -c1-160 | head -12
echo "-- video boot (PE_Video):"; ioreg -l -w0 -p IODeviceTree -n chosen 2>/dev/null | grep -iE 'video|boot-fb|IOFB' | cut -c1-200 | head -5
sudo dmesg | grep -iE 'PE_Video|video console|IONDRV|IOFramebuffer|GFX0|IGPU' | head -12 | cut -c1-220
system_profiler SPDisplaysDataType 2>&1 | grep -E 'Chipset|Type:|Resolution|Device ID|Vendor|Kernel Extension|Metal|Main Display|Online|Display Type' | cut -c1-120
echo; echo "== sysctl akhir =="; sysctl debug 2>/dev/null | grep xegfx | cut -c1-300
echo "== dmesg (xegfx/i915/drm) =="; sudo dmesg | grep -iE 'xegfx|i915|drm|guc' | tail -80 | cut -c1-300
echo "== SELESAI guest-test =="
