#!/usr/bin/env python3
"""make-igpu-ventura.py -- menurunkan /home/USER/VMs/ventura/igpu-ventura.sh dari /home/USER/VMs/macos/lab/igpu-lab.sh
(yang hanya DIBACA) dengan daftar penggantian teks di bawah. Tiap penggantian harus cocok tepat satu kali (kecuali
ditandai n=...), kalau tidak skrip ini berhenti: jadi kalau igpu-lab.sh berubah, turunan ini tidak diam-diam meleset.
Semua yang tidak ada di daftar ini (melepas/mengembalikan iGPU, audio + penguat, WirePlumber, tombol power, deadman,
input, baris perintah QEMU) identik dengan lab.   python3 make-igpu-ventura.py"""
import sys
SRC = "/home/USER/VMs/macos/lab/igpu-lab.sh"; DST = "/home/USER/VMs/ventura/igpu-ventura.sh"
s = open(SRC).read()
def rep(old, new, n=1):
    global s
    c = s.count(old)
    if c != n: sys.exit("penggantian tidak cocok (%d, harus %d): %r" % (c, n, old[:90]))
    s = s.replace(old, new)

# ---- kepala
rep('''# Lab passthrough iGPU (Intel Arc Meteor Lake 8086:7d55) ke VM macOS.
#
#   ./igpu-lab.sh preflight        cek kesiapan (tanpa root, tidak mengubah apa pun)
#   ./igpu-lab.sh init [--force]   buat disk/NVRAM/OpenCore khusus lab (tanpa root)
#   sudo ./igpu-lab.sh run [-y]    satu siklus tes: lepas iGPU -> VM -> kembalikan iGPU
#   sudo ./igpu-lab.sh session     sesi interaktif: macOS di layar laptop + keyboard/mouse/touchpad
#   sudo ./igpu-lab.sh nodriver    seperti session, tapi TANPA driver iGPU (digambar CPU); keluar dengan tombol power
#   sudo ./igpu-lab.sh restore     kembalikan iGPU ke Linux secara manual
#
''', '''# Passthrough iGPU (Intel Arc Meteor Lake 8086:7d55) ke VM macOS 13 VENTURA.
# Turunan lab/igpu-lab.sh (dibuat build-notes/make-igpu-ventura.py; beda: build-notes/igpu-ventura-vs-lab.txt).
# BELUM PERNAH DIJALANKAN. Tidak ada yang menulis firmware fisik: iGPU dipinjamkan ke QEMU lewat vfio dan dikembalikan.
#
#   ./igpu-ventura.sh preflight      cek kesiapan (tanpa root, tidak mengubah apa pun)              tidak interaktif
#   ./igpu-ventura.sh init           buat folder state/log + guest.env (tanpa root, tidak menyentuh disk)  tidak interaktif
#   sudo ./igpu-ventura.sh first     SESI PERTAMA, hati-hati: boot dengan iGPU terpasang, lalu host memuat kext satu
#                                    langkah per panggilan SSH (XgCompat13, XgFbMove, XeGfx, stage 1..7, xgprobe,
#                                    mtlprobe), tiap langkah dicatat + di-sync dulu. WindowServer TIDAK dipindah ke GPU,
#                                    autostart guest dimatikan (-igpunoauto). Kembali ke KDE sendiri setelah
#                                    FIRST_MAX detik (default 1200) atau saat guest mati.
#                                    INTERAKTIF hanya di awal (ketik YA); selama berjalan keyboard/mouse/touchpad
#                                    diteruskan ke macOS tapi tidak perlu disentuh. Tombol power = selesai sekarang.
#   sudo ./igpu-ventura.sh session   sesi interaktif berakselerasi (seperti lab): driver + guest-desktop-on.sh.
#                                    INTERAKTIF (ketik YA/Y; lalu macOS dipakai langsung). Baru setelah `first` lolos.
#   sudo ./igpu-ventura.sh nodriver  seperti session, tapi TANPA driver iGPU (digambar CPU); keluar dengan tombol power.
#                                    INTERAKTIF (ketik YA).
#   sudo ./igpu-ventura.sh run [-y]  satu siklus tes otomatis (guest-test.sh), tanpa input.  Tanya YA kecuali -y.
#   sudo ./igpu-ventura.sh restore   kembalikan iGPU ke Linux secara manual                         tidak interaktif
#
# Disk: ventura.qcow2 dipakai LANGSUNG (tanpa overlay), sama dengan VM jendela (start-ventura.sh): kext dan berkas
# yang dipasang di jendela langsung terlihat di sesi, dan tidak ada sidik-jari/`init --force` yang bisa basi. Kedua VM
# tidak pernah jalan bersamaan (preflight menolak). Pengaman disk = snapshot internal qcow2 (pra-kext; buat satu lagi
# sebelum sesi pertama, lihat build-notes/FIRST-SESSION.txt). NVRAM (vars-ventura.fd) juga dipakai bersama, seperti lab.
#
''')
rep('''# terminal tempat kamu mengetik ikut mati. Hasil ada di lab/logs/latest/.''',
    '''# terminal tempat kamu mengetik ikut mati. Hasil ada di /home/USER/VMs/ventura/logs/latest/.''')
