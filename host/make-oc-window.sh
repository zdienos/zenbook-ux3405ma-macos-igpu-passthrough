#!/usr/bin/env bash
# Buat lab/OpenCore-lab-window.qcow2 dari OpenCore-lab.qcow2: sama persis, kecuali resolusi boot (untuk VM lab di
# jendela, tanpa passthrough). Sesi passthrough tetap memakai OpenCore-lab.qcow2 (Resolution=Max = panel asli).
#   WINRES=1280x800 ./make-oc-window.sh
set -euo pipefail
LAB="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SRC="$LAB/OpenCore-lab.qcow2"; OUT="$LAB/OpenCore-lab-window.qcow2"; RES="${WINRES:-1280x800}"
QIMG="$LAB/qemu/bin/qemu-img"; EFI_OFFSET=$((2048 * 512))
pgrep -x qemu-system-x86 >/dev/null && { echo "matikan VM dulu"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
"$QIMG" convert -O raw "$SRC" "$TMP/oc.raw"
mcopy -o -i "$TMP/oc.raw@@$EFI_OFFSET" ::/EFI/OC/config.plist "$TMP/config.plist"
python3 - "$TMP/config.plist" "$RES" <<'PY'
import plistlib, sys
p, res = sys.argv[1], sys.argv[2]
d = plistlib.load(open(p, 'rb')); d['UEFI']['Output']['Resolution'] = res; d['UEFI']['Output']['UIScale'] = 1
plistlib.dump(d, open(p, 'wb'))
PY
mcopy -o -i "$TMP/oc.raw@@$EFI_OFFSET" "$TMP/config.plist" ::/EFI/OC/config.plist
"$QIMG" convert -O qcow2 "$TMP/oc.raw" "$TMP/oc.qcow2"; "$QIMG" check "$TMP/oc.qcow2" >/dev/null
cp "$TMP/oc.qcow2" "$OUT"; echo "OK: $OUT (resolusi boot $RES)"
# Varian kedua: OpenCore-lab-noauto.qcow2 = sama dengan OpenCore-lab.qcow2 + boot-arg -igpunoauto, dipakai igpu-lab.sh untuk
# mode `nodriver` dan `run`, supaya autostart di guest (lab.igpu.autostart) tidak memuat driver sendiri.
"$QIMG" convert -O raw "$SRC" "$TMP/na.raw"
mcopy -o -i "$TMP/na.raw@@$EFI_OFFSET" ::/EFI/OC/config.plist "$TMP/na.plist"
python3 - "$TMP/na.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]; d = plistlib.load(open(p, 'rb'))
n = d['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']
if '-igpunoauto' not in n['boot-args']: n['boot-args'] += ' -igpunoauto'
plistlib.dump(d, open(p, 'wb'))
PY
mcopy -o -i "$TMP/na.raw@@$EFI_OFFSET" "$TMP/na.plist" ::/EFI/OC/config.plist
"$QIMG" convert -O qcow2 "$TMP/na.raw" "$TMP/na.qcow2"; "$QIMG" check "$TMP/na.qcow2" >/dev/null
cp "$TMP/na.qcow2" "$LAB/OpenCore-lab-noauto.qcow2"; echo "OK: $LAB/OpenCore-lab-noauto.qcow2 (boot-arg -igpunoauto)"
