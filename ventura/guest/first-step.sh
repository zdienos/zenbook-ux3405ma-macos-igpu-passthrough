#!/bin/bash
# first-step.sh <langkah> -- VENTURA, sesi pertama (mode `first` di igpu-ventura.sh). Dijalankan DI DALAM macOS lewat SSH,
# SATU langkah per panggilan, supaya kalau guest panic di tengah jalan host tahu persis langkah mana yang terakhir
# dimulai. Tiap langkah: dicatat ke /Library/XeGfx/lab/first-steps.log dan di-sync SEBELUM dikerjakan.
# Isi langkah = pecahan lab/guest-test.sh (urutan dan perintah sama), ditambah XgCompat13 dan xgprobe.
# TIDAK ADA langkah yang memindahkan WindowServer ke GPU (itu guest-desktop-on.sh, mode `session`).
#   baseline   keadaan awal: versi, boot-args, iGPU di IORegistry, isi koleksi kext, framebuffer
#   compat     kmutil load org.local.XgCompat13
#   fbmove     kmutil load org.local.XgFbMove
#   xegfx      kmutil load org.watchthelight.XeGfx
#   stage N    sysctl debug.xegfx_stage=N (N = 1..7), tunggu debug.xegfx_running = 0 (maks 90 dtk)
#   xgprobe    klien DRM pertama (tanpa Metal)
#   mtlprobe   plugin Metal privat di proses biasa (NM_TEST_PLUGIN)
#   caprobe    (fase 8: langkah sendiri, informasi saja, selalu rc 0) semua fungsi QuartzCore terspesialisasi di GPU
#   gpupass    tiga pipeline CoreDisplay dari metallib sistem (di dalam mtlprobe). Dulu juga caprobe: semua fungsi QuartzCore,
#              yang punya function constant dalam 3 spesialisasi (jalur yang dipakai WindowServer)
#   summary    keadaan akhir
# Keluar 0 = langkah lolos; selain itu host berhenti di langkah ini. Baris terakhir selalu "HASIL: ...".
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin
STEP=${1:-}; ARG=${2:-}; D=/Library/XeGfx/lab; L=$D/first-steps.log
txt() { tr -cd '\11\12\15\40-\176'; }
results() { sudo sysctl -b debug.xegfx_results 2>/dev/null | od -An -v -t d4 | tr -s ' \n' ' '; }
sudo mkdir -p "$D"; echo "$(date '+%F %T') MULAI $STEP $ARG" | sudo tee -a "$L" > /dev/null; sync
fin() { echo "$(date '+%F %T') SELESAI $STEP $ARG: $1" | sudo tee -a "$L" > /dev/null; sync; echo "HASIL: $1"; exit "${2:-0}"; }
IDS="org.local.XgCompat13 org.watchthelight.XeGfx org.watchthelight.XeGfxAccel org.watchthelight.XeGfxAGDC org.watchthelight.XeGfxIntelFB org.local.XgFbMove"
case "$STEP" in
  baseline)
    sw_vers | tr '\n' ' '; echo; echo "boot-args: $(sysctl -n kern.bootargs)"; csrutil status | head -1
    echo "== iGPU di IORegistry =="; igd=1
    ioreg -l -w0 -r -c IOPCIDevice | grep -F '"device-id" = <557d0000>' > /tmp/first-igd.txt && igd=0
    head -1 /tmp/first-igd.txt | cut -c1-80; [ $igd = 0 ] || echo "(tidak ada 8086:7d55)"
    echo "== koleksi kext tambahan =="; INS=$(kmutil inspect -a x86_64 -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc 2>/dev/null); miss=""
    for b in $IDS; do printf '%s\n' "$INS" | grep "^$b[[:space:]]" > /tmp/first-kc.txt || miss="$miss $b"; tr '\t' ' ' < /tmp/first-kc.txt | cut -c1-70; done
    echo "== sudah termuat (bukan Apple) =="; kmutil showloaded --list-only 2>/dev/null | grep -v com.apple | awk '{print $6,$7}'
    echo "== framebuffer =="; ioreg -l -w0 | grep -E '\+-o .*(Framebuffer|NDRV|AppleDisplay|AppleBacklightDisplay|XeGfxBacklight)' | cut -c1-140 | head -10
    echo "== kernel (xeintelfb/agdc) =="; sudo dmesg | grep -iE 'xeintelfb|XeGfxIntelFB|agdc|backlight' | tail -15 | cut -c1-200
    echo "== alat =="; for f in /usr/local/bin/xgprobe "$HOME/src/XeGfx-build/mtlprobe/mtlprobe" /Library/XeGfx/metal/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver; do [ -e "$f" ] && echo "ada   $f" || echo "TIDAK $f"; done
    [ -z "$miss" ] || fin "kext belum terpasang di koleksi:$miss (jalankan kext-install.sh dulu) -- tidak ada yang dimuat" 3
    # sesi 29 Nov 13:02 panic di stage 4 dengan XgCompat13 1.0.0 (halaman vmap belum masuk tabel halaman, disentuh di
    # bawah spinlock). Perbaikannya ada di XgCompat13 >= 1.1.0 + XeGfx yang impor createMappingInTask-nya diarahkan ke situ.
    cv=$(printf '%s\n' "$INS" | awk -F'\t' '$1 == "org.local.XgCompat13" {print $2}')
    case "$cv" in 1.0.*|1.1.*|"") fin "XgCompat13 $cv di koleksi: 1.0.0 panic di stage 4, 1.1.0 tidak menyentuh halaman (uji-diri 1 0 1). Pasang 1.2.0 dulu (kext-install.sh install, restart) -- tidak ada yang dimuat" 5 ;; esac
    nm -u /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx 2>/dev/null | grep -q XgCompat13MemDescr || fin "XeGfx.kext terpasang belum diarahkan ke pembungkus XgCompat13 (impor createMappingInTask masih milik kernel) -- tidak ada yang dimuat" 6
    [ $igd = 0 ] || fin "tidak ada iGPU 8086:7d55 di guest -- tidak ada yang dimuat" 4
    fin "ok: enam kext ada di koleksi (XgCompat13 $cv), iGPU terlihat" ;;
  compat|fbmove|xegfx)
    case "$STEP" in compat) b=org.local.XgCompat13 ;; fbmove) b=org.local.XgFbMove ;; xegfx) b=org.watchthelight.XeGfx ;; esac
    sudo kmutil load -b "$b"; rc=$?; echo "kmutil load -b $b rc=$rc"
    kmutil showloaded --list-only 2>/dev/null | grep -F "$b (" | awk '{print $6,$7}'
    [ "$STEP" = fbmove ] && { ioreg -l -w0 -r -c IOPCIDevice | grep -o '"xgfbmove-result" = "[^"]*"' | head -1; sudo dmesg | grep -i xgfbmove | tail -2 | cut -c1-300; }
    if [ "$STEP" = compat ]; then
      # Bukti + uji perbaikan (XgCompat13 1.2.0): pemetaan campuran 3+1+5 halaman. Baris lengkapnya dicetak apa adanya:
      #   kernel:  halaman yang dimasukkan IOKit sendiri (di kernel 13 diharapkan 1 0 0 1 1 0 0 0 0)
      #   touch:   setelah sentuhan asm saja      wrapper: setelah pembungkus yang dipakai XeGfx (HARUS sembilan angka 1)
      #   data 9/9 dan "under lock: 9 pages written with preemption disabled" (kondisi panic stage 4, kini tanpa fault)
      st=$(sysctl -n debug.xgcompat13_selftest 2>&1 | sed 's/ *$//'); echo "selftest: $st"
      echo "stats: $(sysctl -n debug.xgcompat13_stats 2>&1 | sed 's/ *$//')"
      sudo dmesg | grep XgCompat13 | tail -6 | cut -c1-260
      case "$st" in "v1.2.0 PASS "*"wrapper(prefault="*"): 1 1 1 1 1 1 1 1 1 | data 9/9 | under lock: 9 pages written with preemption disabled") ;;
        *) fin "GAGAL: uji-diri XgCompat13 tidak lolos: $st" 1 ;; esac
    fi
    [ "$STEP" = xegfx ] && { sysctl debug.xegfx_env debug.xegfx_wdog debug.xegfx_stage 2>&1; rm -f /tmp/xegfx-log.old; touch /tmp/xegfx-log.old; }
    kmutil showloaded --list-only 2>/dev/null | grep -F "$b (" > /dev/null || fin "GAGAL: $b tidak termuat (rc $rc)" 1
    fin "ok: $b termuat" ;;
  stage)
    s=$ARG; case "$s" in [1-7]) ;; *) fin "GAGAL: stage harus 1..7" 2 ;; esac
    # SEBELUM stage (baris ini sampai ke host walau stage-nya panic): pemetaan kernel yang sudah dibuat XeGfx sejauh ini
    echo "sebelum stage $s: $(sysctl -n debug.xgcompat13_stats 2>&1 | sed 's/ *$//')"
    sudo dmesg | grep 'XgCompat13: kernel map' | tail -6 | cut -c1-200; sync
    sudo sysctl debug.xegfx_stage="$s"; rc=$?
    t=0; while [ "$(sysctl -n debug.xegfx_running 2>/dev/null)" != 0 ] && [ $t -lt 90 ]; do sleep 1; t=$((t+1)); done
    echo "rc=$rc tunggu=${t}s $(sysctl debug.xegfx_running debug.xegfx_progress | tr '\n' ' ')"
    echo "-- results s0..s7:$(results)"
    echo "sesudah stage $s: $(sysctl -n debug.xgcompat13_stats 2>&1 | sed 's/ *$//')"
    sudo dmesg | grep 'XgCompat13: kernel map' | tail -12 | cut -c1-200
    sudo sysctl -b debug.xegfx_log | txt > /tmp/xegfx-log.new
    echo "-- log baru:"; diff /tmp/xegfx-log.old /tmp/xegfx-log.new 2>/dev/null | sed -n 's/^> //p' | tail -150; cp /tmp/xegfx-log.new /tmp/xegfx-log.old
    [ "$s" = 2 ] && { echo "-- XeGfxProbe:"; ioreg -l -w0 | grep -E '"XeGfxProbe"|"xegfx-' | cut -c1-3000; }
    [ "$s" = 7 ] && { echo "-- NMXAccel:"; ioreg -r -c NMXAccel -d 1 | grep -E 'NMXAccel|IOClass|"model"|VRAM' | head -8; }
    [ $rc = 0 ] || fin "GAGAL: stage $s ditolak (rc $rc)" 1
    [ "$(sysctl -n debug.xegfx_running)" = 0 ] || fin "GAGAL: stage $s belum selesai setelah 90 dtk" 1
    [ "$(sysctl -n debug.xegfx_stage)" -ge "$s" ] || fin "GAGAL: stage $s (stage tetap $(sysctl -n debug.xegfx_stage))" 1
    fin "ok: stage $s, results$(results)" ;;
  xgprobe)
    [ -x /usr/local/bin/xgprobe ] || fin "dilewati: tidak ada /usr/local/bin/xgprobe" 0
    rm -f /tmp/xgprobe.rc /tmp/xgprobe.out; sync
    ( /usr/local/bin/xgprobe > /tmp/xgprobe.out 2>&1; echo $? > /tmp/xgprobe.rc ) &
    t=0; while [ ! -f /tmp/xgprobe.rc ] && [ $t -lt 60 ]; do sleep 1; t=$((t+1)); done
    [ -f /tmp/xgprobe.rc ] || { pkill -9 -x xgprobe; txt < /tmp/xgprobe.out | tail -30; fin "GAGAL: xgprobe macet > 60 dtk" 1; }
    txt < /tmp/xgprobe.out | tail -40; rc=$(cat /tmp/xgprobe.rc)
    [ "$rc" = 0 ] || fin "GAGAL: xgprobe exit $rc" 1
    fin "ok: xgprobe exit 0" ;;
  mtlprobe)
    PL=/Library/XeGfx/metal/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver; B=$HOME/src/XeGfx-build/mtlprobe/mtlprobe
    [ -x "$B" ] && [ -f "$PL" ] || fin "GAGAL: mtlprobe atau plugin privat tidak ada (install-session-files.sh)" 1
    [ "$(sysctl -n debug.xegfx_stage 2>/dev/null)" = 7 ] && ioreg -r -c NMXAccel -d 1 | grep NMXAccel > /dev/null || fin "GAGAL: stage bukan 7 atau NMXAccel tidak ada" 1
    rm -f /tmp/nvmtl.log /tmp/mtlprobe.out /tmp/mtlprobe.rc; sync
    ( NM_TEST_PLUGIN="$PL" "$B" > /tmp/mtlprobe.out 2>&1; echo $? > /tmp/mtlprobe.rc ) &
    t=0; while [ ! -f /tmp/mtlprobe.rc ] && [ $t -lt 120 ]; do sleep 1; t=$((t+1)); done
    [ -f /tmp/mtlprobe.rc ] || { echo "mtlprobe macet >120s, dihentikan"; pkill -9 -x mtlprobe; }
    txt < /tmp/mtlprobe.out | tail -60
    echo "mtlprobe exit $(cat /tmp/mtlprobe.rc 2>/dev/null || echo macet) (0 = compute + draw Metal terverifikasi di GPU Intel)"
    echo "-- /tmp/nvmtl.log:"; tail -40 /tmp/nvmtl.log 2>/dev/null | txt
    [ "$(cat /tmp/mtlprobe.rc 2>/dev/null)" = 0 ] || fin "GAGAL: mtlprobe exit $(cat /tmp/mtlprobe.rc 2>/dev/null || echo macet)" 1
    fin "ok: mtlprobe exit 0" ;;
  gpupass)
    PL=/Library/XeGfx/metal/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver; B=$HOME/src/XeGfx-build/mtlprobe/mtlprobe
    [ -x "$B" ] && [ -f "$PL" ] || fin "GAGAL: mtlprobe atau plugin privat tidak ada" 1
    [ -f "$(dirname "$PL")/air-runtime/libLLVM.dylib" ] || echo "catatan: plugin privat tanpa air-runtime/libLLVM.dylib"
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
      [ $gp1 = 0 ]
    }
    gpupass || fin "GAGAL: probe GPU-pass (tiga pipeline CoreDisplay) tidak lolos -- JANGAN mode session" 1
    fin "ok: tiga pipeline CoreDisplay terbangun" ;;
  caprobe)
    # VENTURA (sesi 5): gerbang gpupass lolos padahal WindowServer tidak bisa menggambar: draw bertekstur pertamanya
    # meminta fungsi TERSPESIALISASI dari shader uber QuartzCore (newFunctionWithName:constantValues:) dan itu gagal
    # diterjemahkan. caprobe melakukan hal yang sama di proses biasa, lewat plugin yang sama, di GPU: semua fungsi
    # QuartzCore, tiga spesialisasi. Fase 8: langkah SENDIRI dan INFORMASI saja (selalu rc 0, tidak menghentikan urutan,
    # tidak menentukan boleh-tidaknya mode session) sampai sekali terbukti lolos di GPU. Izin perangkat: NVMTL_ENABLE=1
    # (NVMTLDevice.m nvmtl_process_is_allowed; mtlprobe lolos karena namanya).
    PL=/Library/XeGfx/metal/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver; CAP=$HOME/src/XeGfx-build/mtlprobe/caprobe
    [ -x "$CAP" ] && [ -f "$PL" ] || fin "info: caprobe atau plugin privat tidak ada (bukan penentu mode session)" 0
    c=$(mktemp -d /tmp/nvmtl-probe.XXXXXX); mkdir -p "$c/aircache"
    ( NVMTL_ENABLE=1 CAPROBE_ONLY="" NVMTL_LOG_PATH="$c/nvmtl-caprobe.log" NVMTL_AIRCACHE="$c/aircache" NM_TEST_PLUGIN="$PL" "$CAP" > "$c/caprobe.out" 2>&1; echo $? > "$c/crc" ) &
    t=0; while [ ! -f "$c/crc" ] && [ $t -lt 330 ]; do sleep 1; t=$((t+1)); done
    [ -f "$c/crc" ] || { pkill -9 -x caprobe; echo macet > "$c/crc"; }
    cr=$(cat "$c/crc"); grep -E 'FAIL|nil|caprobe: [0-9]+ created|caprobe: device|no NMXAccel|gave no device' "$c/caprobe.out" | cut -c1-260 | head -20
    grep -E 'unsupported|native emitter|FAILED|allow-listed|NVK did not' "$c/nvmtl-caprobe.log" 2>/dev/null | sed -E 's/^pid [0-9]+ NVMTL: +//' | cut -c1-220 | sort | uniq -c | sort -rn | head -8
    sum=$(grep -E 'caprobe: [0-9]+ created' "$c/caprobe.out" 2>/dev/null | sed 's/caprobe: //')
    if [ "$cr" = 0 ]; then fin "ok: caprobe exit 0 -- $sum (semua fungsi QuartzCore, 3 spesialisasi)" 0
    else fin "info: caprobe TIDAK lolos (exit $cr${sum:+ -- $sum}); INFORMASI saja, bukan penentu mode session" 0; fi ;;
  summary)
    echo "-- kext:"; kmutil showloaded --list-only 2>/dev/null | grep -v com.apple | awk '{print $6,$7}'
    echo "-- WindowServer: $(pgrep -x WindowServer >/dev/null && echo jalan || echo TIDAK jalan)"
    echo "-- sysctl:"; sysctl debug 2>/dev/null | grep -E 'xegfx_(stage|running|results|env)|nvaccelfb|nmxaccel_headless' | cut -c1-200
    system_profiler SPDisplaysDataType 2>&1 | grep -E 'Chipset|Type:|Resolution|Device ID|Vendor|Metal|Main Display|Display Type' | cut -c1-120
    echo "-- dmesg (xegfx/i915/drm/nvaccel/agdc):"; sudo dmesg | grep -iE 'xegfx|i915|drm|guc|nvaccel|agdc|nmx' | tail -60 | cut -c1-300
    echo "-- laporan crash:"; ls -t /Library/Logs/DiagnosticReports/ "$HOME/Library/Logs/DiagnosticReports/" 2>/dev/null | grep -iE 'panic|WindowServer|mtlprobe|xgprobe' | head -8
    fin "ok" ;;
  *) echo "langkah tidak dikenal: $STEP"; exit 2 ;;
esac