rep('''# Siklus berjalan sebagai unit systemd "igpu-lab", jadi tetap jalan walau''', '''# Siklus berjalan sebagai unit systemd "igpu-ventura", jadi tetap jalan walau''')

# ---- lokasi: VEN = folder Ventura (semua yang ditulis), LAB = lab Sequoia (hanya dibaca: QEMU, ROM, lab-input.py, kunci SSH)
rep('''LAB="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
VMDIR="$(dirname "$LAB")"
''', '''VEN="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
LAB="${LAB:-/home/USER/VMs/macos/lab}"       # HANYA DIBACA: qemu/, rom/igd.rom, lab-input.py, id_lab
VMDIR="$(dirname "$LAB")"                   # HANYA DIBACA: OVMF_CODE_4M.fd
GDIR="$VEN/guest"                           # skrip sisi-guest versi Ventura
LOGROOT="$VEN/logs"
''')
rep('''BASE_DISK="${BASE_DISK:-$VMDIR/mac_hdd_ng.img}"
LAB_DISK="${LAB_DISK:-$LAB/disk-overlay.qcow2}"
LAB_OC="${LAB_OC:-$LAB/OpenCore-lab.qcow2}"
LAB_VARS="${LAB_VARS:-$LAB/vars-lab.fd}"
''', '''LAB_DISK="${LAB_DISK:-$VEN/ventura.qcow2}"                 # disk penuh, dipakai langsung (lihat kepala berkas)
LAB_OC="${LAB_OC:-$VEN/OpenCore-ventura-pt.qcow2}"         # dibuat update-oc-ventura.sh
LAB_OC_NOAUTO="$VEN/OpenCore-ventura-pt-noauto.qcow2"
LAB_VARS="${LAB_VARS:-$VEN/vars-ventura.fd}"
''')
rep('''GUEST_ENV="$LAB/guest.env"                # berisi GUEST_USER=... (dibuat di tahap 2)
GUEST_TEST="${GUEST_TEST:-$LAB/guest-test.sh}"''', '''GUEST_ENV="$VEN/guest.env"                # berisi GUEST_USER=...
GUEST_TEST="${GUEST_TEST:-$GDIR/guest-test.sh}"''')
rep('''MAC="${MAC:-52:54:00:00:00:01}"''', '''MAC="${MAC:-52:54:00:13:07:01}"            # = start-ventura.sh, supaya macOS melihat kartu jaringan yang sama''')
rep('''HW_UUID="${HW_UUID:-00000000-0000-0000-0000-000000000000}"''',
    '''HW_UUID="${HW_UUID:-00000000-0000-0000-0000-000000000000}"   # = SystemUUID di config OpenCore Ventura (sama dengan lab; OpenCore yang menentukan)''')
