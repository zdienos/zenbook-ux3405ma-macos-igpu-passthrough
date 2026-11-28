#!/bin/bash
# Diagnostik: TIDAK memuat XeGfx. Hanya mencatat keadaan, supaya shutdown terjadi
# dalam kondisi yang sama dengan sesi interaktif (panel menyala, tanpa driver GPU).
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
echo "== probe shutdown (tanpa XeGfx) =="; sw_vers | tr '\n' ' '; echo
kmutil showloaded 2>/dev/null | grep -iE 'watchthelight|org.local' || echo "tidak ada kext lab yang termuat"
echo "-- WindowServer: $(pgrep -x WindowServer >/dev/null && echo jalan || echo TIDAK)"
ioreg -l -w0 -r -c IOPCIDevice | grep -E '"(IOName|IOPCIPMCSState|IOPowerManagement|pcidebug)" = ' | grep -B1 -A2 '0:2:0' | cut -c1-200
pmset -g | grep -E 'displaysleep| sleep|hibernatemode|powernap' | tr -s ' '
echo "== selesai probe =="
