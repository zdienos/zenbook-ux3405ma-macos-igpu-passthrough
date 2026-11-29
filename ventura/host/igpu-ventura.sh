#!/usr/bin/env bash
# Passthrough iGPU (Intel Arc Meteor Lake 8086:7d55) ke VM macOS 13 VENTURA.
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
# PENTING: iGPU ini satu-satunya GPU. Selama "run", sesi grafis (KDE) DIMATIKAN
# dan layar laptop gelap / dipakai macOS. Simpan semua pekerjaan dulu.
# Siklus berjalan sebagai unit systemd "igpu-ventura", jadi tetap jalan walau
# terminal tempat kamu mengetik ikut mati. Hasil ada di /home/USER/VMs/ventura/logs/latest/.
#
# Pengaman: kalau layar tidak kembali, laptop reboot sendiri (AUTO_REBOOT=1).
# Ada juga timer "deadman" yang me-reboot kalau skrip macet total.
# Tidak ada perubahan permanen di host (tanpa edit cmdline/modprobe.d).
set -uo pipefail

VEN="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
LAB="${LAB:-/home/USER/VMs/macos/lab}"       # HANYA DIBACA: qemu/, rom/igd.rom, lab-input.py, id_lab
VMDIR="$(dirname "$LAB")"                   # HANYA DIBACA: OVMF_CODE_4M.fd
GDIR="$VEN/guest"                           # skrip sisi-guest versi Ventura
LOGROOT="$VEN/logs"

IGD="${IGD:-0000:00:02.0}"
AUDIO="${AUDIO:-0000:00:1f.3}"            # pakai komponen i915 (HDMI audio); dilepas dulu
CAMERA_BUS="${CAMERA_BUS:-ehci}"; CAMERA="${CAMERA-}"   # webcam USB TIDAK diteruskan (default sejak 28 Nov: usb-host tak mengalirkan videonya). Coba lagi: CAMERA=3277:0055
QEMU="${QEMU:-$LAB/qemu/bin/qemu-system-x86_64}"
LAB_DISK="${LAB_DISK:-$VEN/ventura.qcow2}"                 # disk penuh, dipakai langsung (lihat kepala berkas)
LAB_OC="${LAB_OC:-$VEN/OpenCore-ventura-pt.qcow2}"         # dibuat update-oc-ventura.sh
LAB_OC_NOAUTO="$VEN/OpenCore-ventura-pt-noauto.qcow2"
LAB_VARS="${LAB_VARS:-$VEN/vars-ventura.fd}"
# Firmware debug buatan sendiri (log rinci ke serial) kalau ada; kalau tidak, OVMF bawaan VM.
OVMF_CODE="${OVMF_CODE:-$([[ -f $LAB/rom/OVMF_CODE_debug.fd ]] && echo "$LAB/rom/OVMF_CODE_debug.fd" || echo "$VMDIR/OVMF_CODE_4M.fd")}"
SSH_KEY="${SSH_KEY:-$LAB/id_lab}"
GUEST_ENV="$VEN/guest.env"                # berisi GUEST_USER=...
GUEST_TEST="${GUEST_TEST:-$GDIR/guest-test.sh}"
# Option ROM untuk IGD (IgdAssignmentDxe [+ GOP Intel]); kosongkan (IGD_ROM=) untuk tanpa ROM.
IGD_ROM="${IGD_ROM-$LAB/rom/igd.rom}"

RAM="${RAM:-12288}"
SMP="${SMP:-8,sockets=1,cores=4,threads=2}"
PCORES="${PCORES:-0-11}"
MAC="${MAC:-52:54:00:13:07:01}"            # = start-ventura.sh, supaya macOS melihat kartu jaringan yang sama
HW_UUID="${HW_UUID:-00000000-0000-0000-0000-000000000000}"   # = SystemUUID di config OpenCore Ventura (sama dengan lab; OpenCore yang menentukan)
SSH_PORT="${SSH_PORT:-2225}"
VNC="${VNC:-127.0.0.1:3}"
PHYS_BITS="${PHYS_BITS:-39}"              # = lebar alamat IOMMU host (dmar0)

BOOT_TIMEOUT="${BOOT_TIMEOUT:-150}"       # detik menunggu SSH guest
BOOT_WAIT="${BOOT_WAIT:-60}"              # detik menunggu kalau SSH belum disiapkan
GUEST_TIMEOUT="${GUEST_TIMEOUT:-300}"     # batas waktu guest-test.sh
TOTAL_TIMEOUT="${TOTAL_TIMEOUT:-420}"     # batas per varian
AUTO_REBOOT="${AUTO_REBOOT:-1}"
# Varian yang dijalankan berurutan dalam satu siklus (satu kali layar gelap):
#   plain   tanpa ROM            nogop    ROM IgdAssignmentDxe saja
#   gop     ROM + GOP Intel      gop-lpc  gop + ID chipset (LPC) asli host di guest
#   gop-lpc-solo  gop-lpc tanpa VGA tiruan (iGPU satu-satunya layar)
VARIANTS="${VARIANTS:-gop-lpc-solo}"
# Mode sesi interaktif (./igpu-lab.sh session): keyboard/mouse/touchpad diteruskan ke macOS.
SESSION="${SESSION:-0}"
SESSION_MAX="${SESSION_MAX:-28800}"        # detik (8 jam); sesi berakhir sendiri setelah ini
# Refresh panel untuk sesi: 0 = biarkan pilihan firmware VM (120 Hz); selain itu = VTOTAL baru yang ditulis host
# ~12 dtk setelah VM start, sebelum driver macOS mengukur refresh. Panel ini: 3648 = 60 Hz, 1824 = 120 Hz.
PANEL_VTOTAL="${PANEL_VTOTAL:-0}"
SESSION_DESKTOP="${SESSION_DESKTOP:-1}"     # 1 = setelah driver termuat, serahkan desktop ke GPU Intel (akselerasi)
SESSION_DRIVER="${SESSION_DRIVER:-1}"       # 1 = muat XgFbMove + XeGfx (stage 1-7) saat sesi mulai         # detik; sesi berakhir sendiri setelah ini
# Mode `first` (sesi pertama Ventura): langkah demi langkah dari host, tanpa memindah WindowServer ke GPU.
FIRST="${FIRST:-0}"
FIRST_MAX="${FIRST_MAX:-1200}"              # detik; batas seluruh sesi `first` (boot + langkah + waktu mengamati)
FIRST_STEPS="${FIRST_STEPS:-baseline compat fbmove xegfx stage:1 stage:2 stage:3 stage:4 stage:5 stage:6 stage:7 xgprobe mtlprobe gpupass caprobe summary}"
INPUT_ARGS=()
HOLD_SECS="${HOLD_SECS:-20}"               # jeda setelah tes, supaya layar laptop sempat diamati
# OpenCore lab (config-lab.plist) sudah auto-boot macOS. PICKER_KEYS hanya cadangan,
# contoh: PICKER_KEYS="right ret" untuk memilih entri secara manual.
PICKER_DELAY="${PICKER_DELAY:-25}"
PICKER_KEYS="${PICKER_KEYS:-}"