rep('''SSH_PORT="${SSH_PORT:-2223}"
VNC="${VNC:-127.0.0.1:2}"''', '''SSH_PORT="${SSH_PORT:-2225}"
VNC="${VNC:-127.0.0.1:3}"''')
rep('''SESSION_DRIVER="${SESSION_DRIVER:-1}"       # 1 = muat XgFbMove + XeGfx (stage 1-7) saat sesi mulai         # detik; sesi berakhir sendiri setelah ini
''', '''SESSION_DRIVER="${SESSION_DRIVER:-1}"       # 1 = muat XgFbMove + XeGfx (stage 1-7) saat sesi mulai         # detik; sesi berakhir sendiri setelah ini
# Mode `first` (sesi pertama Ventura): langkah demi langkah dari host, tanpa memindah WindowServer ke GPU.
FIRST="${FIRST:-0}"
FIRST_MAX="${FIRST_MAX:-1200}"              # detik; batas seluruh sesi `first` (boot + langkah + waktu mengamati)
FIRST_STEPS="${FIRST_STEPS:-baseline compat fbmove xegfx stage:1 stage:2 stage:3 stage:4 stage:5 stage:6 stage:7 xgprobe mtlprobe gpupass caprobe summary}"
''')
rep('''UNIT=igpu-lab
DEADMAN=igpu-lab-deadman
OWNER="$(stat -c %U "$LAB")"
STATE="$LAB/.state"
''', '''UNIT=igpu-ventura
DEADMAN=igpu-ventura-deadman
OWNER="$(stat -c %U "$VEN")"
STATE="$VEN/.state"
''')
rep('''fingerprint() { stat -c '%s %Y' "$BASE_DISK"; }
''', '')
rep('''-o StrictHostKeyChecking=no -o UserKnownHostsFile="$LAB/known_hosts" -o LogLevel=ERROR''',
    '''-o StrictHostKeyChecking=no -o UserKnownHostsFile="$VEN/known_hosts" -o LogLevel=ERROR''')

# ---- preflight
rep('''  if [[ -f "$LAB_DISK" && -f "$LAB_OC" && -f "$LAB_VARS" ]]; then
    ok "disk/NVRAM/OpenCore lab ada"
    [[ "$(cat "$STATE/base.fingerprint" 2>/dev/null)" == "$(fingerprint)" ]] \\
      || no "disk utama ($BASE_DISK) berubah sejak 'init' -> overlay lab tidak valid. Jalankan: ./igpu-lab.sh init --force"
  else
    no "disk lab belum dibuat. Jalankan: ./igpu-lab.sh init"
  fi
''', '''  if [[ -f "$LAB_DISK" && -f "$LAB_OC" && -f "$LAB_VARS" ]]; then
    ok "disk/NVRAM/OpenCore Ventura ada ($(basename "$LAB_DISK"), $(basename "$LAB_OC"))"
  else
    no "berkas Ventura kurang: $LAB_DISK / $LAB_OC (./update-oc-ventura.sh) / $LAB_VARS"
  fi
  [[ -f "$LAB_OC_NOAUTO" ]] && ok "OpenCore tanpa autostart ada (mode first/nodriver/run)" || no "tidak ada $LAB_OC_NOAUTO (./update-oc-ventura.sh)"
  [[ -f "$LAB/lab-input.py" ]] && ok "lab-input.py (lab, dibaca saja)" || no "tidak ada $LAB/lab-input.py"
  [[ -z "$IGD_ROM" || -f "$IGD_ROM" ]] && ok "ROM IGD: ${IGD_ROM:-tanpa}" || no "ROM IGD tidak ada: $IGD_ROM"
  local gf; for gf in guest-test.sh guest-desktop-on.sh guest-desktop-report.sh first-step.sh guest-tools/autostart.sh guest-tools/gfx; do
    [[ -f "$GDIR/$gf" ]] || no "skrip guest kurang: $GDIR/$gf"; done
  [[ -d "$STATE" && -d "$LOGROOT" ]] || warn "folder state/log belum ada (dibuat otomatis saat siklus; atau ./igpu-ventura.sh init)"
''')
rep('''  systemctl is-active -q "$UNIT" && no "siklus lab sedang berjalan (unit $UNIT)"''',
    '''  systemctl is-active -q "$UNIT" && no "siklus Ventura sedang berjalan (unit $UNIT)"
  systemctl is-active -q igpu-lab && no "siklus lab Sequoia sedang berjalan (unit igpu-lab)"''')

