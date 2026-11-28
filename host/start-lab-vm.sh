#!/usr/bin/env bash
# VM lab TANPA passthrough (layar biasa di jendela), memakai disk/OpenCore/NVRAM lab.
# Untuk menyiapkan guest (pasang kext, dll). SSH: ssh -i lab/id_lab -p 2223 <user>@127.0.0.1
set -euo pipefail
LAB="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"; V="$(dirname "$LAB")"
export GDK_BACKEND=x11
pgrep -x qemu-system-x86 >/dev/null && { echo "VM lab sudah berjalan (atau sesi passthrough aktif)"; exit 1; }
OC="$LAB/OpenCore-lab-window.qcow2"; [[ -f "$OC" ]] || OC="$LAB/OpenCore-lab.qcow2"   # resolusi jendela: make-oc-window.sh
exec taskset -c 0-11 "$LAB/qemu/bin/qemu-system-x86_64" -name macos-lab -enable-kvm -m "${RAM:-12288}" \
 -cpu "Skylake-Client-v4,-hle,-rtm,kvm=on,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,phys-bits=39,+ssse3,+sse4.2,+popcnt,+avx,+avx2,+aes,+xsave,+xsaveopt,+xsavec,+xgetbv1,+pcid,+invpcid,+fsgsbase,+rdrand,+rdseed" \
 -machine q35 -smp 8,sockets=1,cores=4,threads=2 -global ICH9-LPC.disable_s3=1 -global ICH9-LPC.disable_s4=1 \
 -device qemu-xhci,id=xhci,addr=0x1 -device usb-kbd,bus=xhci.0 -device usb-tablet,bus=xhci.0 -device usb-ehci,id=ehci,addr=0x7 \
 -device "isa-applesmc,osk=YOUR_OSK_HERE" \
 -drive "if=pflash,format=raw,readonly=on,file=$V/OVMF_CODE_4M.fd" -drive "if=pflash,format=raw,file=$LAB/vars-lab.fd" \
 -smbios type=2 -uuid 00000000-0000-0000-0000-000000000000 -device ich9-intel-hda,addr=0x3 -device hda-duplex \
 -device ich9-ahci,id=sata,addr=0x4 -drive "id=OpenCoreBoot,if=none,snapshot=on,format=qcow2,file=$OC" -device ide-hd,bus=sata.2,drive=OpenCoreBoot \
 -drive "id=MacHDD,if=none,file=$LAB/disk-overlay.qcow2,format=qcow2,cache=none,aio=io_uring,discard=unmap" -device ide-hd,bus=sata.4,drive=MacHDD \
 -netdev user,id=net0,hostfwd=tcp:127.0.0.1:2223-:22 -device virtio-net-pci,netdev=net0,id=net0,mac=52:54:00:00:00:01,addr=0x5 \
 -device vmware-svga,vgamem_mb=256,addr=0x6 -rtc base=utc,clock=host,driftfix=slew \
 -display "${DISPLAY_BACKEND:-gtk},zoom-to-fit=on" -monitor "unix:/run/user/$(id -u)/macos-lab.sock,server,nowait" \
 -serial "file:$LAB/serial-prep.log"
