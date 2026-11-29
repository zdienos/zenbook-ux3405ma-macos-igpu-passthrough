#!/bin/bash
# autostart-sim.sh -- VENTURA fase 9, di VM jendela (tanpa iGPU): menguji CABANG-CABANG autostart.sh dengan salinan yang
# diubah seperlunya: folder /tmp/astest sebagai pengganti /Library/XeGfx/lab dan /var/run, pemeriksaan iGPU / framebuffer /
# "sudah login" dilewati, batas waktu 240/150 dtk dijadikan 4 dtk, guest-test.sh dan guest-desktop-on.sh palsu.
# Yang TIDAK diuji di sini: skrip asli terhadap GPU.
A=$HOME/ventura-session-stage/guest-tools/autostart.sh; T=/tmp/astest; sudo rm -rf $T; mkdir -p $T/run; chmod 777 $T $T/run
sed -e "s#D=/Library/XeGfx/lab;#D=$T;#" -e "s#/var/run/#$T/run/#g" \
    -e 's#^found=0; for i in .*#found=1#' -e 's#^for i in $(seq 1 90); do ioreg .*#:#' \
    -e 's#^case "$cu" in .*#:#' -e 's#run_limited 240 #run_limited 4 #' -e 's#run_limited 150 #run_limited 4 #' \
    -e 's#^rm -f /tmp/nvmtl.log; touch /tmp/nvmtl.log; chmod 666 /tmp/nvmtl.log#:#' "$A" > $T/autostart-sim.sh
/bin/bash -n $T/autostart-sim.sh || exit 1
grep -c "$T" $T/autostart-sim.sh | xargs echo "baris yang diarahkan ke $T:"
mk() { printf '%s\n' "$2" > "$T/$1"; chmod 755 "$T/$1"; }
run() { sudo /bin/bash $T/autostart-sim.sh; echo "  [$1] status: $(cat $T/run/igpu-lab-auto) | blokir: $(cat $T/autostart-blocked 2>/dev/null | cut -c21-90 || true) | loaded: $([ -e $T/run/igpu-lab-loaded ] && echo ya || echo tidak) | pending: $([ -e $T/autostart-pending ] && echo ADA || echo tidak)"; }
clean() { sudo rm -f $T/autostart-blocked $T/autostart-pending $T/gpu-desktop-failed $T/run/*; }
mk guest-desktop-on.sh 'echo "== desktop-on SELESAI == WindowServer di GPU: ya"'
mk guest-test.sh 'echo "-- results s0..s7: 0 1 1 1 1 1 1 1"; echo "GERBANG-DESKTOP: LOLOS"; echo "sebagai $(id -un), HOME=$HOME" >&2'
clean; run "1 gerbang LOLOS + desktop-on SELESAI -> done"; grep -a sebagai $T/autostart-test.log | sed 's/^/      /'
mk guest-test.sh 'echo "gpupass: mtlprobe exit 0, 10 shader"; echo "GERBANG-DESKTOP: GAGAL (mtlprobe exit 0, gpupass GAGAL)"'
clean; run "2 gerbang GAGAL -> failed + blokir, desktop-on tidak dijalankan"; ls $T/autostart-desktop-on.log 2>/dev/null | wc -l | xargs echo "      desktop-on log baru (0 = tidak jalan; 1 = sisa kasus 1):"
sudo rm -f $T/run/*; run "3 boot berikut, blokir masih ada -> skipped"
mk guest-test.sh 'echo "XeGfx TIDAK dimuat, berhenti."; exit 1'
clean; run "4 guest-test berhenti awal tanpa baris gerbang -> failed + blokir"
mk guest-test.sh 'sleep 600'
clean; run "5 guest-test macet -> dihentikan di batas (4 dtk di sini) -> failed rc 124 + blokir"; pgrep -fl "sleep 600" | wc -l | xargs echo "      sisa proses sleep 600:"
mk guest-test.sh 'echo "GERBANG-DESKTOP: LOLOS"'; mk guest-desktop-on.sh 'echo "GAGAL: tidak ada layanan NMXAccel"; exit 1'
clean; run "6 desktop-on GAGAL -> failed + blokir"
clean; sudo touch $T/autostart-pending; run "7 pending dari boot lalu (panic/macet) -> skipped + blokir"
clean; echo "x WindowServer start 3 kali" | sudo tee $T/gpu-desktop-failed > /dev/null; sudo touch $T/autostart-pending; run "8 penanda penjaga (+pending) -> skipped, tanpa blokir"
clean; sudo touch $T/autostart-off; run "9 autostart-off -> skipped"; sudo rm -f $T/autostart-off
echo "--- autostart.log simulasi:"; sudo tail -14 $T/autostart.log | cut -c1-170
sudo rm -rf $T