# ---- init: tidak membuat disk apa pun
rep('''init() {
  pgrep -x qemu-system-x86 >/dev/null && die "matikan semua VM dulu"
  if [[ -e "$LAB_DISK" && "${1:-}" != --force ]]; then
    die "disk lab sudah ada. Pakai 'init --force' untuk membuat ulang (isi lab hilang)."
  fi
  mkdir -p "$STATE"
  rm -f "$LAB_DISK"
  qemu-img create -q -f qcow2 -b "$BASE_DISK" -F qcow2 "$LAB_DISK" || die "gagal membuat overlay"
  cp -f "$VMDIR/OpenCore/OpenCore.qcow2" "$LAB_OC"
  [[ -f "$LAB/config-lab.plist" ]] && "$LAB/update-oc-lab.sh"
  cp -f "$VMDIR/mac_vars.fd" "$LAB_VARS"
  fingerprint > "$STATE/base.fingerprint"
  log "Lab siap. Disk utama TIDAK disentuh; semua perubahan lab masuk ke:"
  log "  $LAB_DISK (overlay), $LAB_OC, $LAB_VARS"
  log "Catatan: kalau VM utama dijalankan lagi (./start-macos.sh), overlay ini jadi"
  log "tidak valid dan harus dibuat ulang dengan 'init --force'."
}
''', '''init() {
  # Ventura: tidak ada overlay dan tidak ada sidik jari. Hanya folder kerja + guest.env; disk, NVRAM dan image
  # OpenCore TIDAK dibuat/diubah di sini (image passthrough: ./update-oc-ventura.sh).
  mkdir -p "$STATE" "$LOGROOT"
  [[ -f "$GUEST_ENV" ]] || echo "GUEST_USER=macuser" > "$GUEST_ENV"
  log "Folder kerja siap: $STATE, $LOGROOT, $GUEST_ENV. Disk $LAB_DISK dipakai langsung (tanpa overlay)."
}
''')

# ---- detach/guard/restore: hanya nama dan lokasi log
rep('''  } > "$LAB/logs/host-dpcd-last.txt" 2>&1 || true''', '''  } > "$LOGROOT/host-dpcd-last.txt" 2>&1 || true''')
rep('''  systemd-inhibit --what=handle-power-key:handle-lid-switch:sleep:idle --who=igpu-lab \\''',
    '''  systemd-inhibit --what=handle-power-key:handle-lid-switch:sleep:idle --who=igpu-ventura \\''')
rep('''--unit="igpu-lab-audio-$$"''', '''--unit="igpu-ventura-audio-$$"''')

# ---- worker
rep('''  LOGDIR="$LAB/logs/$ts"; MON="$LOGDIR/monitor.sock"
  mkdir -p "$LOGDIR" "$STATE"; ln -sfn "$ts" "$LAB/logs/latest"
  chown -R "$OWNER": "$LAB/logs" "$STATE"
''', '''  LOGDIR="$LOGROOT/$ts"; MON="$LOGDIR/monitor.sock"
  mkdir -p "$LOGDIR" "$STATE"; ln -sfn "$ts" "$LOGROOT/latest"
  chown -R "$OWNER": "$LOGROOT" "$STATE"
''')
rep('''  log "== Siklus lab iGPU dimulai (kernel $(uname -r)) =="''',
    '''  log "== Siklus iGPU VENTURA dimulai (kernel $(uname -r); mode: $([[ "$FIRST" == 1 ]] && echo first || { [[ "$SESSION" == 1 ]] && echo "session driver=$SESSION_DRIVER desktop=$SESSION_DESKTOP" || echo run; }); OpenCore: $(basename "$LAB_OC")) =="''')
rep('''    chown -R "$OWNER": "$LAB/logs" "$STATE" "$LAB_DISK" "$LAB_VARS" 2>/dev/null''',
    '''    chown -R "$OWNER": "$LOGROOT" "$STATE" "$LAB_DISK" "$LAB_VARS" 2>/dev/null''')

# ---- run_vm
rep('''    -name macos-lab
''', '''    -name macos-ventura-pt
''')
rep('''          T=20 gssh "sudo mkdir -p /Library/XeGfx/lab && sudo tee /Library/XeGfx/lab/.new > /dev/null && sudo mv -f /Library/XeGfx/lab/.new /Library/XeGfx/lab/$(basename "$f")" < "$LAB/$f" 2>/dev/null''',
    '''          T=20 gssh "sudo mkdir -p /Library/XeGfx/lab && sudo tee /Library/XeGfx/lab/.new > /dev/null && sudo mv -f /Library/XeGfx/lab/.new /Library/XeGfx/lab/$(basename "$f")" < "$GDIR/$f" 2>/dev/null''')
rep('''sudo mv -f /usr/local/bin/.gfx.new /usr/local/bin/gfx' < "$LAB/guest-tools/gfx" 2>/dev/null''',
    '''sudo mv -f /usr/local/bin/.gfx.new /usr/local/bin/gfx' < "$GDIR/guest-tools/gfx" 2>/dev/null''')
