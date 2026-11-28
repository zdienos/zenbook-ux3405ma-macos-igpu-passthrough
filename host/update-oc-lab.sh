#!/usr/bin/env bash
# Tulis lab/config-lab.plist ke dalam lab/OpenCore-lab.qcow2 (tanpa sudo).
# OpenCore VM utama (../OpenCore/) tidak disentuh.
set -euo pipefail
LAB="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
IMG="$LAB/OpenCore-lab.qcow2"; CFG="$LAB/config-lab.plist"
QIMG="$LAB/qemu/bin/qemu-img"; EFI_OFFSET=$((2048 * 512))
[[ -f "$IMG" && -f "$CFG" ]] || { echo "file tidak ditemukan"; exit 1; }
pgrep -x qemu-system-x86 >/dev/null && { echo "matikan VM dulu"; exit 1; }
python3 -c 'import plistlib,sys; plistlib.load(open(sys.argv[1],"rb"))' "$CFG" || { echo "config-lab.plist tidak valid"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
"$QIMG" convert -O raw "$IMG" "$TMP/oc.raw"
mcopy -o -i "$TMP/oc.raw@@$EFI_OFFSET" "$CFG" ::/EFI/OC/config.plist
# kext tambahan khusus lab (mis. AMFIPass) dari lab/oc-kexts/*.kext
for k in "$LAB"/oc-kexts/*.kext; do
  [[ -d "$k" ]] || continue
  mdeltree -i "$TMP/oc.raw@@$EFI_OFFSET" "::/EFI/OC/Kexts/$(basename "$k")" 2>/dev/null || true
  mcopy -s -o -i "$TMP/oc.raw@@$EFI_OFFSET" "$k" ::/EFI/OC/Kexts/
  echo "kext lab: $(basename "$k")"
done
# tabel ACPI tambahan khusus lab (mis. SSDT-PNLF) dari lab/oc-acpi/*.aml
for t in "$LAB"/oc-acpi/*.aml; do
  [[ -f "$t" ]] || continue
  mcopy -o -i "$TMP/oc.raw@@$EFI_OFFSET" "$t" ::/EFI/OC/ACPI/
  echo "acpi lab: $(basename "$t")"
done
mcopy -o -i "$TMP/oc.raw@@$EFI_OFFSET" ::/EFI/OC/config.plist "$TMP/verify.plist"
cmp -s "$CFG" "$TMP/verify.plist" || { echo "verifikasi gagal"; exit 1; }
"$QIMG" convert -O qcow2 "$TMP/oc.raw" "$TMP/oc.qcow2"
"$QIMG" check "$TMP/oc.qcow2" >/dev/null
cp "$TMP/oc.qcow2" "$IMG"
echo "OK: $IMG diperbarui dari config-lab.plist"
[[ -x "$LAB/make-oc-window.sh" ]] && "$LAB/make-oc-window.sh"   # jaga varian jendela tetap sama
