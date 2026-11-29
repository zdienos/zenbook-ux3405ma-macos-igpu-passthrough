#!/bin/bash
# VENTURA: salinan lab/guest-test.sh + satu langkah (XgCompat13). Dijalankan DI DALAM macOS lewat SSH oleh igpu-ventura.sh (stdin -> bash -s).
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
# VENTURA: XeGfx.kext 0.0.48 (biner macOS 15) butuh _PE_parse_boot_arg_str dari XgCompat13.kext; dimuat dulu secara eksplisit
echo "== memuat XgCompat13 (Ventura) =="
# hanya XgCompat13 >= 1.2.0 (1.0.0 panic di stage 4, 1.1.0 tidak menyentuh halaman) dan XeGfx yang diarahkan ke pembungkusnya
cv=$(kmutil inspect -a x86_64 -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc 2>/dev/null | awk -F'\t' '$1 == "org.local.XgCompat13" {print $2}')
case "$cv" in 1.0.*|1.1.*|"") echo "XgCompat13 '$cv' di koleksi: bukan 1.2.0+. XeGfx TIDAK dimuat, berhenti."; exit 1 ;; esac
nm -u /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx 2>/dev/null | grep -q XgCompat13MemDescr || { echo "XeGfx.kext belum diarahkan ke pembungkus XgCompat13. Berhenti."; exit 1; }
sudo kmutil load -b org.local.XgCompat13; echo "kmutil rc=$?"
st=$(sysctl -n debug.xgcompat13_selftest 2>&1 | sed 's/ *$//'); echo "selftest: $st"
case "$st" in "v1.2.0 PASS "*"wrapper(prefault="*"): 1 1 1 1 1 1 1 1 1 | data 9/9 | under lock: 9 pages written with preemption disabled") ;;
  *) echo "uji-diri XgCompat13 TIDAK lolos. XeGfx TIDAK dimuat, berhenti."; exit 1 ;; esac