rep('''        T=120 gssh 'bash -s' < "$LAB/guest-desktop-on.sh" > "$VDIR/guest-desktop-on$sfx.log" 2>&1''',
    '''        T=120 gssh 'bash -s' < "$GDIR/guest-desktop-on.sh" > "$VDIR/guest-desktop-on$sfx.log" 2>&1''')
rep('''gssh 'bash -s' < "$LAB/guest-desktop-report.sh"''', '''gssh 'bash -s' < "$GDIR/guest-desktop-report.sh"''', n=2)

# mode first: langkah demi langkah, sebelum cabang load_guest
rep('''    if [[ $have_ssh == 1 && "$SESSION_DRIVER" == 1 ]]; then
      load_guest ""
    fi
''', '''    # VENTURA, mode first: satu langkah = satu panggilan SSH. Nama langkah dicatat di host.log dan di-sync SEBELUM
    # langkah dikirim, keluaran tiap langkah di $VDIR/first-NN-<langkah>.log; guest sendiri mencatat + sync di
    # /Library/XeGfx/lab/first-steps.log. Berhenti di langkah pertama yang gagal/macet; tidak ada yang diulang.
    first_steps() {
      local n=0 st name arg rc t f
      T=20 gssh "sudo mkdir -p /Library/XeGfx/lab && sudo tee /Library/XeGfx/lab/.new > /dev/null && sudo chmod 755 /Library/XeGfx/lab/.new && sudo mv -f /Library/XeGfx/lab/.new /Library/XeGfx/lab/first-step.sh && sync" < "$GDIR/first-step.sh" 2>/dev/null \\
        || { log "first: gagal mengirim first-step.sh ke guest; tidak ada yang dimuat."; return 1; }
      for st in $FIRST_STEPS; do
        alive || { log "first: QEMU sudah berhenti sebelum langkah '$st'."; return 1; }
        [[ -e "$STATE/stop" ]] && { log "first: tombol power, berhenti sebelum langkah '$st'."; return 1; }
        n=$((n + 1)); name="${st%%:*}"; arg=""; [[ "$st" == *:* ]] && arg="${st##*:}"
        f="$VDIR/first-$(printf '%02d' "$n")-$name${arg:+$arg}.log"
        case "$name" in stage) t=130 ;; mtlprobe) t=160 ;; gpupass) t=160 ;; caprobe) t=400 ;; xgprobe) t=90 ;; *) t=60 ;; esac
        log "first: LANGKAH $n '$name $arg' DIMULAI (batas ${t}s)"; sync
        T="$t" gssh "bash /Library/XeGfx/lab/first-step.sh $name $arg" > "$f" 2>&1; rc=$?
        sync -f "$VDIR" 2>/dev/null
        log "first: LANGKAH $n '$name $arg' selesai rc=$rc -> $(grep -a '^HASIL:' "$f" | tail -1 | cut -c1-160)"
        if [[ $rc != 0 ]]; then
          [[ $rc == 124 || $rc == 255 ]] && log "first: langkah macet (124) atau SSH putus (255): guest hang atau panic? lihat serial.log."
          log "first: BERHENTI di langkah $n '$name $arg'. Langkah berikutnya tidak dijalankan."
          return 1
        fi
      done
      log "first: SEMUA langkah lolos ($n). WindowServer TIDAK dipindah ke GPU (itu mode session)."
    }
    # Penjaga panic (semua mode sesi Ventura, sejak fase 6; sebelumnya hanya mode first): dengan debug=0x100 guest yang panic berhenti menunggu debugger selamanya. Begitu serial.log
    # memuat "panic(cpu", akhiri sesi lewat jalur tombol power ($STATE/stop) supaya layar segera kembali ke KDE.
    ( while alive && [[ ! -e "$STATE/stop" ]]; do
        if grep -qa 'panic(cpu' "$VDIR/serial.log" 2>/dev/null; then
          log "guest PANIC (lihat serial.log). Mengakhiri sesi dan kembali ke Linux."; sleep 4; sync; touch "$STATE/stop"; pkill -f "ssh .*-p $SSH_PORT .*127\\.0\\.0\\.1" 2>/dev/null; break
        fi; sleep 2
      done ) &
    if [[ $have_ssh == 1 && "$FIRST" == 1 ]]; then
      first_steps; log "first: hasil langkah = $?. Sesi tetap hidup sampai batas ${SESSION_MAX}s, guest mati, atau tombol power."
      T=30 gssh 'sudo cat /Library/XeGfx/lab/first-steps.log' > "$VDIR/guest-first-steps.log" 2>/dev/null
      T=30 gssh 'sudo tail -c 4000000 /tmp/nvmtl.log' > "$VDIR/nvmtl.log" 2>/dev/null
    elif [[ $have_ssh == 1 && "$SESSION_DRIVER" == 1 ]]; then
      # sesi baru: penanda "desktop GPU gagal" dari sesi lalu dihapus (penjaga di guest menulisnya sebelum me-reboot guest
      # ke jalur CPU; selama sesi yang sama guest-desktop-on.sh menolak mencoba lagi)
      T=8 gssh 'sudo rm -f /Library/XeGfx/lab/gpu-desktop-failed' >/dev/null 2>&1
      # fase 9 (autostart guest): blokir autostart dari sesi lalu dilepas di sini, kecuali kalau baru dibuat di boot ini
      T=8 gssh '[ -e /var/run/igpu-lab-autoblock-new ] || sudo rm -f /Library/XeGfx/lab/autostart-blocked' >/dev/null 2>&1
      load_guest ""
    fi
''')
# restart dari dalam guest: di mode first tidak ada pemuatan ulang otomatis
rep('''          log "macOS di-restart dari dalam (ke-$nreboot)."''',
    '''          log "macOS di-restart dari dalam (ke-$nreboot)."
          local gm; gm=$(T=6 gssh 'cat /Library/XeGfx/lab/gpu-desktop-failed 2>/dev/null' 2>/dev/null)
          [[ -n "$gm" ]] && log "PENJAGA GUEST: WindowServer crash-loop di GPU -> guest di-reboot ke desktop CPU ($gm). Driver dimuat lagi, desktop TIDAK dipindah."''')
