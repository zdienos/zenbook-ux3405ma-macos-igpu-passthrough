#!/bin/bash
# VENTURA: salinan lab/guest-desktop-on.sh + satu blok di akhir (putusan setelah WindowServer di-restart).
# Dijalankan DI DALAM macOS lewat SSH setelah guest-test.sh (stage 7 sudah lolos).
# Menyerahkan desktop ke GPU Intel untuk boot ini saja (semua sakelar hilang saat restart).
# Diadaptasi dari samwu07/xegfx-thinkbook14plus-mtl metal-stack/desktop/desktop-on.sh.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
R=/Library/XeGfx/desktop/lab-last; sudo mkdir -p "$R"; sudo chmod 777 "$R"; rm -f "$R"/*
# sakelar uji `gfx` dari sesi sebelumnya tidak boleh terbawa
sudo rm -f /Library/GPUBundles/nvmtl/xe-live /Library/GPUBundles/nosurfpin /Library/GPUBundles/nobarrierregion
# Default lab sejak 28 Nov 18:20: plugin menunggu semua command buffer (xe-live 8). `gfx tutup`: tanpa ini, menutup jendela
# meninggalkan piksel acak; pengguna menilai ini yang paling mulus. XELIVE=0 untuk kembali ke bawaan plugin.
if [ "${XELIVE:-8}" != 0 ]; then sudo mkdir -p /Library/GPUBundles/nvmtl; echo "${XELIVE:-8}" | sudo tee /Library/GPUBundles/nvmtl/xe-live > /dev/null; fi
die() { echo "desktop-on: GAGAL: $*"; echo "WindowServer TIDAK di-restart; desktop tetap di jalur software."; exit 1; }
# `log show` makan beberapa detik tiap panggilan; log kernel yang sama ada di serial.log host. SLOWLOG=1 untuk menyalakannya.
klog() { [ "${SLOWLOG:-0}" = 1 ] || return 0; log show --last "${1:-2m}" --style compact --predicate 'process == "kernel" AND (eventMessage CONTAINS[c] "nvaccel" OR eventMessage CONTAINS[c] "agdc" OR eventMessage CONTAINS[c] "nmx" OR eventMessage CONTAINS[c] "xeintelfb" OR eventMessage CONTAINS[c] "framebuffer")' 2>/dev/null; }

echo "== 0. prasyarat"
# VENTURA: penanda dari penjaga (di bawah): di boot sebelumnya, dalam sesi yang sama, WindowServer crash-loop di GPU dan
# guest di-reboot supaya kembali ke desktop CPU. Host menghapus penanda ini di awal tiap sesi baru (igpu-ventura.sh).
FM=/Library/XeGfx/lab/gpu-desktop-failed
[ ! -e "$FM" ] || die "desktop GPU sudah gagal di sesi ini ($(head -1 "$FM" 2>/dev/null)); guest di-reboot ke jalur CPU dan TIDAK dicoba lagi"
[ "$(sysctl -n debug.xegfx_stage 2>/dev/null)" = 7 ] || die "debug.xegfx_stage bukan 7"
ioreg -r -c NMXAccel -d 1 | grep NMXAccel > /dev/null || die "tidak ada layanan NMXAccel"
[ -d /Library/GPUBundles/NVMTLDriver.bundle ] || die "plugin sistem belum terpasang"
# Diagnostik di bawah (kmutil showloaded, dmesg, ioreg) makan beberapa detik sebelum layar pindah ke GPU; isinya juga ada
# di serial.log host dan laporan berkala. SLOWLOG=1 menyalakannya lagi. XeGfxAGDC dicek lewat sysctl-nya (ada = termuat).
if [ "${SLOWLOG:-0}" = 1 ]; then
kmutil showloaded --list-only 2>/dev/null | grep -E 'XeGfxAGDC|XeGfxIntelFB' | cut -c1-90
kmutil showloaded --list-only 2>/dev/null | grep -F "org.watchthelight.XeGfxAGDC (" > /dev/null || die "XeGfxAGDC tidak termuat"
echo "-- XeGfxIntelFB (log kernel):"; sudo dmesg | grep -i 'xeintelfb\|XIFB\|XeGfxIntelF' | tail -14 | cut -c1-230
ioreg -r -c XeGfxIntelFramebuffer -d 2 | grep -E 'XeGfxIntelFramebuffer|display0|AppleDisplay|AppleBacklight' | cut -c1-150
fi
sysctl -n debug.xegfx_agdc > /dev/null 2>&1 || die "XeGfxAGDC tidak termuat (tidak ada debug.xegfx_agdc)"
echo "headless: $(sysctl -n debug.nmxaccel_headless 2>/dev/null) (0 = GPU Intel memegang panel)"
ioreg -r -c XeGfxIntelFramebuffer -d 2 | grep -F 'display0' > /dev/null \
  || die "panel tidak berada di framebuffer XeGfxIntelFB (xeintelfb-starts = $(nvram xeintelfb-starts 2>/dev/null | cut -f2))"
sudo nvram xeintelfb-starts=%00 2>/dev/null

AL=/Library/GPUBundles/nvmtl-allow.txt
# Daftar izin plugin Metal. "!nama" = hanya setelah akselerator aktif; "-nama" = tolak; "*" = semua proses.
# Mode "all": aplikasi tanpa perangkat Metal Intel menggambar tidak lengkap setelah akselerator aktif
# (jendela baru kosong sampai "dilukis" kursor), jadi semua aplikasi diberi perangkat; loginwindow dikecualikan
# supaya layar login tetap di jalur yang sudah terbukti. Dari Terminal macOS: `gpuapps ws|all|status`.
sudo mkdir -p /usr/local/bin
sudo tee /usr/local/bin/gpuapps > /dev/null <<'EOX'
#!/bin/bash
AL=/Library/GPUBundles/nvmtl-allow.txt
case "${1:-status}" in
  all) printf '!WindowServer\n-loginwindow\n!*\n' | sudo tee "$AL" > /dev/null; echo "semua aplikasi mendapat GPU Intel (buka ulang aplikasinya)";;
  ws)  printf '!WindowServer\n!Terminal\n' | sudo tee "$AL" > /dev/null; echo "hanya WindowServer dan Terminal (buka ulang aplikasinya)";;
esac
cat "$AL"
EOX
sudo chmod 755 /usr/local/bin/gpuapps
/usr/local/bin/gpuapps "${GPU_APPS:-ws}" | tr '\n' ' '; echo; sudo chmod 644 "$AL"

echo "== 2. AGDC"
sudo sysctl -w debug.xegfx_agdc=1 || die "sysctl debug.xegfx_agdc=1"
for i in 1 2 3 4 5 6 7 8 9 10; do [ "$(sysctl -n debug.xegfx_agdc)" = 1 ] && break; sleep 0.5; done
[ "$(sysctl -n debug.xegfx_agdc)" = 1 ] || { klog 2m | grep -i agdc | tail -8; die "AGDC tidak naik: debug.xegfx_agdc = $(sysctl -n debug.xegfx_agdc)"; }
echo "== 2b. K5"
ioreg -r -c XeGfxIntelFramebuffer -l -d 1 | grep -o '"NVRMTiming" = [^}]*' | cut -c1-200 || echo "catatan: tidak ada NVRMTiming"
sudo sysctl -w debug.xegfx_agdc_k5=1 || die "sysctl debug.xegfx_agdc_k5=1"

echo "== 3. daftarkan framebuffer boot"
sudo sysctl -w debug.nvaccelfb=1 || die "sysctl debug.nvaccelfb=1"
sleep 1; klog 1m | grep -E "registerFramebuffer|framebuffer count|found_framebuffer|boot framebuffer|armed|-> pipe|head" | tail -8 | cut -c1-220
echo "== 4. pipa scanout"
sudo sysctl -w debug.nvaccelfb=3 || die "sysctl debug.nvaccelfb=3"
sleep 1; klog 1m | grep -E "scanout|display pipe|mode change|level 3|armed|-> pipe" | tail -6 | cut -c1-220
[ "$(sysctl -n debug.nvaccelfb)" = 1 ] || { klog 2m > "$R/kernel-notarmed.txt"; tail -25 "$R/kernel-notarmed.txt" | cut -c1-220
  die "akselerator tidak aktif (debug.nvaccelfb = $(sysctl -n debug.nvaccelfb)): tidak ada framebuffer yang mendapat pipa display"; }
echo "== 4a/4b. tanda selesai + transaksi frame"
# Tanda selesai WindowServer (WSMARK). Default 0 di laptop ini: dengan 1, WindowServer menampilkan frame sebelum GPU
# selesai menggambar -> jendela baru kosong sampai "dilukis" kursor (dibuktikan 2026-11-28 01:15 dengan `gfx wsmark`).
sudo sysctl -w debug.nvaccel_surface_gpu_on="${WSMARK:-0}" 2>/dev/null || echo "tidak ada debug.nvaccel_surface_gpu_on"
sudo sysctl -w debug.nvaccel_iop=1 || die "sysctl debug.nvaccel_iop=1"
sysctl debug.nvaccelfb debug.nvaccel_iop debug.xegfx_agdc debug.xegfx_agdc_k5 debug.nmxaccel_headless debug.xegfx_stage 2>&1 | tr '\n' ' '; echo
klog 10m > "$R/kernel-before-restart.txt"; sync

# Penjaga crash-loop (lepas dari SSH): kalau WindowServer start > 2 kali dalam 10 menit,
# daftar izin diubah jadi tolak-semua sehingga WindowServer berikutnya kembali ke jalur software.
cat > "$R/guard.sh" <<'EOG'
#!/bin/bash
AL=/Library/GPUBundles/nvmtl-allow.txt; R=$1; G=$R/guard.log; C=$R/counters.log
last=$(pgrep -x WindowServer | head -1); starts=0
echo "$(date +%T) penjaga aktif, WindowServer pid $last" >> "$G"
echo "time validate perform complete iop_ok iop_ok_h4 iop_fail iop_empty flips k5_link k5_caps k5_why" > "$C"
for i in $(seq 1 600); do
  [ $((i % 5)) = 1 ] && { printf '%s ' "$(date +%T)"; sysctl -n debug.nvaccel_pipe_validate debug.nvaccel_pipe_perform debug.nvaccel_pipe_complete \
    debug.nvaccel_iop_ok debug.nvaccel_iop_ok_h4 debug.nvaccel_iop_fail debug.nvaccel_iop_empty debug.nvaccel_iop_flips debug.xegfx_agdc_k5_link debug.xegfx_agdc_k5_caps debug.xegfx_agdc_k5_why 2>/dev/null | tr '\n' ' '; echo; } >> "$C"
  sleep 1; now=$(pgrep -x WindowServer | head -1)
  # VENTURA: WindowServer tidak ada sama sekali selama 40 dtk berturut-turut = layar hitam tanpa proses; perlakukan sama
  if [ -z "$now" ]; then gone=$((${gone:-0} + 1)); else gone=0; fi
  if [ "${gone:-0}" -ge 40 ]; then starts=3; echo "$(date +%T) WindowServer tidak ada selama 40 dtk" >> "$G"; fi
  if [ -n "$now" ] && [ "$now" != "$last" ]; then starts=$((starts + 1)); echo "$(date +%T) WindowServer start #$starts (pid $now)" >> "$G"; last=$now; fi
  if [ $starts -gt 2 ]; then
    printf '# dimatikan penjaga crash-loop %s: WindowServer restart %d kali\n-WindowServer\n' "$(date)" $starts > "$AL"
    echo "$(date +%T) CRASH LOOP: daftar izin jadi -WindowServer" >> "$G"
    # VENTURA (sesi 5, 29 Nov 14:13): di macOS 13 WindowServer TIDAK bisa kembali ke CPU dalam boot yang sama. Begitu
    # akselerator memegang framebuffer (debug.nvaccelfb=1/3; tidak ada jalan mundur selain reboot, lihat nvrm-accel.cpp)
    # dan plugin menolak memberi perangkat, CoreDisplay 13 berhenti di assert "Failed to create MetalDevice (...)"
    # (CoreDisplay_CreateDisplayForCGXDisplayDevice) tiap 10 dtk -> layar hitam selamanya. Jadi: tandai, lalu REBOOT
    # guest. Boot berikutnya WindowServer start sebelum akselerator ada = desktop CPU; guest-desktop-on.sh menolak
    # mencoba lagi karena penanda ini; host memuat ulang driver seperti biasa setelah reboot.
    mkdir -p /Library/XeGfx/lab
    echo "$(date '+%F %T') WindowServer start $starts kali dalam $i dtk setelah pindah ke GPU" > /Library/XeGfx/lab/gpu-desktop-failed
    echo "$(date +%T) VENTURA: guest di-reboot ke jalur CPU (penanda gpu-desktop-failed ditulis)" >> "$G"; sync
    /sbin/shutdown -r now >> "$G" 2>&1; exit 0
  fi
done
echo "$(date +%T) penjaga selesai: $starts start WindowServer dalam 10 menit" >> "$G"; sync
EOG
sudo nohup bash "$R/guard.sh" "$R" > /dev/null 2>&1 < /dev/null &
sleep 1
# Variabel lingkungan plugin untuk WindowServer berikutnya (hilang saat restart macOS).
# NVMTL_NO_SURFACE_HOST=1 + NVMTL_SURFIN_UPLOAD=cpu: isi jendela (IOSurface) DISALIN ke GPU, bukan dipinjam langsung
# dari halaman memori aplikasi. Uji untuk artefak "jendela baru tampil setelah dilukis kursor": plugin menganggap
# tulisan CPU langsung terlihat GPU (NVMTLObjects.m nvmtlSurfaceIn), yang mungkin tidak berlaku di sini.
# 2026-11-28 01:00: dengan dua variabel itu kursor meninggalkan jejak, dan HOST membeku tepat saat flip otomatis
# menyala (01:02:10). Karena itu default-nya sekarang kosong.
WS_ENV="${WS_ENV-}"
for kv in NVMTL_NO_SURFACE_HOST NVMTL_SURFIN_UPLOAD; do sudo launchctl unsetenv "$kv" 2>/dev/null; done
for kv in $WS_ENV; do sudo launchctl setenv "${kv%%=*}" "${kv#*=}"; done
echo "env WindowServer: ${WS_ENV:-(tidak ada)}"
# VENTURA: log plugin harus bisa ditulis WindowServer (_windowserver), mtlprobe (pengguna) dan aplikasi. Berkasnya milik
# siapa pun yang membuatnya lebih dulu dan /tmp ber-sticky-bit, jadi di sesi 5 WindowServer tidak bisa menulis ke
# berkas buatan mtlprobe dan tidak ada satu baris pun darinya. Dibuat ulang di sini, bisa ditulis semua.
sudo rm -f /tmp/nvmtl.log; sudo touch /tmp/nvmtl.log; sudo chmod 666 /tmp/nvmtl.log
echo "== 5. restart WindowServer (layar gelap sebentar, lalu layar login)"
sync; old=$(pgrep -x WindowServer | head -1)
sudo killall WindowServer; sleep 5
[ "$(pgrep -x WindowServer | head -1)" != "$old" ] || sudo launchctl kickstart -k system/com.apple.WindowServer
sleep 8
echo "WindowServer: lama $old, baru $(pgrep -x WindowServer | head -1)"
tail -3 "$R/counters.log" 2>/dev/null
# Zero-copy flip: tanpa ini setiap frame (20 MB di 2880x1800) disalin CPU ke framebuffer boot -> patah-patah.
# Dinyalakan otomatis XEFLIP_DELAY detik setelah frame mulai mengalir; mati sendiri kalau ada frame gagal
# atau WindowServer restart. Dari Terminal macOS: `xeflip off` / `xeflip on` / `xeflip status`.
sudo mkdir -p /usr/local/bin
sudo tee /usr/local/bin/xeflip > /dev/null <<'EOX'
#!/bin/bash
case "${1:-status}" in
  on)  sudo sysctl -w debug.nvaccel_xeflip=1 ;;
  off) sudo sysctl -w debug.nvaccel_xeflip=0 ;;
esac
sysctl debug.nvaccel_xeflip debug.nvaccel_xeflip_flips debug.nvaccel_xeflip_copied debug.nvaccel_xeflip_last_why debug.nvaccel_iop_ok_h4 debug.nvaccel_iop_fail debug.nvaccel_iop_copy_us 2>&1
EOX
sudo chmod 755 /usr/local/bin/xeflip
# Sakelar uji yang bisa diubah saat desktop berjalan (tanpa restart WindowServer):
#   sumber: lab/guest-tools/gfx (disisipkan ke sini); `gfx uji` = uji terpandu 8 tahap
sudo tee /usr/local/bin/gfx > /dev/null <<'EOX'
#!/bin/bash
# gfx: sakelar uji akselerasi desktop (lab iGPU). Semua bisa diubah saat desktop berjalan, tanpa restart.
#   gfx                    keadaan sekarang
#   gfx uji                UJI TERPANDU: 8 tahap @25 detik, mencatat fps dan jawabanmu (hasil dibaca dari Linux)
#   gfx fps [detik]        frame per detik yang sampai ke panel
#   gfx jeda [detik]       UJI PENDEK: sebaran jeda antar-frame, wsmark off lalu on (geser jendela terus)
#   gfx tangkap [detik]    UJI PENDEK: apakah frame tampil sebelum GPU selesai (wsmark off lalu on)
#   gfx terang [persen]    kecerahan panel (mis. gfx terang 30, gfx terang +10); diingat antar-sesi
#   gfx tutup              UJI PENDEK: artefak saat menutup jendela, 4 tahap sakelar
#   gfx kamera <cara>      webcam lewat ehci | ehci-besar | xhci | off (uji mana yang memberi gambar)
#   gfx wsmark on|off      on = jalur cepat (tanda selesai), off = WindowServer menunggu tiap komposit (default lab)
#   gfx clflush on|off     flush cache CPU sebelum frame disalin
#   gfx live <angka>       sakelar plugin: 1 tunggu blit, 2 compute, 4 render, 8 semua, 1024 hitung balapan; 0 = mati
#   gfx pin on|off         cache tekstur permukaan (surfpin)
#   gfx region on|off      salinan snapshot per wilayah (barrier-region)
#   gfx cepat              CALON SETELAN 60 fps: wsmark on + tanpa pin (dua kali uji tanpa artefak)
#   gfx normal             kembali ke setelan default lab (wsmark off, live 8)
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
GB=/Library/GPUBundles; LIVE=$GB/nvmtl/xe-live; R=/Library/XeGfx/desktop/lab-last; H=$R/gfx-history.log
v() { case "$1" in on|1) echo 1;; off|0) echo 0;; *) echo "pakai: on|off" >&2; exit 2;; esac; }
note() {
  echo "$(date '+%F %T') $*" | sudo tee -a "$H" > /dev/null
  echo "pid 0 NVMTL: ==== gfx $(date '+%T') $* ====" | sudo tee -a /tmp/nvmtl.log > /dev/null
}
set_wsmark()  { sudo sysctl -w debug.nvaccel_surface_gpu_on="$1" > /dev/null; }
set_clflush() { sudo sysctl -w debug.nvaccel_iop_clflush="$1" > /dev/null; }
set_live()    { sleep 1.1; if [ "$1" = 0 ]; then sudo rm -f "$LIVE"; else echo "$1" | sudo tee "$LIVE" > /dev/null; fi; }   # plugin membandingkan mtime per detik
set_pin()     { if [ "$1" = 1 ]; then sudo rm -f "$GB/nosurfpin"; else sudo touch "$GB/nosurfpin"; fi; }
set_region()  { if [ "$1" = 1 ]; then sudo rm -f "$GB/nobarrierregion"; else sudo touch "$GB/nobarrierregion"; fi; }
state() {
  echo "wsmark=$(sysctl -n debug.nvaccel_surface_gpu_on) clflush=$(sysctl -n debug.nvaccel_iop_clflush) live=$(cat "$LIVE" 2>/dev/null || echo 0)" \
       "pin=$([ -e "$GB/nosurfpin" ] && echo 0 || echo 1) region=$([ -e "$GB/nobarrierregion" ] && echo 0 || echo 1) flip=$(sysctl -n debug.nvaccel_xeflip)"
}
cnt() { sysctl -n debug.nvaccel_iop_ok_h4 debug.nvaccel_surface_gpu_pend debug.nvaccel_surface_gpu_ready debug.nvaccel_surface_gpu_ready_late \
        debug.nvaccel_surface_gpu_timeouts debug.nvaccel_surface_gpu_waits debug.nvaccel_iop_fail 2> /dev/null | tr '\n' ' '; }
normal() { set_wsmark 0; set_clflush 0; set_live 8; set_pin 1; set_region 1; }   # live 8 = default lab (tanpa artefak tutup-jendela)

# tahap: nama wsmark clflush live pin region
phase() {
  local name=$1 secs=${PHASE_SECS:-25}
  set_wsmark "$2"; set_clflush "$3"; set_live "$4"; set_pin "$5"; set_region "$6"
  sleep 2.5                                   # plugin membaca ulang sakelar tiap 0,25-1 detik
  note "tahap $name mulai: $(state)"
  echo; echo "=== Tahap $name ($secs detik) ==="
  echo "    Lakukan: buka System Settings, klik 2-3 menu di kirinya, lalu geser jendelanya berputar-putar."
  local f0 p0 r0 l0 t0 w0 x0 f1 p1 r1 l1 t1 w1 x1 a b d sum=0 max=0 min=9999 i
  read -r f0 p0 r0 l0 t0 w0 x0 <<< "$(cnt)"; a=$f0
  for i in $(seq 1 "$secs"); do
    sleep 1; b=$(sysctl -n debug.nvaccel_iop_ok_h4); d=$((b - a)); a=$b
    sum=$((sum + d)); [ "$d" -gt "$max" ] && max=$d; [ "$d" -lt "$min" ] && min=$d
    printf '\r    %2d/%d dtk  %3d fps ' "$i" "$secs" "$d"
  done; echo
  read -r f1 p1 r1 l1 t1 w1 x1 <<< "$(cnt)"
  local art lancar
  read -r -p "    Ada artefak (jendela kosong / harus dilukis kursor)? [y/t]: " art
  read -r -p "    Kelancaran geser jendela, 1 (patah) sampai 5 (mulus): " lancar
  local line="tahap $name selesai: fps rata $((sum / secs)) maks $max min $min | pend $((p1 - p0)) ready $((r1 - r0)) late $((l1 - l0)) timeout $((t1 - t0)) waits $((w1 - w0)) gagal $((x1 - x0)) copy_us $(sysctl -n debug.nvaccel_iop_copy_us) | artefak=$art lancar=$lancar"
  note "$line"; RES="$RES
$(printf '%-22s fps %3d (maks %3d)  artefak=%-2s lancar=%s' "$name" $((sum / secs)) "$max" "$art" "$lancar")"
}

case "${1:-status}" in
  wsmark)  set_wsmark "$(v "$2")";  note "manual: $(state)" ;;
  clflush) set_clflush "$(v "$2")"; note "manual: $(state)" ;;
  live)    case "$2" in ''|*[!0-9]*) echo "pakai: gfx live <angka>" >&2; exit 2;; esac; set_live "$2"; note "manual: $(state)" ;;
  pin)     set_pin "$(v "$2")";     note "manual: $(state)" ;;
  region)  set_region "$(v "$2")";  note "manual: $(state)" ;;
  normal)  normal; note "manual: $(state)" ;;
  cepat)   set_clflush 0; set_live 0; set_region 1; set_pin 0; set_wsmark 1; note "manual cepat: $(state)"; echo "Mode cepat aktif (wsmark on, tanpa pin). Kembali: gfx normal" ;;
  fps)     N=${2:-15}; a=$(sysctl -n debug.nvaccel_iop_ok_h4); sum=0
           for i in $(seq 1 "$N"); do sleep 1; b=$(sysctl -n debug.nvaccel_iop_ok_h4); printf '%2d dtk: %3d fps\n' "$i" $((b - a)); sum=$((sum + b - a)); a=$b; done
           echo "rata-rata $((sum / N)) fps"; exit 0 ;;
  jeda)
    # jeda antar-frame (bukan rata-rata): 2 x N detik, wsmark off lalu on. Geser jendela berputar-putar sepanjang ukuran.
    N=${2:-20}; [ -x /usr/local/bin/fps-gaps ] || { echo "fps-gaps belum terpasang"; exit 1; }
    trap 'echo; normal; note "jeda dibatalkan: $(state)"; exit 130' INT
    for w in 0 1; do
      set_wsmark $w; sleep 2.5; note "jeda mulai: $(state)"
      echo; echo "=== wsmark=$w: geser sebuah jendela berputar-putar selama $N detik, MULAI SEKARANG ==="
      /usr/local/bin/fps-gaps "$N" | sudo tee -a "$H"
    done
    normal; trap - INT; note "jeda selesai: $(state)"
    read -r -p "Kursor: apakah terasa lebih mulus dari sebelumnya, dan bentuknya benar? (tulis bebas): " k; note "kesan kursor: $k"
    echo "Tersimpan. Matikan macOS seperti biasa lalu bilang 'cek log lab'."; exit 0 ;;
  terang)
    # kecerahan panel OLED lewat DP AUX (XeGfxIntelFB 0.10.3-lab). gfx terang = lihat; gfx terang 40 = 40%; +10 / -10
    cur=$(sysctl -n debug.xeintelfb_brightness 2>/dev/null) || { echo "driver kecerahan tidak ada (debug.xeintelfb_brightness)"; exit 1; }
    [ "$cur" -ge 0 ] 2>/dev/null || { echo "panel tidak menjawab lewat AUX (lihat laporan lab)"; exit 1; }
    pct=$(( (cur + 5) / 10 ))
    case "${2:-}" in
      "") echo "kecerahan ${pct}%"; exit 0 ;;
      [+-][0-9]*) want=$(( pct + $2 )) ;;
      [0-9]*) want=$2 ;;
      *) echo "pakai: gfx terang [persen | +langkah | -langkah]" >&2; exit 2 ;;
    esac
    [ "$want" -lt 1 ] && want=1; [ "$want" -gt 100 ] && want=100
    if sysctl -w debug.xeintelfb_brightness=$(( want * 10 )) > /dev/null 2>&1; then
      echo "$want" | sudo tee /Library/XeGfx/brightness-pref > /dev/null; note "terang: ${want}%"; echo "kecerahan ${want}% (diingat untuk sesi berikutnya)"
    else note "terang: GAGAL menulis ${want}%"; echo "gagal mengubah kecerahan (lihat laporan lab)"; exit 1; fi
    exit 0 ;;
  tutup)
    # artefak piksel acak saat MENUTUP jendela: sakelar mana yang menghilangkannya? 4 tahap, jawab y/t
    sudo -v || exit 1
    trap 'echo; normal; note "tutup dibatalkan: $(state)"; exit 130' INT
    t() { # nama wsmark clflush live pin region
      set_wsmark "$2"; set_clflush "$3"; set_live "$4"; set_pin "$5"; set_region "$6"; sleep 3
      echo; echo "=== Tahap $1: buka lalu tutup 5-6 jendela (Finder, System Settings, TextEdit), perhatikan piksel acak ==="
      read -r -p "    Tekan Enter kalau sudah mencoba, lalu jawab. Ada artefak? [y/t]: " k
      note "tutup tahap $1: $(state) artefak=$k"
    }
    note "TUTUP mulai"
    t "1-bawaan-plugin"  0 0 0 1 1
    t "2-tanpa-region"   0 0 0 1 0
    t "3-tanpa-pin"      0 0 0 0 1
    t "4-tunggu-semua"   0 0 8 1 1
    normal; trap - INT; note "TUTUP selesai: $(state)"
    echo "Tersimpan. Tunggu 15 detik, matikan macOS seperti biasa, lalu bilang 'cek log lab'."; exit 0 ;;
  kamera)
    # pindahkan webcam ke pengendali USB virtual lain (dikerjakan Linux dalam ~5 detik): gfx kamera ehci|ehci-besar|xhci|off
    case "${2:-}" in xhci|ehci|ehci-besar|off) ;; *) echo "pakai: gfx kamera ehci | ehci-besar | xhci | off"; system_profiler SPCameraDataType 2>/dev/null | grep -E "Model ID" ; exit 2;; esac
    echo "cam $2" > "$R/host-request"; note "kamera: minta $2"
    echo "Diminta: kamera lewat $2. Tutup Photo Booth, tunggu 10 detik, lalu buka lagi."; exit 0 ;;
  tangkap)
    # apakah frame sampai ke panel sebelum GPU selesai? wsmark off (pembanding) lalu on; lihat guest-tools/wscap.c
    N=${2:-20}; [ -x /usr/local/bin/wscap ] || { echo "wscap belum terpasang"; exit 1; }
    sudo -v || exit 1
    trap 'echo; normal; sudo sysctl -w debug.nvaccel_iop_cap_arm=0 > /dev/null; note "tangkap dibatalkan: $(state)"; exit 130' INT
    sudo rm -rf "$R/wscap"; sudo mkdir -p "$R/wscap/off" "$R/wscap/on"
    for w in 0 1; do
      set_wsmark $w; sleep 2.5; note "tangkap mulai: $(state)"
      echo; echo "=== Bagian $((w + 1)) dari 2 ($N detik): buka-tutup System Settings, klik menu kirinya, geser jendelanya. MULAI SEKARANG ==="
      sudo /usr/local/bin/wscap "$N" 3000 "$R/wscap/$([ $w = 1 ] && echo on || echo off)" | sudo tee -a "$H"
      [ $w = 1 ] && { read -r -p "    Tadi (bagian 2) terlihat artefak? [y/t]: " k; note "tangkap wsmark=1 artefak=$k"; }
    done
    normal; trap - INT; note "tangkap selesai: $(state)"
    sudo tar -C "$R" -cf "$R/wscap.tar" wscap 2> /dev/null
    echo "Tersimpan. Tunggu 15 detik, matikan macOS seperti biasa, lalu bilang 'cek log lab'."; exit 0 ;;
  uji)
    sudo -v || exit 1
    [ "$(sysctl -n debug.nvaccel_xeflip)" = 0 ] || { echo "matikan flip dulu: xeflip off"; exit 1; }
    echo "Uji terpandu: 8 tahap. Di tiap tahap lakukan hal yang sama, lalu jawab dua pertanyaan."
    echo "Biarkan Terminal ini tetap terlihat. Kalau layar jadi tidak bisa dipakai: Ctrl+C lalu ketik: gfx normal"
    trap 'echo; normal; note "uji dibatalkan: $(state)"; echo "dibatalkan, setelan dikembalikan"; exit 130' INT
    note "UJI mulai"; RES=""
    #     nama                   wsmark clflush live pin region
    phase "A-dasar(wsmark-off)"  0 0 0    1 1
    phase "B-wsmark-on"          1 0 1024 1 1
    phase "C-tanpa-pin"          1 0 1024 0 1
    phase "D-tanpa-region"       1 0 1024 1 0
    phase "E-tunggu-blit"        1 0 1025 1 1
    phase "F-tunggu-compute"     1 0 1026 1 1
    phase "G-tunggu-render"      1 0 1028 1 1
    phase "H-wsmark+clflush"     1 1 1024 1 1
    normal; trap - INT; note "UJI selesai: $(state)"
    echo; echo "=== Ringkasan ===$RES"; echo
    echo "Selesai, setelan sudah kembali ke default. Hasil tersimpan; matikan macOS seperti biasa lalu bilang 'cek log lab'."
    exit 0 ;;
  status|"") ;;
  *) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
state
sysctl debug.nvaccel_surface_gpu_timeouts debug.nvaccel_iop_ok_h4 debug.nvaccel_iop_fail debug.nvaccel_iop_copy_us 2>&1
EOX
sudo chmod 755 /usr/local/bin/gfx
cat > "$R/xeflip-auto.sh" <<'EOX'
#!/bin/bash
R=$1; D=${2:-75}; L=$R/xeflip.log
ws0=$(pgrep -x WindowServer | head -1); sleep "$D"
f=$(sysctl -n debug.nvaccel_iop_ok_h4 2>/dev/null || echo 0); ws1=$(pgrep -x WindowServer | head -1)
if [ "$f" -lt 50 ] || [ "$ws0" != "$ws1" ]; then echo "$(date +%T) flip TIDAK dinyalakan: frame=$f ws $ws0->$ws1" >> "$L"; exit 0; fi
fail0=$(sysctl -n debug.nvaccel_iop_fail); sysctl -w debug.nvaccel_xeflip=1 >> "$L" 2>&1
echo "$(date +%T) flip ON (frame sebelumnya $f)" >> "$L"
for i in $(seq 1 360); do
  sleep 5
  [ $((i % 6)) = 0 ] && echo "$(date +%T) $(sysctl -n debug.nvaccel_xeflip debug.nvaccel_xeflip_flips debug.nvaccel_xeflip_copied debug.nvaccel_xeflip_last_why debug.nvaccel_iop_ok_h4 debug.nvaccel_iop_fail 2>/dev/null | tr '\n' ' ')" >> "$L"
  if [ "$(sysctl -n debug.nvaccel_iop_fail)" != "$fail0" ] || [ "$(pgrep -x WindowServer | head -1)" != "$ws1" ]; then
    sysctl -w debug.nvaccel_xeflip=0 >> "$L" 2>&1; echo "$(date +%T) flip OFF otomatis (frame gagal atau WindowServer restart)" >> "$L"; exit 0
  fi
done
EOX
# Default MANUAL sejak host membeku saat flip otomatis menyala (2026-11-28 01:02): jalankan `xeflip on` sendiri.
if [ "${XEFLIP:-0}" = 1 ]; then
  sudo nohup bash "$R/xeflip-auto.sh" "$R" "${XEFLIP_DELAY:-75}" > /dev/null 2>&1 < /dev/null &
  echo "zero-copy flip: akan dinyalakan otomatis ~${XEFLIP_DELAY:-75} dtk lagi"
fi
# kecerahan: panel OLED keluar dari firmware pada terang penuh; pakai pilihan terakhir pengguna (default 35%)
B=$(cat /Library/XeGfx/brightness-pref 2>/dev/null); case "$B" in ''|*[!0-9]*) B=35;; esac
if [ "$(sysctl -n debug.xeintelfb_brightness_restored 2>/dev/null)" = 1 ]; then
  echo "kecerahan: $(( ($(sysctl -n debug.xeintelfb_brightness) + 5) / 10 ))% (diingat driver dari sesi lalu)"
elif sysctl -n debug.xeintelfb_brightness > /dev/null 2>&1; then
  sysctl -w debug.xeintelfb_brightness=$((B * 10)) > /dev/null 2>&1 && echo "kecerahan: ${B}%" || echo "kecerahan: GAGAL menulis ${B}% (AUX)"
else echo "kecerahan: sysctl driver tidak ada"; fi
# VENTURA: putusan. Di 13 belum pernah terbukti bahwa WindowServer boleh membaca daftar izin dan mendapat perangkat, jadi
# dicek dari log plugin WindowServer yang baru, penghitung frame akselerator dan catatan penjaga (maks ~25 dtk).
wsn=""; for i in 1 2 3 4 5 6 7 8 9 10; do wsn=$(pgrep -x WindowServer | head -1); [ -n "$wsn" ] && break; sleep 1; done   # di tengah crash-loop bisa kosong sesaat
f0=$(sysctl -n debug.nvaccel_iop_ok_h4 2>/dev/null || echo 0); verdict="?"
for i in 1 2 3 4 5 6 7 8 9 10; do
  sleep 2
  if [ -e /Library/XeGfx/lab/gpu-desktop-failed ] || grep -q 'CRASH LOOP' "$R/guard.log" 2>/dev/null; then verdict="TIDAK: crash-loop; penjaga me-reboot guest ke jalur CPU"; break; fi
  wl=$(sudo cat /tmp/nvmtl.log 2>/dev/null | tr -cd '\11\12\15\40-\176' | grep "^pid $(pgrep -x WindowServer | head -1) NVMTL:")
  f1=$(sysctl -n debug.nvaccel_iop_ok_h4 2>/dev/null || echo 0)
  if printf '%s\n' "$wl" | grep -E 'cannot read nvmtl-allow|not allow-listed|denied by list|no device for WindowServer' > /dev/null; then verdict="TIDAK (plugin: $(printf '%s\n' "$wl" | grep -E 'cannot read|not allow-listed|denied by list|no device for' | tail -1 | sed -E 's/^pid [0-9]+ NVMTL: +//' | cut -c1-90))"; break; fi
  if [ "$f1" -gt $((f0 + 20)) ]; then verdict="ya ($((f1 - f0)) frame lewat akselerator dalam $((i * 2)) dtk)"; break; fi
done
# frame mengalir saja belum cukup (sesi 5: 4 -> 12 frame lalu crash): WindowServer yang sama harus masih hidup
if [ "${verdict#ya}" != "$verdict" ]; then sleep 6; [ "$(pgrep -x WindowServer | head -1)" = "$wsn" ] || [ "$(grep -c 'WindowServer start' "$R/guard.log" 2>/dev/null)" -le 1 ] || verdict="TIDAK STABIL: WindowServer berganti pid setelah frame mengalir (lihat guard.log)"; fi
[ "$verdict" = "?" ] && verdict="BELUM JELAS (frame $f0 -> $f1; lihat nvmtl.log)"
echo "-- plugin di WindowServer $(pgrep -x WindowServer | head -1):"; printf '%s\n' "$wl" | sed -E 's/^pid [0-9]+ NVMTL: +//' | tail -8 | cut -c1-200
echo "-- penjaga:"; cat "$R/guard.log" 2>/dev/null | tail -3
echo "== desktop-on SELESAI == WindowServer di GPU: $verdict; pid $wsn -> $(pgrep -x WindowServer | head -1); daftar izin: $(tr '\n' ' ' < /Library/GPUBundles/nvmtl-allow.txt 2>/dev/null)"