UNIT=igpu-ventura
DEADMAN=igpu-ventura-deadman
OWNER="$(stat -c %U "$VEN")"
STATE="$VEN/.state"

# DIAG=1: setiap baris log langsung di-sync ke disk, supaya tetap ada kalau host reset mendadak.
DIAG="${DIAG:-1}"
log()  { printf '[%s] %s\n' "$(date +%T)" "$*"; [[ "$DIAG" == 1 && -n "${LOGDIR:-}" ]] && sync -f "$LOGDIR" 2>/dev/null; return 0; }
die()  { log "GAGAL: $*"; exit 1; }
drv()  { local l; l="$(readlink "/sys/bus/pci/devices/$1/driver" 2>/dev/null)" && basename "$l" || echo none; }
sysw() { # sysw <file> <nilai> : tulis ke sysfs, catat kalau gagal
  if ! printf '%s' "$2" > "$1" 2>/dev/null; then log "  (gagal tulis '$2' -> $1)"; return 1; fi
}
hmp() { printf '%s\n' "$1" | timeout 5 socat - "UNIX-CONNECT:$MON" >/dev/null 2>&1; }
gssh() { timeout "${T:-20}" ssh -i "$SSH_KEY" -p "$SSH_PORT" -o BatchMode=yes -o ConnectTimeout=5 \
           -o StrictHostKeyChecking=no -o UserKnownHostsFile="$VEN/known_hosts" -o LogLevel=ERROR \
           "$GUEST_USER@127.0.0.1" "$@"; }

# ---------------------------------------------------------------- preflight
preflight() {
  local bad=0 g
  ok()   { printf '  [ok]   %s\n' "$*"; }
  warn() { printf '  [!]    %s\n' "$*"; }
  no()   { printf '  [GAGAL] %s\n' "$*"; bad=1; }

  [[ -x "$QEMU" ]] && ok "QEMU lab: $("$QEMU" --version | head -1)" || no "QEMU lab belum ada: $QEMU"
  [[ "$(cat /sys/bus/pci/devices/$IGD/vendor):$(cat /sys/bus/pci/devices/$IGD/device)" == 0x8086:0x7d55 ]] \
    && ok "iGPU $IGD = 8086:7d55, driver: $(drv "$IGD")" || warn "iGPU bukan 8086:7d55 (driver: $(drv "$IGD"))"
  g="$(basename "$(readlink /sys/bus/pci/devices/$IGD/iommu_group)")"
  [[ "$(ls /sys/kernel/iommu_groups/$g/devices | wc -l)" == 1 ]] \
    && ok "IOMMU group $g hanya berisi iGPU" || no "IOMMU group $g berisi perangkat lain"
  modinfo vfio-pci >/dev/null 2>&1 && ok "modul vfio-pci tersedia" || no "modul vfio-pci tidak ada"
  [[ -e /dev/kvm ]] && ok "/dev/kvm ada" || no "/dev/kvm tidak ada"
  for t in socat setpriv prlimit systemd-run fuser ssh; do command -v $t >/dev/null || no "perintah '$t' tidak ada"; done
  [[ -f "$OVMF_CODE" ]] && ok "OVMF: $OVMF_CODE" || no "OVMF tidak ada"
  if [[ -f "$LAB_DISK" && -f "$LAB_OC" && -f "$LAB_VARS" ]]; then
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
  if [[ -f "$SSH_KEY" && -f "$GUEST_ENV" ]]; then ok "SSH guest siap (tes otomatis aktif)"
  else warn "SSH guest belum disiapkan (tahap 2): siklus hanya boot ${BOOT_WAIT}s + screenshot"; fi
  pgrep -x qemu-system-x86 >/dev/null && no "ada VM macOS yang sedang jalan; matikan dulu"
  systemctl is-active -q "$UNIT" && no "siklus Ventura sedang berjalan (unit $UNIT)"
  systemctl is-active -q igpu-lab && no "siklus lab Sequoia sedang berjalan (unit igpu-lab)"
  return $bad
}

# --------------------------------------------------------------------- init
init() {
  # Ventura: tidak ada overlay dan tidak ada sidik jari. Hanya folder kerja + guest.env; disk, NVRAM dan image
  # OpenCore TIDAK dibuat/diubah di sini (image passthrough: ./update-oc-ventura.sh).
  mkdir -p "$STATE" "$LOGROOT"
  [[ -f "$GUEST_ENV" ]] || echo "GUEST_USER=macuser" > "$GUEST_ENV"
  log "Folder kerja siap: $STATE, $LOGROOT, $GUEST_ENV. Disk $LAB_DISK dipakai langsung (tanpa overlay)."
}