rep('''      if [[ $have_ssh == 1 && "$SESSION_DRIVER" == 1 && -n "$boot0" ]] && (( tick % 10 == 3 )); then''',
    '''      if [[ $have_ssh == 1 && "$SESSION_DRIVER" == 1 && "$FIRST" != 1 && -n "$boot0" ]] && (( tick % 10 == 3 )); then''')
# di mode first: kalau guest boot ulang sendiri (panic), catat sekali
rep('''      # potret berkala, supaya laporan tetap ada kalau sesi diakhiri dengan Shut Down dari dalam macOS''',
    '''      if [[ $have_ssh == 1 && "$FIRST" == 1 && -n "$boot0" ]] && (( tick % 10 == 3 )); then
        bootn=$(T=6 gssh '[ -e /var/run/igpu-lab-loaded ] && echo ada || echo hilang' 2>/dev/null)
        if [[ "$bootn" == hilang ]]; then
          T=8 gssh 'sudo touch /var/run/igpu-lab-loaded' >/dev/null 2>&1; nreboot=$((nreboot + 1))
          log "first: guest BOOT ULANG sendiri (ke-$nreboot; panic?). Tidak ada yang dimuat lagi."
        fi
      fi
      # potret berkala, supaya laporan tetap ada kalau sesi diakhiri dengan Shut Down dari dalam macOS''')
