#!/usr/bin/env bash
# Buat image OpenCore untuk sesi passthrough Ventura (tanpa sudo, tanpa menyentuh /home/USER/VMs/macos):
#   OpenCore-ventura-pt.qcow2         = OpenCore-ventura.qcow2 (image jendela) + pengaturan passthrough lab Sequoia
#   OpenCore-ventura-pt-noauto.qcow2  = sama + boot-arg -igpunoauto (dipakai mode first/nodriver/run)
# Caranya sama dengan lab/update-oc-lab.sh + lab/make-oc-window.sh (qemu-img convert + mtools), hanya arahnya terbalik:
# di lab image passthrough adalah sumber dan image jendela turunannya; di sini image jendela Ventura adalah sumber.
# Yang diubah di config.plist (lima hal yang membedakan config-lab.plist dari config Ventura, diukur 29 Nov):
#   boot-args   -> PT_BOOTARGS di bawah (= boot-args image passthrough lab)
#   UEFI/Output/Resolution 1280x800 -> Max (panel asli), UIScale 1 -> 0
#   Misc/Boot/Timeout 8 -> 2
#   Misc/Security/ScanPolicy TIDAK diubah (0, seperti image jendela Ventura yang sudah terbukti mem-boot disk "ventura")
# Kext (Lilu, AMFIPass, VirtualSMC, WhateverGreen, AppleALC) dan ACPI (SSDT-EC, SSDT-PNLF) sudah ada di image sumber
# dan tidak diubah. Image sumber hanya DIBACA (aman walau VM jendela sedang jalan: dipasang snapshot=on).
#   ./update-oc-ventura.sh
set -euo pipefail
VEN="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SRC="$VEN/OpenCore-ventura.qcow2"; OUT="$VEN/OpenCore-ventura-pt.qcow2"; OUTNA="$VEN/OpenCore-ventura-pt-noauto.qcow2"
QIMG=/home/USER/VMs/macos/lab/qemu/bin/qemu-img; EFI_OFFSET=$((2048 * 512))
PT_BOOTARGS="${PT_BOOTARGS:-keepsyms=1 -no_compat_check -v debug=0x100 serial=3 msgbuf=1048576 xegfx.nvram_trace=0 -amfipassbeta amfi_get_out_of_my_way=0x1 amfi=0x80 ipc_control_port_options=0}"
[[ -f "$SRC" ]] || { echo "tidak ada $SRC"; exit 1; }
pgrep -f -- "-name macos-ventura-pt" >/dev/null && { echo "sesi passthrough Ventura sedang jalan; matikan dulu"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
"$QIMG" convert -U -O raw "$SRC" "$TMP/oc.raw"
mcopy -o -i "$TMP/oc.raw@@$EFI_OFFSET" ::/EFI/OC/config.plist "$TMP/src.plist"
build() { # build <keluaran> <boot-args tambahan>
  cp "$TMP/oc.raw" "$TMP/w.raw"
  python3 - "$TMP/src.plist" "$TMP/new.plist" "$PT_BOOTARGS$2" <<'PY'
import plistlib, sys
src, dst, args = sys.argv[1:4]
d = plistlib.load(open(src, 'rb'))
d['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']['boot-args'] = args
d['UEFI']['Output']['Resolution'] = 'Max'; d['UEFI']['Output']['UIScale'] = 0
d['Misc']['Boot']['Timeout'] = 2
plistlib.dump(d, open(dst, 'wb'))
PY
  mcopy -o -i "$TMP/w.raw@@$EFI_OFFSET" "$TMP/new.plist" ::/EFI/OC/config.plist
  mcopy -o -i "$TMP/w.raw@@$EFI_OFFSET" ::/EFI/OC/config.plist "$TMP/verify.plist"
  cmp -s "$TMP/new.plist" "$TMP/verify.plist" || { echo "verifikasi gagal"; exit 1; }
  "$QIMG" convert -O qcow2 "$TMP/w.raw" "$TMP/w.qcow2"; "$QIMG" check "$TMP/w.qcow2" >/dev/null
  cp "$TMP/w.qcow2" "$1"; echo "OK: $1"
}
build "$OUT" ""
build "$OUTNA" " -igpunoauto"
# ringkasan: beda terhadap config passthrough lab (hanya dibaca)
python3 - "$TMP/new.plist" /home/USER/VMs/macos/lab/config-lab.plist <<'PY'
import plistlib, sys
b = plistlib.load(open(sys.argv[1], 'rb')); a = plistlib.load(open(sys.argv[2], 'rb'))
def walk(x, y, p=""):
    if isinstance(x, dict) and isinstance(y, dict):
        for k in sorted(set(x) | set(y)):
            if k not in x or k not in y: print("  hanya di", "ventura" if k in y else "lab", p + "/" + k)
            else: walk(x[k], y[k], p + "/" + k)
    elif isinstance(x, list) and isinstance(y, list):
        if len(x) != len(y): print("  panjang daftar beda", p)
        for i, (u, v) in enumerate(zip(x, y)): walk(u, v, p + "[%d]" % i)
    elif x != y: print("  BEDA %s: lab=%r ventura-pt-noauto=%r" % (p, x, y))
print("Beda image passthrough Ventura (varian noauto) terhadap lab/config-lab.plist:"); walk(a, b)
PY
