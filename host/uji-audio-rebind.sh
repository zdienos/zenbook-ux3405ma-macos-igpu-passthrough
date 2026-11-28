#!/usr/bin/env bash
# Uji: kenapa penguat speaker (cs35l41) kehilangan firmware setelah kartu suara dilepas-pasang oleh igpu-lab.sh, dan
# urutan mana yang memulihkannya TANPA reboot. Hanya menyentuh driver suara; suara mati beberapa detik. Jalankan:
#   sudo bash ~/VMs/macos/lab/uji-audio-rebind.sh
# Hasil: ~/VMs/macos/lab/logs/uji-audio-rebind.log
set -u
[[ $EUID == 0 ]] || { echo "jalankan dengan sudo"; exit 1; }
LAB="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"; OUT="$LAB/logs/uji-audio-rebind.log"; A=0000:00:1f.3
OWNER="$(stat -c %U "$LAB")"; : > "$OUT"; chown "$OWNER": "$OUT"
drv() { local l; l=$(readlink "/sys/bus/pci/devices/$A/driver" 2>/dev/null) && basename "$l" || echo none; }
mark() { echo "=== $* ($(date +%T))" | tee -a "$OUT"; echo "uji-audio: $*" > /dev/kmsg; }
snap() { sleep 4; dmesg | awk '/uji-audio: /{buf=""} {buf=buf $0 "\n"} END{printf "%s", buf}' | grep -iE "uji-audio|cs35l41|sof-audio.*(bound|Booted|error)|Firmware Loaded|FW EN" | cut -c1-200 >> "$OUT"
         echo "-> FW EN: $(dmesg | grep -o 'FW EN: [01]' | tail -2 | tr '\n' ' ')" | tee -a "$OUT"; }
D=$(drv); mark "awal: driver $D"; [[ "$D" == none ]] && { echo "kartu suara tidak punya driver"; exit 1; }
amps=(/sys/bus/spi/devices/spi1-CSC3551:00-cs35l41-hda.*)

mark "A: lepas lalu pasang kartu suara (seperti igpu-lab.sh)"
echo "$A" > "/sys/bus/pci/drivers/$D/unbind"; sleep 2; echo "$A" > "/sys/bus/pci/drivers/$D/bind"; snap

if dmesg | grep -o 'FW EN: [01]' | tail -1 | grep -q 0; then
  mark "B: lepas kartu, lepas-pasang kedua penguat (SPI), pasang kartu"
  echo "$A" > "/sys/bus/pci/drivers/$D/unbind"; sleep 1
  for d in "${amps[@]}"; do echo "$(basename "$d")" > /sys/bus/spi/drivers/cs35l41-hda/unbind; done; sleep 1
  for d in "${amps[@]}"; do echo "$(basename "$d")" > /sys/bus/spi/drivers/cs35l41-hda/bind; done; sleep 2
  echo "$A" > "/sys/bus/pci/drivers/$D/bind"; snap
fi
if dmesg | grep -o 'FW EN: [01]' | tail -1 | grep -q 0; then
  mark "C: muat ulang modul penguat (rmmod/modprobe), pasang kartu"
  echo "$A" > "/sys/bus/pci/drivers/$D/unbind"; sleep 1
  modprobe -r snd_hda_scodec_cs35l41_spi 2>>"$OUT"; sleep 1; modprobe snd_hda_scodec_cs35l41_spi 2>>"$OUT"; sleep 2
  echo "$A" > "/sys/bus/pci/drivers/$D/bind"; snap
fi
mark "selesai: driver $(drv)"
uid=$(id -u "$OWNER"); sleep 3
runuser -u "$OWNER" -- env XDG_RUNTIME_DIR=/run/user/$uid systemctl --user restart wireplumber pipewire pipewire-pulse 2>/dev/null
echo "Selesai. Hasil di $OUT. Kalau baris terakhir 'FW EN: 0 0', suara pelan lagi sampai reboot."