# akhir sesi: di mode first selalu ambil nvmtl.log dan catatan langkah
rep('''      [[ $have_ssh == 1 ]] && T=60 gssh 'cd /Library/Logs/DiagnosticReports 2>/dev/null && tar -cf - . 2>/dev/null' > "$VDIR/guest-diagnostic-reports.tar" 2>/dev/null
      log "Mematikan guest..."''',
    '''      # Sesi 4 (29 Nov 13:54): setelah tombol power, keempat pengambilan log gagal ("Connection timed out during banner
      # exchange") dan guest baru mati lewat system_powerdown. Sebabnya belum diketahui (guest tidur/terkunci?). Jadi:
      # bangunkan (tombol shift lewat monitor) dan tunggu SSH menjawab, maks ~40 dtk, sebelum mengambil apa pun.
      if [[ $have_ssh == 1 ]] && grep -qa 'panic(cpu' "$VDIR/serial.log" 2>/dev/null; then
        have_ssh=0; log "Guest panic: tidak ada pengambilan log lewat SSH (serial.log sudah memuat panic-nya)."
      fi
      if [[ $have_ssh == 1 ]]; then
        local okssh=0 w
        for w in 1 2 3 4 5 6; do T=8 gssh true 2>/dev/null && { okssh=1; break; }; hmp "sendkey shift"; sleep 2; done
        [[ $okssh == 1 ]] && log "SSH guest menjawab (percobaan $w); mengambil log akhir." || log "SSH guest TIDAK menjawab di akhir sesi; log akhir dilewati (yang berkala tetap ada)."
        [[ $okssh == 1 ]] || have_ssh=0
      fi
      [[ $have_ssh == 1 && "$FIRST" == 1 ]] && { T=30 gssh 'sudo cat /Library/XeGfx/lab/first-steps.log' > "$VDIR/guest-first-steps.log" 2>/dev/null
        T=40 gssh 'bash /Library/XeGfx/lab/first-step.sh summary' > "$VDIR/first-akhir-summary.log" 2>&1
        T=40 gssh 'sudo tail -c 8000000 /tmp/nvmtl.log' > "$VDIR/.nvmtl.tmp" 2>/dev/null && mv -f "$VDIR/.nvmtl.tmp" "$VDIR/nvmtl.log"; }
      [[ $have_ssh == 1 ]] && T=60 gssh 'cd /Library/Logs/DiagnosticReports 2>/dev/null && tar -cf - . 2>/dev/null' > "$VDIR/guest-diagnostic-reports.tar" 2>/dev/null
      log "Mematikan guest..."''')

# ---- fase 8: gerbang desktop = baris penanda khusus dari guest-test.sh, cocok persis seluruh baris. Dulu
# grep -q 'mtlprobe exit 0' di mana saja: baris "gpupass: mtlprobe exit 0, ..." ikut cocok walau gerbang gagal (sesi 17:37).
rep("""      if [[ "$SESSION_DESKTOP" == 1 ]] && grep -q 'mtlprobe exit 0' "$VDIR/guest-test$sfx.log"; then
""", """      log "Gerbang desktop: $(grep -a '^GERBANG-DESKTOP: ' "$VDIR/guest-test$sfx.log" | tail -1 | cut -c1-120)"
      if [[ "$SESSION_DESKTOP" == 1 ]] && grep -qax 'GERBANG-DESKTOP: LOLOS' "$VDIR/guest-test$sfx.log"; then
""")
rep("""$(grep -E 'mtlprobe exit' "$VDIR/guest-test$sfx.log" | cut -c1-16)"
""", """$(grep -aE '^mtlprobe exit' "$VDIR/guest-test$sfx.log" | cut -c1-16)"
""")

# ---- fase 9: autostart guest Ventura menjalankan guest-test.sh + guest-desktop-on.sh sendiri; host mengirim ketiganya
# dan mengambil keluaran guest-test.sh versi autostart
rep("""        for f in guest-desktop-on.sh guest-tools/autostart.sh; do
""", """        for f in guest-test.sh guest-desktop-on.sh guest-tools/autostart.sh; do
""")
rep("""      T=10 gssh 'sudo tail -40 /Library/XeGfx/lab/autostart.log 2>/dev/null' > "$VDIR/guest-autostart$sfx.log" 2>/dev/null
""", """      T=10 gssh 'sudo tail -40 /Library/XeGfx/lab/autostart.log 2>/dev/null' > "$VDIR/guest-autostart$sfx.log" 2>/dev/null
      case "$auto" in done|running|failed*)
        T=15 gssh 'sudo cat /Library/XeGfx/lab/autostart-test.log 2>/dev/null' > "$VDIR/guest-test$sfx.log" 2>/dev/null
        log "Autostart macOS: $auto | $(grep -a '^GERBANG-DESKTOP: ' "$VDIR/guest-test$sfx.log" | tail -1 | cut -c1-100)" ;;
      esac
""")