# ------------------------------------------------------------ detach/restore
detach_igpu() {
  mkdir -p "$STATE"
  log "Menghentikan sesi grafis..."
  systemctl stop display-manager 2>/dev/null
  local s
  for s in $(loginctl list-sessions --no-legend | awk '$4=="seat0"{print $1}'); do
    loginctl terminate-session "$s" 2>/dev/null
  done
  local i
  for i in $(seq 15); do fuser /dev/dri/* >/dev/null 2>&1 || break; sleep 1; done
  if fuser /dev/dri/* >/dev/null 2>&1; then
    log "Masih ada proses memegang GPU, mengirim SIGTERM:"; fuser -v /dev/dri/* 2>&1 | sed 's/^/    /'
    fuser -k -TERM /dev/dri/* >/dev/null 2>&1; sleep 3
    fuser /dev/dri/* >/dev/null 2>&1 && { log "GPU masih dipakai, batal."; return 1; }
  fi

  local ad; ad="$(drv "$AUDIO")"
  if [[ "$ad" != none ]]; then
    echo "$ad" > "$STATE/audio.driver"
    log "Melepas audio $AUDIO ($ad)..."
    sysw "/sys/bus/pci/drivers/$ad/unbind" "$AUDIO"
  fi

  # potret DPCD kecerahan panel selagi i915 masih memegangnya (hanya membaca), sebagai pembanding untuk driver macOS
  { echo "host brightness $(cat /sys/class/backlight/intel_backlight/brightness 2>/dev/null)/$(cat /sys/class/backlight/intel_backlight/max_brightness 2>/dev/null)"
    for a in 0x300 0x340 0x350 0x700 0x720 0x730; do
      printf '%03x:' "$a"; timeout 5 dd if=/dev/drm_dp_aux0 bs=1 skip=$((a)) count=16 2>/dev/null | od -An -tx1; done
  } > "$LOGROOT/host-dpcd-last.txt" 2>&1 || true
  log "Melepas konsol framebuffer..."
  local v
  for v in /sys/class/vtconsole/vtcon*; do
    grep -q 'frame buffer' "$v/name" 2>/dev/null && sysw "$v/bind" 0
  done

  log "Memindahkan $IGD: $(drv "$IGD") -> vfio-pci..."
  modprobe vfio-pci || return 1
  sysw "/sys/bus/pci/devices/$IGD/driver_override" vfio-pci || return 1
  [[ "$(drv "$IGD")" != none ]] && sysw "/sys/bus/pci/devices/$IGD/driver/unbind" "$IGD"
  sysw /sys/bus/pci/drivers_probe "$IGD"
  [[ "$(drv "$IGD")" == vfio-pci ]] || { log "iGPU tidak terikat ke vfio-pci (sekarang: $(drv "$IGD"))"; return 1; }
  local g; g="$(basename "$(readlink /sys/bus/pci/devices/$IGD/iommu_group)")"
  chown "$OWNER" "/dev/vfio/$g"
  log "iGPU sekarang milik vfio-pci."
}

# Berlaku di semua mode: tombol power TIDAK mematikan laptop selama siklus, tetapi
# mengakhiri siklus dengan rapi (mode run: batalkan tes; mode session: akhiri sesi).
guard_start() {
  rm -f "$STATE/stop"
  python3 "$LAB/lab-input.py" powerkey "$STATE/stop" >> "$LOGDIR/input.log" 2>&1 &
  echo $! >> "$STATE/input.pids"
  systemd-inhibit --what=handle-power-key:handle-lid-switch:sleep:idle --who=igpu-ventura \
    --why="siklus passthrough macOS" --mode=block sleep $((SESSION_MAX + TOTAL_TIMEOUT + 900)) >/dev/null 2>&1 &
  echo $! >> "$STATE/input.pids"
  if [[ "$SESSION" != 1 ]]; then
    local me=$$
    ( while [[ ! -e "$STATE/stop" ]]; do sleep 1; done; kill -TERM "$me" 2>/dev/null ) &
    echo $! >> "$STATE/input.pids"
  fi
  log "Tombol power: mengakhiri siklus dan kembali ke Linux (tidak mematikan laptop)."
}

# Teruskan keyboard, mouse USB dan touchpad ke VM (evdev).
input_start() {
  local kbd tp m n=0 nodes=()
  rm -f "$STATE/tp.ready" "$STATE/input.nodes"
  kbd="$("$LAB/lab-input.py" find "keyd virtual keyboard")" || kbd="$("$LAB/lab-input.py" find "AT Translated")" || kbd=""
  INPUT_ARGS=(-device usb-mouse,bus=xhci.0)
  if [[ -n "$kbd" ]]; then
    INPUT_ARGS+=(-object "input-linux,id=kbd0,evdev=$kbd,grab_all=on,repeat=on,grab-toggle=scrolllock"); nodes+=("$kbd")
    log "Keyboard: $kbd"
  else log "PERINGATAN: keyboard tidak ditemukan"; fi
  for m in /dev/input/by-path/*usb*-event-mouse; do
    [[ -e "$m" ]] || continue
    m="$(readlink -f "$m")"; [[ " ${nodes[*]} " == *" $m "* ]] && continue
    n=$((n+1)); INPUT_ARGS+=(-object "input-linux,id=mouse$n,evdev=$m"); nodes+=("$m"); log "Mouse USB: $m"
  done
  python3 "$LAB/lab-input.py" touchpad "$STATE/tp.ready" >> "$LOGDIR/input.log" 2>&1 &
  echo $! >> "$STATE/input.pids"
  for _ in $(seq 30); do [[ -s "$STATE/tp.ready" ]] && break; sleep 0.2; done
  if [[ -s "$STATE/tp.ready" ]]; then
    tp="$(head -1 "$STATE/tp.ready")"
    INPUT_ARGS+=(-object "input-linux,id=touchpad,evdev=$tp"); nodes+=("$tp"); log "Touchpad -> mouse virtual: $tp"
  else log "PERINGATAN: touchpad tidak bisa diteruskan (lihat input.log)"; fi
  printf '%s\n' "${nodes[@]}" > "$STATE/input.nodes"
  chown "$OWNER" "${nodes[@]}" 2>/dev/null
  # Webcam: perangkat USB standar (UVC), diteruskan apa adanya (usb-host). Linux kehilangan kameranya selama sesi dan
  # mendapatkannya lagi saat QEMU berhenti. Gagal membukanya tidak menggagalkan sesi.
  rm -f "$STATE/usb.nodes"
  if [[ "$SESSION" == 1 && -n "$CAMERA" ]]; then
    local d v="${CAMERA%%:*}" pr="${CAMERA##*:}" un=""
    for d in /sys/bus/usb/devices/*; do
      [[ -f "$d/idVendor" && "$(cat "$d/idVendor")" == "$v" && "$(cat "$d/idProduct")" == "$pr" ]] || continue
      un="$(printf '/dev/bus/usb/%03d/%03d' "$(cat "$d/busnum")" "$(cat "$d/devnum")")"; break
    done
    if [[ -n "$un" && -e "$un" ]]; then
      chown "$OWNER" "$un" && echo "$un" > "$STATE/usb.nodes"
      INPUT_ARGS+=(-device "usb-host,vendorid=0x$v,productid=0x$pr,bus=${CAMERA_BUS:-ehci}.0,id=cam0"); log "Kamera: $CAMERA ($un) -> macOS lewat ${CAMERA_BUS:-ehci}"
    else log "Kamera $CAMERA tidak ditemukan; dilewati"; fi
  fi
}

input_stop() {
  local p n
  for p in $(cat "$STATE/input.pids" 2>/dev/null); do kill "$p" 2>/dev/null; done
  for n in $(cat "$STATE/input.nodes" 2>/dev/null); do [[ -e "$n" ]] && chown root:input "$n" 2>/dev/null; done
  for n in $(cat "$STATE/usb.nodes" 2>/dev/null); do [[ -e "$n" ]] && chown root:root "$n" 2>/dev/null; done
  rm -f "$STATE/input.pids" "$STATE/input.nodes" "$STATE/tp.ready" "$STATE/usb.nodes"
}

restore_igpu() {
  log "== Mengembalikan iGPU ke Linux =="
  local p; p="$(cat "$STATE/qemu.pid" 2>/dev/null)"
  if [[ -n "$p" ]] && kill -0 "$p" 2>/dev/null; then
    log "Mematikan QEMU ($p)..."; kill "$p"; sleep 3; kill -9 "$p" 2>/dev/null
  fi
  rm -f "$STATE/qemu.pid"
  input_stop

  if [[ "$(drv "$IGD")" == vfio-pci ]]; then
    log "  melepas vfio-pci..."
    sysw /sys/bus/pci/drivers/vfio-pci/unbind "$IGD"
    log "  vfio-pci dilepas."
  fi
  printf '\n' > "/sys/bus/pci/devices/$IGD/driver_override" 2>/dev/null
  log "  memasang kembali i915..."
  [[ "$(drv "$IGD")" == none ]] && sysw /sys/bus/pci/drivers_probe "$IGD"
  log "  probe i915 selesai."

  local i okgpu=0
  for i in $(seq 30); do
    if [[ "$(drv "$IGD")" == i915 || "$(drv "$IGD")" == xe ]] && compgen -G '/sys/class/drm/card*-eDP-*' >/dev/null; then okgpu=1; break; fi
    sleep 1
  done
  log "Driver iGPU: $(drv "$IGD") (panel eDP: $([[ $okgpu == 1 ]] && echo ada || echo TIDAK ADA))"

  local v
  for v in /sys/class/vtconsole/vtcon*; do
    grep -q 'frame buffer' "$v/name" 2>/dev/null && sysw "$v/bind" 1
  done
  if [[ -f "$STATE/audio.driver" && "$(drv "$AUDIO")" == none ]]; then
    # Penguat speaker CS35L41 (SPI) kehilangan firmware/penyetelan kalau kartu suara hanya dipasang lagi ("Unable to find
    # firmware and tuning", FW EN: 0 -> speaker lebih pelan sampai reboot). Terbukti 28 Nov 19:22 (uji-audio-rebind.sh):
    # lepas-pasang kedua penguat SELAGI kartu suara belum terpasang, baru pasang kartunya -> FW EN: 1 di keduanya.
    local amp ampd=/sys/bus/spi/drivers/cs35l41-hda
    if [[ -d "$ampd" ]]; then
      for amp in /sys/bus/spi/devices/*cs35l41-hda.*; do [[ -e "$amp/driver" ]] && sysw "$ampd/unbind" "$(basename "$amp")"; done
      sleep 1
      for amp in /sys/bus/spi/devices/*cs35l41-hda.*; do [[ -e "$amp" && ! -e "$amp/driver" ]] && sysw "$ampd/bind" "$(basename "$amp")"; done
      sleep 2
    fi
    sysw "/sys/bus/pci/drivers/$(cat "$STATE/audio.driver")/bind" "$AUDIO" || sysw /sys/bus/pci/drivers_probe "$AUDIO"
    rm -f "$STATE/audio.driver"
  fi

  systemctl start display-manager 2>/dev/null
  # Kartu suara kembali ke ALSA, tapi WirePlumber sering memilih profil "off" (hanya "Dummy Output" di KDE) karena kartunya
  # muncul sebelum UCM siap. Restart WirePlumber milik pengguna beberapa detik kemudian memunculkan lagi speaker.
  local ouid; ouid="$(id -u "$OWNER" 2>/dev/null)"
  # Lewat timer systemd, bukan proses latar: unit pekerja ini (systemd-run --collect) membunuh semua anaknya saat selesai,
  # jadi `setsid nohup ... sleep 12` tidak pernah sampai (terbukti 28 Nov 19:33: tidak ada restart, KDE "Dummy Output").
  [[ -n "$ouid" && -S "/run/user/$ouid/bus" ]] && systemd-run -q --collect --on-active=12 --unit="igpu-ventura-audio-$$" \
    /usr/bin/runuser -u "$OWNER" -- /usr/bin/env "XDG_RUNTIME_DIR=/run/user/$ouid" /usr/bin/systemctl --user restart wireplumber pipewire pipewire-pulse 2>/dev/null
  sleep 5
  if [[ $okgpu == 1 ]] && systemctl is-active -q display-manager; then
    log "Layar seharusnya sudah kembali."
    return 0
  fi
  log "Layar TIDAK kembali normal."
  return 1
}

# ------------------------------------------------------------------- worker
worker() {
  local ts; ts="$(date +%Y%m%d-%H%M%S)"
  LOGDIR="$LOGROOT/$ts"; MON="$LOGDIR/monitor.sock"
  mkdir -p "$LOGDIR" "$STATE"; ln -sfn "$ts" "$LOGROOT/latest"
  chown -R "$OWNER": "$LOGROOT" "$STATE"
  exec >>"$LOGDIR/host.log" 2>&1
  # sisa state dari siklus yang terputus (mis. host reset): PID lama tidak boleh dipakai lagi
  rm -f "$STATE/qemu.pid" "$STATE/input.pids" "$STATE/input.nodes" "$STATE/tp.ready" "$STATE/stop" "$STATE/audio.driver"
  log "== Siklus iGPU VENTURA dimulai (kernel $(uname -r); mode: $([[ "$FIRST" == 1 ]] && echo first || { [[ "$SESSION" == 1 ]] && echo "session driver=$SESSION_DRIVER desktop=$SESSION_DESKTOP" || echo run; }); OpenCore: $(basename "$LAB_OC")) =="
  dmesg -c >/dev/null 2>&1   # supaya dmesg di akhir hanya berisi siklus ini

  [[ "$SESSION" == 1 ]] && VARIANTS=gop-lpc-solo
  local DEADLINE=$(( $(wc -w <<<"$VARIANTS") * TOTAL_TIMEOUT + 240 ))
  [[ "$SESSION" == 1 ]] && DEADLINE=$(( SESSION_MAX + BOOT_TIMEOUT + 300 ))
  if [[ "$AUTO_REBOOT" == 1 ]]; then
    systemd-run -q --unit="$DEADMAN" --on-active=$DEADLINE /usr/bin/systemctl reboot \
      && log "Deadman aktif: reboot otomatis kalau macet > $DEADLINE detik"
  fi

  finish() {
    local rc=0
    restore_igpu || rc=1
    dmesg > "$LOGDIR/host-dmesg.log" 2>&1
    chown -R "$OWNER": "$LOGROOT" "$STATE" "$LAB_DISK" "$LAB_VARS" 2>/dev/null
    sync
    if [[ $rc == 0 ]]; then
      systemctl stop "$DEADMAN.timer" 2>/dev/null
      log "== Selesai. Log: $LOGDIR =="
    elif [[ "$AUTO_REBOOT" == 1 ]]; then
      log "== Reboot otomatis dalam 5 detik (layar tidak kembali) =="; sync; sleep 5; systemctl reboot
    else
      log "== Layar tidak kembali; reboot manual diperlukan =="
    fi
  }
  trap finish EXIT
  trap 'log "Dihentikan (sinyal$([[ -e "$STATE/stop" ]] && echo ": tombol power"))"; exit 1' TERM INT

  detach_igpu || { log "Gagal melepas iGPU; membatalkan."; exit 1; }

  local v
  guard_start
  [[ "$SESSION" == 1 ]] && input_start
  for v in $VARIANTS; do run_vm "$v"; sleep 2; done
  exit 0
}

# Satu kali boot VM dengan iGPU terpasang. Log per varian di $LOGDIR/<varian>/.
run_vm() {
  local variant="$1" VDIR="$LOGDIR/$1"; mkdir -p "$VDIR"; chown "$OWNER": "$VDIR"
  MON="$VDIR/monitor.sock"
  local romopt=rombar=0 rom="" lpc="" qenv=()
  local vga=(-device vmware-svga,vgamem_mb=256,addr=0x6)
  # Sesi interaktif: TANPA usb-tablet. Kalau tablet (absolut) dan usb-mouse (relatif) ada bersamaan, QEMU bisa
  # mengirim klik lewat tablet, yang melaporkan posisi (0,0) -> kursor loncat ke pojok kiri atas tiap klik.
  local tablet=(-device usb-tablet,bus=xhci.0); [[ "$SESSION" == 1 ]] && tablet=()
  case "$variant" in
    plain)   ;;
    nogop)   rom="$LAB/rom/igd-nogop.rom" ;;
    gop)     rom="$IGD_ROM" ;;
    gop-lpc) rom="$IGD_ROM"; lpc=",x-igd-lpc=on"; qenv=(LAB_IGD_LPC_Q35=1) ;;
    # seperti gop-lpc, tapi TANPA kartu grafis tiruan: iGPU jadi satu-satunya layar macOS
    gop-lpc-solo) rom="$IGD_ROM"; lpc=",x-igd-lpc=on"; qenv=(LAB_IGD_LPC_Q35=1); vga=(-vga none) ;;
    *) log "varian tidak dikenal: $variant"; return 1 ;;
  esac
  if [[ -n "$rom" && -f "$rom" ]]; then romopt="romfile=$rom"; fi
  log "---- Varian '$variant': $romopt$lpc ----"
  local trace=() syncer=""
  # Refresh panel: ROM (IgdAssignmentDxe versi lab) menulis VTOTAL ini saat ExitBootServices. Host tidak bisa
  # melakukannya sendiri: CONFIG_IO_STRICT_DEVMEM mencabut mmap sysfs begitu vfio memegang BAR (lab-hz.py -> Bus error).
  local hz=(); [[ "$SESSION" == 1 && "$PANEL_VTOTAL" != 0 && -n "$rom" ]] && hz=(-fw_cfg "name=opt/igpu-lab/vtotal,string=$PANEL_VTOTAL")
  if [[ "$DIAG" == 1 ]]; then
    # tulisan config-space PCI dari guest (mis. PMCSR -> D3) dan reset perangkat, untuk melacak reset host
    trace=(-trace vfio_pci_write_config -trace "vfio_pci_reset*" -trace "vfio_pci_hot_reset*")
    ( while sleep 1; do sync -f "$VDIR" 2>/dev/null; done ) & syncer=$!
  fi
  local qargs=(
    -name macos-ventura-pt
    -enable-kvm -m "$RAM"
    -cpu "Skylake-Client-v4,-hle,-rtm,kvm=on,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,phys-bits=$PHYS_BITS,+ssse3,+sse4.2,+popcnt,+avx,+avx2,+aes,+xsave,+xsaveopt,+xsavec,+xgetbv1,+pcid,+invpcid,+fsgsbase,+rdrand,+rdseed"
    -machine q35
    -smp "$SMP"
    -global ICH9-LPC.disable_s3=1 -global ICH9-LPC.disable_s4=1
    # Alamat PCI sama dengan VM utama, kecuali: EHCI pindah ke 00:07.0 karena
    # 00:02.0 wajib untuk IGD.
    -device qemu-xhci,id=xhci,addr=0x1
    -device usb-kbd,bus=xhci.0 "${tablet[@]}"
    -device usb-ehci,id=ehci,addr=0x7
    -device "isa-applesmc,osk=YOUR_OSK_HERE"
    -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE"
    -drive "if=pflash,format=raw,file=$LAB_VARS"
    -smbios type=2
    -uuid "$HW_UUID"
    -device ich9-intel-hda,addr=0x3 -device hda-duplex
    -device ich9-ahci,id=sata,addr=0x4
    -drive "id=OpenCoreBoot,if=none,snapshot=on,format=qcow2,file=$LAB_OC"
    -device ide-hd,bus=sata.2,drive=OpenCoreBoot
    -drive "id=MacHDD,if=none,file=$LAB_DISK,format=qcow2,cache=none,aio=io_uring,discard=unmap"
    -device ide-hd,bus=sata.4,drive=MacHDD
    -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22"
    -device "virtio-net-pci,netdev=net0,id=net0,mac=$MAC,addr=0x5"
    # Layar utama tetap VMSVGA (bisa di-screenshot/VNC); IGD sebagai GPU kedua.
    "${vga[@]}"
    -device "vfio-pci,host=$IGD,id=igd,bus=pcie.0,addr=0x2,x-igd-opregion=on,$romopt$lpc"
    -rtc base=utc,clock=host,driftfix=slew
    -display none -vnc "$VNC"
    -monitor "unix:$MON,server,nowait"
    -serial "file:$VDIR/serial.log"
    "${INPUT_ARGS[@]}"
    "${hz[@]}"
    -D "$VDIR/qemu-debug.log"
    "${trace[@]}"
  )
  printf '%q ' "$QEMU" "${qargs[@]}" > "$VDIR/qemu-cmdline.txt"

  log "Menjalankan QEMU sebagai $OWNER..."
  prlimit --memlock=unlimited:unlimited \
    setpriv --reuid="$OWNER" --regid="$OWNER" --init-groups --reset-env \
    env "${qenv[@]}" taskset -c "$PCORES" "$QEMU" "${qargs[@]}" > "$VDIR/qemu.log" 2>&1 &
  local qpid=$!; echo "$qpid" > "$STATE/qemu.pid"
  local t0=$SECONDS
  alive()   { kill -0 "$qpid" 2>/dev/null; }
  expired() { (( SECONDS - t0 > TOTAL_TIMEOUT )); }

  sleep 5
  alive || { log "QEMU langsung berhenti. Lihat qemu.log:"; grep -v 'ALSA\|sndio\|stream\|voice' "$VDIR/qemu.log" | sed 's/^/    /'; rm -f "$STATE/qemu.pid"; return 1; }

  if [[ -n "$PICKER_KEYS" ]]; then
    while alive && (( SECONDS - t0 < PICKER_DELAY )); do sleep 1; done
    local k; for k in $PICKER_KEYS; do hmp "sendkey $k"; sleep 1; done
    log "Menu OpenCore: mengirim tombol [$PICKER_KEYS]"
  fi

  local have_ssh=0
  if [[ -f "$SSH_KEY" && -f "$GUEST_ENV" ]]; then
    # shellcheck disable=SC1090
    . "$GUEST_ENV"
    log "Menunggu SSH guest (maks ${BOOT_TIMEOUT}s)..."
    while alive && (( SECONDS - t0 < BOOT_TIMEOUT )); do
      if T=8 gssh true 2>/dev/null; then have_ssh=1; break; fi
      sleep 5
    done
  fi

  printf 'info pci\n' | timeout 5 socat - "UNIX-CONNECT:$MON" > "$VDIR/qemu-info-pci.txt" 2>&1
  if [[ "$SESSION" == 1 ]]; then
    # Memuat driver + akselerasi desktop di guest. Kalau macOS sudah melakukannya sendiri saat boot (LaunchDaemon
    # lab.igpu.autostart, status di /var/run/igpu-lab-auto), host hanya menunggu dan mengambil log; kalau tidak, cara lama
    # lewat SSH. $1 = akhiran nama log ("" atau "-reboot1").
    load_guest() {
      local sfx="$1" auto="" i
      for i in $(seq 5); do auto=$(T=6 gssh 'cat /var/run/igpu-lab-auto 2>/dev/null'); [[ -n "$auto" ]] && break; sleep 3; done
      if [[ "$auto" == running ]]; then
        log "macOS sedang memuat driver sendiri (autostart), menunggu..."
        for i in $(seq 60); do alive || return 0; auto=$(T=6 gssh 'cat /var/run/igpu-lab-auto 2>/dev/null'); [[ "$auto" == running ]] || break; sleep 3; done
      fi
      # salinan skrip di guest untuk boot berikutnya (ganti nama = atomik; tidak pernah saat autostart sedang membacanya)
      if [[ "$auto" != running ]]; then
        for f in guest-test.sh guest-desktop-on.sh guest-tools/autostart.sh; do
          T=20 gssh "sudo mkdir -p /Library/XeGfx/lab && sudo tee /Library/XeGfx/lab/.new > /dev/null && sudo mv -f /Library/XeGfx/lab/.new /Library/XeGfx/lab/$(basename "$f")" < "$GDIR/$f" 2>/dev/null
        done
      fi
      # autostart memakai salinan skrip dari sesi lalu, jadi `gfx` terbaru dipasang langsung di sini
      T=15 gssh 'sudo mkdir -p /usr/local/bin && sudo tee /usr/local/bin/.gfx.new > /dev/null && sudo chmod 755 /usr/local/bin/.gfx.new && sudo mv -f /usr/local/bin/.gfx.new /usr/local/bin/gfx' < "$GDIR/guest-tools/gfx" 2>/dev/null
      T=10 gssh 'sudo tail -40 /Library/XeGfx/lab/autostart.log 2>/dev/null' > "$VDIR/guest-autostart$sfx.log" 2>/dev/null
      case "$auto" in done|running|failed*)
        T=15 gssh 'sudo cat /Library/XeGfx/lab/autostart-test.log 2>/dev/null' > "$VDIR/guest-test$sfx.log" 2>/dev/null
        log "Autostart macOS: $auto | $(grep -a '^GERBANG-DESKTOP: ' "$VDIR/guest-test$sfx.log" | tail -1 | cut -c1-100)" ;;
      esac
      case "$auto" in
        done)
          T=10 gssh 'sudo cat /Library/XeGfx/lab/autostart-desktop-on.log' > "$VDIR/guest-desktop-on$sfx.log" 2>/dev/null
          log "Driver + akselerasi desktop: dimuat sendiri oleh macOS saat boot (autostart). $(grep -E 'total [0-9]+ dtk' "$VDIR/guest-autostart$sfx.log" | tail -1 | cut -d' ' -f3-)"
          return 0 ;;
        running) log "Autostart macOS belum selesai setelah 3 menit; host tidak ikut campur."; return 0 ;;
        failed*) log "Autostart macOS GAGAL ($auto); host tidak mengulang. Lihat guest-autostart$sfx.log"; return 0 ;;
      esac
      [[ -n "$auto" ]] && log "Autostart macOS: $auto -> host memuat lewat SSH."
      # Tanpa XeGfx, macOS panic saat shutdown dengan iGPU terpasang (siklus 23:32); dengan XeGfx selalu bersih.
      log "Memuat driver GPU di guest ($(basename "$GUEST_TEST"))..."
      T="$GUEST_TIMEOUT" gssh 'bash -s' < "$GUEST_TEST" > "$VDIR/guest-test$sfx.log" 2>&1
      log "Driver: $(grep -E 'results s0' "$VDIR/guest-test$sfx.log" | tail -1 | tr -s ' ') | $(grep -aE '^mtlprobe exit' "$VDIR/guest-test$sfx.log" | cut -c1-16)"
      log "Gerbang desktop: $(grep -a '^GERBANG-DESKTOP: ' "$VDIR/guest-test$sfx.log" | tail -1 | cut -c1-120)"
      if [[ "$SESSION_DESKTOP" == 1 ]] && grep -qax 'GERBANG-DESKTOP: LOLOS' "$VDIR/guest-test$sfx.log"; then
        log "Mengaktifkan akselerasi desktop (guest-desktop-on.sh); layar akan gelap sebentar..."
        T=120 gssh 'bash -s' < "$GDIR/guest-desktop-on.sh" > "$VDIR/guest-desktop-on$sfx.log" 2>&1
        log "Akselerasi desktop: $(grep -E 'GAGAL|desktop-on SELESAI' "$VDIR/guest-desktop-on$sfx.log" | tail -1 | cut -c1-150)"
      fi
    }
    # VENTURA, mode first: satu langkah = satu panggilan SSH. Nama langkah dicatat di host.log dan di-sync SEBELUM
    # langkah dikirim, keluaran tiap langkah di $VDIR/first-NN-<langkah>.log; guest sendiri mencatat + sync di
    # /Library/XeGfx/lab/first-steps.log. Berhenti di langkah pertama yang gagal/macet; tidak ada yang diulang.
    first_steps() {
      local n=0 st name arg rc t f
      T=20 gssh "sudo mkdir -p /Library/XeGfx/lab && sudo tee /Library/XeGfx/lab/.new > /dev/null && sudo chmod 755 /Library/XeGfx/lab/.new && sudo mv -f /Library/XeGfx/lab/.new /Library/XeGfx/lab/first-step.sh && sync" < "$GDIR/first-step.sh" 2>/dev/null \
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
          log "guest PANIC (lihat serial.log). Mengakhiri sesi dan kembali ke Linux."; sleep 4; sync; touch "$STATE/stop"; pkill -f "ssh .*-p $SSH_PORT .*127\.0\.0\.1" 2>/dev/null; break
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
    log "Panel: $(strings "$VDIR/serial.log" | grep 'igpu-lab: vtotal' | tail -1 | cut -c1-120)"
    log "Sesi interaktif berjalan (SSH: $have_ssh). Berakhir saat: macOS di-Shut Down, tombol power ditekan, atau ${SESSION_MAX}s."
    local tick=0 boot0="" bootn="" nreboot=0 req="" cv="" cp=""
    # penanda di /var/run (dikosongkan macOS tiap boot): hilang = guest sudah boot ulang
    [[ $have_ssh == 1 ]] && T=8 gssh 'sudo touch /var/run/igpu-lab-loaded && echo ada' 2>/dev/null | grep -q ada && boot0=1
    while alive && [[ ! -e "$STATE/stop" ]] && (( SECONDS - t0 < SESSION_MAX )); do
      sleep 1; tick=$((tick + 1))
      # Restart dari dalam macOS: guest boot ulang di QEMU yang sama, jadi driver dan akselerasi desktop harus dimuat lagi
      if [[ $have_ssh == 1 && "$SESSION_DRIVER" == 1 && "$FIRST" != 1 && -n "$boot0" ]] && (( tick % 10 == 3 )); then
        bootn=$(T=6 gssh '[ -e /var/run/igpu-lab-loaded ] && echo ada || echo hilang' 2>/dev/null)
        if [[ "$bootn" == hilang ]]; then
          T=8 gssh 'sudo touch /var/run/igpu-lab-loaded' >/dev/null 2>&1; nreboot=$((nreboot + 1))
          log "macOS di-restart dari dalam (ke-$nreboot)."
          local gm; gm=$(T=6 gssh 'cat /Library/XeGfx/lab/gpu-desktop-failed 2>/dev/null' 2>/dev/null)
          [[ -n "$gm" ]] && log "PENJAGA GUEST: WindowServer crash-loop di GPU -> guest di-reboot ke desktop CPU ($gm). Driver dimuat lagi, desktop TIDAK dipindah."
          load_guest "-reboot$nreboot"
        fi
      fi
      if [[ $have_ssh == 1 && "$FIRST" == 1 && -n "$boot0" ]] && (( tick % 10 == 3 )); then
        bootn=$(T=6 gssh '[ -e /var/run/igpu-lab-loaded ] && echo ada || echo hilang' 2>/dev/null)
        if [[ "$bootn" == hilang ]]; then
          T=8 gssh 'sudo touch /var/run/igpu-lab-loaded' >/dev/null 2>&1; nreboot=$((nreboot + 1))
          log "first: guest BOOT ULANG sendiri (ke-$nreboot; panic?). Tidak ada yang dimuat lagi."
        fi
      fi
      # potret berkala, supaya laporan tetap ada kalau sesi diakhiri dengan Shut Down dari dalam macOS
      if [[ $have_ssh == 1 && "$SESSION_DESKTOP" == 1 ]] && (( tick % 60 == 45 )); then
        ( T=50 gssh 'bash -s' < "$GDIR/guest-desktop-report.sh" > "$VDIR/.report.tmp" 2>&1 && mv -f "$VDIR/.report.tmp" "$VDIR/guest-desktop-report.log" ) &
        ( T=40 gssh 'sudo tail -c 4000000 /tmp/nvmtl.log' > "$VDIR/.nvmtl.tmp" 2>/dev/null && mv -f "$VDIR/.nvmtl.tmp" "$VDIR/nvmtl.log" ) &
      fi
      # Permintaan dari guest (`gfx kamera ...` menulis berkas ini): pindahkan kamera ke pengendali USB lain tanpa
      # mengakhiri sesi, lewat monitor QEMU. xhci: 28 Nov 19:28 dikenali macOS tapi tanpa gambar (isokron).
      if [[ $have_ssh == 1 && -n "$CAMERA" ]] && (( tick % 5 == 2 )); then
        req=$(T=5 gssh 'f=/Library/XeGfx/desktop/lab-last/host-request; [ -f $f ] && { cat $f; rm -f $f; }' 2>/dev/null)
        case "$req" in
          "cam xhci"|"cam ehci"|"cam ehci-besar"|"cam off")
            hmp "device_del cam0"; sleep 2
            cv="${CAMERA%%:*}"; cp="${CAMERA##*:}"
            case "$req" in
              "cam xhci")       hmp "device_add usb-host,vendorid=0x$cv,productid=0x$cp,bus=xhci.0,id=cam0" ;;
              "cam ehci")       hmp "device_add usb-host,vendorid=0x$cv,productid=0x$cp,bus=ehci.0,id=cam0" ;;
              "cam ehci-besar") hmp "device_add usb-host,vendorid=0x$cv,productid=0x$cp,bus=ehci.0,id=cam0,isobufs=32,isobsize=64" ;;
            esac
            log "Kamera: permintaan guest '$req' dijalankan" ;;
        esac
      fi
      # riwayat gfx kecil: ambil tiap 10 detik supaya hasil uji terakhir tidak hilang saat Shut Down
      if [[ $have_ssh == 1 && "$SESSION_DESKTOP" == 1 ]] && (( tick % 10 == 7 )); then
        ( T=8 gssh 'cat /Library/XeGfx/desktop/lab-last/gfx-history.log' > "$VDIR/.hist.tmp" 2>/dev/null && [[ -s "$VDIR/.hist.tmp" ]] && mv -f "$VDIR/.hist.tmp" "$VDIR/gfx-history.log" ) &
        ( T=8 gssh 'f=/Library/XeGfx/desktop/lab-last/wscap.tar; [ -f $f ] && cat $f' > "$VDIR/.wscap.tmp" 2>/dev/null && [[ -s "$VDIR/.wscap.tmp" ]] && mv -f "$VDIR/.wscap.tmp" "$VDIR/wscap.tar" ) &
      fi
    done
    if ! alive; then log "macOS dimatikan dari dalam."
    elif [[ -e "$STATE/stop" ]]; then log "Tombol power ditekan: mengakhiri sesi."
    else log "Batas waktu sesi ${SESSION_MAX}s tercapai."; fi
    if alive; then
      [[ $have_ssh == 1 && "$SESSION_DESKTOP" == 1 ]] && T=90 gssh 'bash -s' < "$GDIR/guest-desktop-report.sh" > "$VDIR/guest-desktop-report.log" 2>&1
      [[ $have_ssh == 1 && "$SESSION_DESKTOP" == 1 ]] && { T=40 gssh 'sudo tail -c 8000000 /tmp/nvmtl.log' > "$VDIR/.nvmtl.tmp" 2>/dev/null && mv -f "$VDIR/.nvmtl.tmp" "$VDIR/nvmtl.log"; }
      # Sesi 4 (29 Nov 13:54): setelah tombol power, keempat pengambilan log gagal ("Connection timed out during banner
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
      log "Mematikan guest..."
      T=15 gssh 'sudo -n shutdown -h now' >/dev/null 2>&1 || hmp system_powerdown
      local i; for i in $(seq 60); do alive || break; sleep 1; done
    fi
  elif [[ $have_ssh == 1 ]]; then
    log "SSH tersambung setelah $((SECONDS - t0))s. Menjalankan $(basename "$GUEST_TEST")..."
    T="$GUEST_TIMEOUT" gssh 'bash -s' < "$GUEST_TEST" > "$VDIR/guest-test.log" 2>&1
    log "guest-test selesai (kode $?)."
    hmp "screendump $VDIR/screen.ppm"
    log "Jeda ${HOLD_SECS}s untuk mengamati layar..."; sleep "$HOLD_SECS"
    T=60 gssh 'cd /Library/Logs/DiagnosticReports 2>/dev/null && tar -cf - . 2>/dev/null' > "$VDIR/guest-diagnostic-reports.tar" 2>/dev/null
    log "Mematikan guest (shutdown -h now)..."
    T=15 gssh 'sudo -n shutdown -h now' >/dev/null 2>&1
    local i; for i in $(seq 60); do alive || break; sleep 1; log "  menunggu guest mati... ${i}s"; done
    log "Guest $(alive && echo 'MASIH hidup' || echo 'sudah mati (QEMU keluar)')."
  else
    [[ -f "$SSH_KEY" ]] && log "SSH guest tidak tersambung (guest hang/panic, atau SSH belum aktif)."
    log "Menunggu boot ${BOOT_WAIT}s lalu mengambil screenshot..."
    while alive && (( SECONDS - t0 < BOOT_WAIT )) && ! expired; do sleep 5; done
    hmp "screendump $VDIR/screen.ppm"
    hmp "info pci" ; printf 'info pci\n' | timeout 5 socat - "UNIX-CONNECT:$MON" > "$VDIR/qemu-info-pci.txt" 2>&1
  fi

  if alive; then log "Menghentikan QEMU..."; hmp quit; sleep 3; fi
  alive && kill "$qpid" 2>/dev/null
  wait "$qpid" 2>/dev/null
  log "QEMU berhenti (total $((SECONDS - t0))s)."
  [[ -n "$syncer" ]] && kill "$syncer" 2>/dev/null
  rm -f "$STATE/qemu.pid"
  return 0
}

# --------------------------------------------------------------------- main
case "${1:-}" in
  preflight) preflight ;;
  init)      init ;;
  run|session|nodriver|first)
    [[ $EUID == 0 ]] || die "jalankan dengan sudo"
    preflight || die "preflight gagal, perbaiki dulu yang bertanda [GAGAL]"
    [[ "$1" == session || "$1" == nodriver || "$1" == first ]] && SESSION=1
    # first: sesi pertama Ventura. Driver dimuat host langkah demi langkah (first_steps), desktop TIDAK dipindah ke GPU,
    # batas waktu pendek (FIRST_MAX), autostart guest mati (image -igpunoauto).
    [[ "$1" == first ]] && { FIRST=1; SESSION_DESKTOP=0; SESSION_MAX="$FIRST_MAX"; }
    # nodriver: sesi interaktif TANPA memuat XeGfx dan tanpa akselerasi desktop (macOS menggambar dengan CPU).
    [[ "$1" == nodriver ]] && { SESSION_DRIVER=0; SESSION_DESKTOP=0; }
    # hanya sesi berdriver yang boleh memuat driver sendiri di guest (autostart); mode lain boot dengan -igpunoauto
    if [[ "$SESSION" != 1 || "$SESSION_DRIVER" == 0 || "$FIRST" == 1 ]] && [[ "$LAB_OC" == "$VEN/OpenCore-ventura-pt.qcow2" && -f "$LAB_OC_NOAUTO" ]]; then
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
    if [[ "$1" == first ]]; then :
    elif [[ "$1" == nodriver && "${2:-}" != -y ]]; then
      echo
      echo "SESI TANPA DRIVER: macOS di layar laptop, digambar CPU (tanpa XeGfx, tanpa Metal, tanpa akselerasi)."
      echo "KDE dimatikan; semua aplikasi yang terbuka akan tertutup. Simpan pekerjaanmu dulu."
      echo "KELUAR HANYA DENGAN TOMBOL POWER. JANGAN pakai Apple menu > Shut Down di mode ini:"
      echo "tanpa driver, cara itu pernah mereset laptop mendadak (sesi 27 Nov 23:15)."
      echo "Batas waktu $((SESSION_MAX / 60)) menit. Kalau layar tidak kembali, laptop reboot sendiri."
      read -r -p "Ketik YA untuk lanjut: " a; [[ "$a" == YA ]] || die "dibatalkan"
    elif [[ "$SESSION" == 1 && "${2:-}" != -y ]]; then
      echo
      echo "SESI INTERAKTIF: KDE dimatikan, macOS mengambil alih layar, keyboard, mouse dan touchpad."
      echo "Semua aplikasi yang terbuka akan tertutup. Simpan pekerjaanmu dulu."
      echo "Kembali ke Linux: tekan tombol power sekali (paling aman), atau Apple menu > Shut Down,"
      echo "atau tunggu batas waktu $((SESSION_MAX / 60)) menit. Kalau layar tidak kembali, laptop reboot sendiri."
      read -r -p "Ketik YA (atau Y) untuk lanjut: " a; [[ "${a^^}" == YA || "${a^^}" == Y ]] || die "dibatalkan"
    elif [[ "${2:-}" != -y ]]; then
      echo
      echo "Sesi grafis (KDE) akan DIMATIKAN dan layar gelap, biasanya 1-3 menit (batas $(( ($(wc -w <<<"$VARIANTS") * TOTAL_TIMEOUT) / 60 )) menit)."
      echo "Varian: $VARIANTS"
      echo "Semua aplikasi yang terbuka akan tertutup. Simpan pekerjaanmu dulu."
      echo "Tes ini OTOMATIS: keyboard dan mouse memang tidak berfungsi, tidak perlu menyentuh apa pun."
      echo "Tombol power = batalkan tes dan kembali ke Linux."
      echo "Setelah selesai layar login muncul lagi; kalau gagal, laptop reboot sendiri."
      read -r -p "Ketik YA untuk lanjut: " a; [[ "$a" == YA ]] || die "dibatalkan"
    fi
    envs=(); for v in PANEL_VTOTAL DIAG SESSION SESSION_DESKTOP SESSION_DRIVER SESSION_MAX FIRST FIRST_MAX FIRST_STEPS HOLD_SECS VARIANTS IGD_ROM IGD AUDIO QEMU LAB LAB_DISK LAB_OC LAB_VARS OVMF_CODE SSH_KEY GUEST_TEST RAM SMP \
                      CAMERA CAMERA_BUS PCORES MAC HW_UUID SSH_PORT VNC PHYS_BITS BOOT_TIMEOUT BOOT_WAIT GUEST_TIMEOUT \
                      TOTAL_TIMEOUT AUTO_REBOOT PICKER_DELAY PICKER_KEYS; do envs+=(--setenv="$v=${!v}"); done
    systemd-run -q --unit="$UNIT" --collect "${envs[@]}" "$VEN/igpu-ventura.sh" _worker \
      || die "gagal memulai unit $UNIT"
    echo "Siklus dimulai (unit $UNIT). Layar akan mati sebentar lagi. Log: $LOGROOT/latest/"
    ;;
  _worker)   [[ $EUID == 0 ]] || die "internal"; worker ;;
  restore)
    [[ $EUID == 0 ]] || die "jalankan dengan sudo"
    systemctl stop "$UNIT" 2>/dev/null
    restore_igpu; rc=$?
    systemctl stop "$DEADMAN.timer" 2>/dev/null
    exit $rc ;;
  *) sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