# resolusi HiDPI (1440x900 di panel 2880x1800) baru bisa dipilih kalau WindowServer mengizinkan mode berskala; dibaca saat
# WindowServer start, jadi dipasang sebelum guest-desktop-on.sh me-restart-nya. Sekali saja; sama dengan guest lab.
[ "$(defaults read /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled 2>/dev/null)" = 1 ] || sudo defaults write /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled -bool true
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
  sudo rm -f /tmp/nvmtl.log; sudo touch /tmp/nvmtl.log; sudo chmod 666 /tmp/nvmtl.log   # bisa ditulis semua proses (lihat guest-desktop-on.sh)
  echo "-- mtlprobe:"; sync
  rm -f /tmp/mtlprobe.out /tmp/mtlprobe.rc
  ( NM_TEST_PLUGIN="$PL" "$B" > /tmp/mtlprobe.out 2>&1; echo $? > /tmp/mtlprobe.rc ) &
  t=0; while [ ! -f /tmp/mtlprobe.rc ] && [ $t -lt 120 ]; do sleep 1; t=$((t+1)); done
  [ -f /tmp/mtlprobe.rc ] || { echo "mtlprobe macet >120s, dihentikan"; pkill -9 -x mtlprobe; }
  txt < /tmp/mtlprobe.out | tail -60
  mrc=$(cat /tmp/mtlprobe.rc 2>/dev/null || echo macet)
  # VENTURA: gerbang sebelum desktop dipindah ke GPU. Host (igpu-ventura.sh) hanya menjalankan guest-desktop-on.sh
  # kalau BARIS TERAKHIR skrip ini persis "GERBANG-DESKTOP: LOLOS" (fase 8; dulu host mencari "mtlprobe exit 0" di mana
  # saja, dan baris "gpupass: mtlprobe exit 0, ..." ikut cocok walau gerbangnya gagal).
  gp=dilewati
  if [ "$mrc" = 0 ]; then
    echo "-- gpupass (pipeline CoreDisplay dari metallib sistem):"; sync
    # VENTURA: probe GPU-pass milik plugin (NVMTLDevice.m nvmtlProbeGPUPass, dinyalakan berkas penanda): menerjemahkan
    # default.metallib CoreDisplay milik macOS INI dan membangun tiga pipeline yang dipakai WindowServer (GPUPass,
    # ColorFill, TextureCopy) di GPU, di dalam mtlprobe (proses biasa). Di Sequoia, pipeline nil di sini = WindowServer
    # crash-loop (2 Nov). Cache terjemahan kosong supaya benar-benar diterjemahkan ulang.
    gpupass() {
      local c; c=$(mktemp -d /tmp/nvmtl-probe.XXXXXX); mkdir -p "$c/aircache"
      sudo touch /Library/GPUBundles/nvmtl-gpupass-probe
      ( NVMTL_LOG_PATH="$c/nvmtl.log" NVMTL_AIRCACHE="$c/aircache" NM_TEST_PLUGIN="$PL" "$B" > "$c/mtlprobe.out" 2>&1; echo $? > "$c/rc" ) &
      local t=0; while [ ! -f "$c/rc" ] && [ $t -lt 120 ]; do sleep 1; t=$((t+1)); done
      [ -f "$c/rc" ] || { pkill -9 -x mtlprobe; echo macet > "$c/rc"; }
      sudo rm -f /Library/GPUBundles/nvmtl-gpupass-probe
      grep -E "bitcode reader|air-opt|gpupass probe|translation produced nothing" "$c/nvmtl.log" 2>/dev/null | sed -E 's/^pid [0-9]+ NVMTL: +//' | cut -c1-200 | head -16
      echo "gpupass: mtlprobe exit $(cat "$c/rc"), $(ls "$c/aircache" 2>/dev/null | wc -l | tr -d ' ') shader diterjemahkan, $(grep -c 'gpupass probe: .*PIPELINE BUILT' "$c/nvmtl.log" 2>/dev/null) dari 3 pipeline terbangun"
      local gp1=1
      [ "$(cat "$c/rc")" = 0 ] && [ "$(grep -c 'gpupass probe: .*PIPELINE BUILT' "$c/nvmtl.log" 2>/dev/null)" -ge 3 ] \
        && ! grep -E 'gpupass probe: .*(FAILED|NO |no |cannot)|translation produced nothing' "$c/nvmtl.log" > /dev/null 2>&1 && gp1=0
      # VENTURA (sesi 5): gerbang di atas lolos padahal WindowServer tidak bisa menggambar: draw bertekstur pertamanya
      # meminta fungsi TERSPESIALISASI dari shader uber QuartzCore (newFunctionWithName:constantValues:) dan itu gagal
      # diterjemahkan. caprobe melakukan hal yang sama di proses biasa, lewat plugin yang sama, di GPU.
      local CAP=$HOME/src/XeGfx-build/mtlprobe/caprobe cr=tidak-ada
      if [ -x "$CAP" ]; then
        ( NVMTL_ENABLE=1 CAPROBE_ONLY="fixed_frag_" NVMTL_LOG_PATH="$c/nvmtl-caprobe.log" NVMTL_AIRCACHE="$c/aircache" NM_TEST_PLUGIN="$PL" "$CAP" > "$c/caprobe.out" 2>&1; echo $? > "$c/crc" ) &
        t=0; while [ ! -f "$c/crc" ] && [ $t -lt 100 ]; do sleep 1; t=$((t+1)); done
        [ -f "$c/crc" ] || { pkill -9 -x caprobe; echo macet > "$c/crc"; }
        cr=$(cat "$c/crc"); grep -E 'FAIL|nil|caprobe: [0-9]+ created|no NMXAccel|gave no device' "$c/caprobe.out" | cut -c1-260 | head -14
        grep -E 'unsupported|native emitter|FAILED|allow-listed|NVK did not' "$c/nvmtl-caprobe.log" 2>/dev/null | sed -E 's/^pid [0-9]+ NVMTL: +//' | cut -c1-220 | sort | uniq -c | sort -rn | head -6
      fi
      # fase 8: caprobe belum pernah lolos di GPU sungguhan, jadi hasilnya INFORMASI saja dan tidak ikut menentukan gerbang
      # (gerbang = mtlprobe + tiga pipeline CoreDisplay, dua-duanya terbukti di GPU).
      echo "caprobe INFORMASI (bukan gerbang; fungsi QuartzCore terspesialisasi, hanya fixed_frag_*): exit $cr -- $(grep -E 'caprobe: [0-9]+ created' "$c/caprobe.out" 2>/dev/null | sed 's/caprobe: //')"
      [ $gp1 = 0 ]
    }
    if gpupass; then gp=ok; else gp=GAGAL; fi
  fi
  if [ "$mrc" = 0 ] && [ "$gp" != ok ]; then echo "mtlprobe lolos TETAPI gpupass $gp: desktop TIDAK akan dipindah ke GPU (mtlprobe sendiri keluar 0)"
  else echo "mtlprobe exit $mrc (0 = compute + draw Metal terverifikasi di GPU Intel); gpupass $gp"; fi
  if [ "$mrc" = 0 ] && [ "$gp" = ok ]; then GERBANG="LOLOS"; else GERBANG="GAGAL (mtlprobe exit $mrc, gpupass $gp)"; fi
  echo "-- /tmp/nvmtl.log:"; tail -40 /tmp/nvmtl.log 2>/dev/null | txt
else
  echo "Metal dilewati: stage=$(sysctl -n debug.xegfx_stage), mtlprobe $([ -x "$B" ] && echo ada || echo TIDAK ADA)"
  GERBANG="GAGAL (Metal dilewati)"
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
# VENTURA fase 8: satu-satunya baris yang dibaca host sebagai gerbang (cocok persis, seluruh baris). Skrip yang berhenti
# lebih awal tidak mencetaknya = gerbang gagal.
echo "GERBANG-DESKTOP: ${GERBANG:-GAGAL (tidak ditentukan)}"
