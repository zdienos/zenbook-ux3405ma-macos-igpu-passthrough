#!/usr/bin/env bash
# VM macOS Ventura (percobaan), di jendela KDE, TANPA passthrough dan tanpa akselerasi GPU.
# Terpisah dari lab Sequoia: disk, NVRAM dan OpenCore sendiri di folder ini. Memakai QEMU lab (hanya dibaca).
#   ./start-ventura.sh            jalankan
#   INSTALL=1 ./start-ventura.sh  jalankan dengan image recovery terpasang (untuk memasang macOS)
# SSH (setelah Remote Login dinyalakan di macOS): ssh -p 2225 <user>@127.0.0.1
set -euo pipefail
D="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"; L=/home/USER/VMs/macos/lab; V=/home/USER/VMs/macos
export GDK_BACKEND=x11
pgrep -f "qemu-system-x86_64 -name macos-ventura" >/dev/null && { echo "VM Ventura sudah berjalan"; exit 1; }
REC=(); [[ "${INSTALL:-0}" == 1 || ! -e "$D/.terpasang" ]] && REC=(-drive "id=Recovery,if=none,format=raw,snapshot=on,file=$D/BaseSystem.img" -device ide-hd,bus=sata.3,drive=Recovery)
exec taskset -c 0-11 "$L/qemu/bin/qemu-system-x86_64" -name macos-ventura -enable-kvm -m "${RAM:-12288}" \
 -cpu "Skylake-Client-v4,-hle,-rtm,kvm=on,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,phys-bits=39,+ssse3,+sse4.2,+popcnt,+avx,+avx2,+aes,+xsave,+xsaveopt,+xsavec,+xgetbv1,+pcid,+invpcid,+fsgsbase,+rdrand,+rdseed" \
 -machine q35 -smp 8,sockets=1,cores=4,threads=2 -global ICH9-LPC.disable_s3=1 -global ICH9-LPC.disable_s4=1 \
 -device qemu-xhci,id=xhci,addr=0x1 -device usb-kbd,bus=xhci.0 -device usb-tablet,bus=xhci.0 \
 -device "isa-applesmc,osk=YOUR_OSK_HERE" \
 -drive "if=pflash,format=raw,readonly=on,file=$V/OVMF_CODE_4M.fd" -drive "if=pflash,format=raw,file=$D/vars-ventura.fd" \
 -smbios type=2 -device ich9-ahci,id=sata,addr=0x4 \
 -drive "id=OpenCoreBoot,if=none,snapshot=on,format=qcow2,file=$D/OpenCore-ventura.qcow2" -device ide-hd,bus=sata.2,drive=OpenCoreBoot \
 "${REC[@]}" \
 -drive "id=MacHDD,if=none,file=$D/ventura.qcow2,format=qcow2,cache=none,aio=io_uring,discard=unmap" -device ide-hd,bus=sata.4,drive=MacHDD \
 -netdev user,id=net0,hostfwd=tcp:127.0.0.1:2225-:22 -device virtio-net-pci,netdev=net0,id=net0,mac=52:54:00:13:07:01,addr=0x5 \
 -device vmware-svga,vgamem_mb=256,addr=0x6 -rtc base=utc,clock=host,driftfix=slew \
 -display "${DISPLAY_BACKEND:-gtk},zoom-to-fit=on" -monitor "unix:/run/user/$(id -u)/macos-ventura.sock,server,nowait" \
 -serial "file:$D/serial.log"