# ---- main
rep('''  init)      init "${2:-}" ;;
  run|session|nodriver)
    [[ $EUID == 0 ]] || die "jalankan dengan sudo"
    preflight || die "preflight gagal, perbaiki dulu yang bertanda [GAGAL]"
    [[ "$1" == session || "$1" == nodriver ]] && SESSION=1
''', '''  init)      init ;;
  run|session|nodriver|first)
    [[ $EUID == 0 ]] || die "jalankan dengan sudo"
    preflight || die "preflight gagal, perbaiki dulu yang bertanda [GAGAL]"
    [[ "$1" == session || "$1" == nodriver || "$1" == first ]] && SESSION=1
    # first: sesi pertama Ventura. Driver dimuat host langkah demi langkah (first_steps), desktop TIDAK dipindah ke GPU,
    # batas waktu pendek (FIRST_MAX), autostart guest mati (image -igpunoauto).
    [[ "$1" == first ]] && { FIRST=1; SESSION_DESKTOP=0; SESSION_MAX="$FIRST_MAX"; }
''')
rep('''    if [[ "$SESSION" != 1 || "$SESSION_DRIVER" == 0 ]] && [[ "$LAB_OC" == "$LAB/OpenCore-lab.qcow2" && -f "$LAB/OpenCore-lab-noauto.qcow2" ]]; then
      LAB_OC="$LAB/OpenCore-lab-noauto.qcow2"; fi
''', '''    if [[ "$SESSION" != 1 || "$SESSION_DRIVER" == 0 || "$FIRST" == 1 ]] && [[ "$LAB_OC" == "$VEN/OpenCore-ventura-pt.qcow2" && -f "$LAB_OC_NOAUTO" ]]; then
      LAB_OC="$LAB_OC_NOAUTO"; fi
    if [[ "$1" == first && "${2:-}" != -y ]]; then
      echo
      echo "SESI PERTAMA VENTURA (mode first): KDE dimatikan, macOS 13 mengambil alih layar laptop."
      echo "Semua aplikasi yang terbuka akan tertutup. Simpan pekerjaanmu dulu."
      echo "Yang terjadi sendiri: boot dengan iGPU terpasang, lalu kext dimuat SATU per SATU dari host lewat SSH"
      echo "(XgCompat13, XgFbMove, XeGfx, stage 1-7, xgprobe, mtlprobe). Desktop TIDAK dipindah ke GPU."
      echo "Tidak perlu menyentuh apa pun. Selesai sendiri paling lama $((FIRST_MAX / 60)) menit, lalu KDE kembali."
      echo "Tombol power sekali = selesai sekarang dan kembali ke Linux. Kalau layar tidak kembali, laptop reboot sendiri."
      echo "Kalau guest panic, itu tercatat (serial.log) dan laptop TETAP kembali ke KDE."
      read -r -p "Ketik YA (atau Y) untuk lanjut: " a; [[ "${a^^}" == YA || "${a^^}" == Y ]] || die "dibatalkan"
    fi
''')
rep('''    if [[ "$1" == nodriver && "${2:-}" != -y ]]; then''', '''    if [[ "$1" == first ]]; then :
    elif [[ "$1" == nodriver && "${2:-}" != -y ]]; then''')
rep('''    envs=(); for v in PANEL_VTOTAL DIAG SESSION SESSION_DESKTOP SESSION_DRIVER SESSION_MAX HOLD_SECS VARIANTS IGD_ROM IGD AUDIO QEMU BASE_DISK LAB_DISK LAB_OC LAB_VARS OVMF_CODE SSH_KEY GUEST_TEST RAM SMP \\''',
    '''    envs=(); for v in PANEL_VTOTAL DIAG SESSION SESSION_DESKTOP SESSION_DRIVER SESSION_MAX FIRST FIRST_MAX FIRST_STEPS HOLD_SECS VARIANTS IGD_ROM IGD AUDIO QEMU LAB LAB_DISK LAB_OC LAB_VARS OVMF_CODE SSH_KEY GUEST_TEST RAM SMP \\''')
rep('''    systemd-run -q --unit="$UNIT" --collect "${envs[@]}" "$LAB/igpu-lab.sh" _worker \\''',
    '''    systemd-run -q --unit="$UNIT" --collect "${envs[@]}" "$VEN/igpu-ventura.sh" _worker \\''')
rep('''    echo "Siklus dimulai (unit $UNIT). Layar akan mati sebentar lagi. Log: $LAB/logs/latest/"''',
    '''    echo "Siklus dimulai (unit $UNIT). Layar akan mati sebentar lagi. Log: $LOGROOT/latest/"''')
rep('''  *) sed -n '2,16p' "$0" | sed 's/^# \\{0,1\\}//'; exit 2 ;;''', '''  *) sed -n '2,31p' "$0" | sed 's/^# \\{0,1\\}//'; exit 2 ;;''')
open(DST, "w").write(s)
print("ditulis:", DST, len(s.splitlines()), "baris")
