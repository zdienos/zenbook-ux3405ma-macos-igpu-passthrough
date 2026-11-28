#!/bin/bash
# Laporan keadaan desktop GPU Intel, dijalankan lewat SSH di akhir sesi (sebelum shutdown).
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
R=/Library/XeGfx/desktop/lab-last
echo "== penjaga =="; cat "$R/guard.log" 2>/dev/null
echo "== counter (awal, lalu 6 terakhir) =="; head -3 "$R/counters.log" 2>/dev/null; tail -6 "$R/counters.log" 2>/dev/null
echo "== riwayat gfx (uji terpandu) =="; sudo cat "$R/gfx-history.log" 2>/dev/null | tail -90
echo "== sakelar plugin =="; echo "xe-live=$(cat /Library/GPUBundles/nvmtl/xe-live 2>/dev/null || echo 0) nosurfpin=$([ -e /Library/GPUBundles/nosurfpin ] && echo ada || echo tidak) nobarrierregion=$([ -e /Library/GPUBundles/nobarrierregion ] && echo ada || echo tidak)"
echo "== log plugin: baris kunci =="; sudo cat /tmp/nvmtl.log 2>/dev/null | tr -cd '\11\12\15\40-\176' | grep -E 'WindowServer surfaces:|frame completion|xe-live wait mask|xe-race|==== gfx|WindowServer frames \(5 s\)|WindowServer marks: [0-9]+ composites' | tail -120 | cut -c1-260
echo "== kursor hardware (XeGfxIntelFB) =="; sudo dmesg | grep -i "hw cursor" | tail -12 | cut -c1-220; kmutil showloaded 2>/dev/null | grep -i XeGfxIntelFB | awk '{print $6,$7}'
echo "== kecerahan (XeGfxIntelFB) =="; sudo dmesg | grep -i "backlight" | tail -24 | cut -c1-220; sysctl debug.xeintelfb_brightness debug.xeintelfb_dpcd 2>&1; cat /Library/XeGfx/brightness-pref 2>/dev/null
echo "-- display di ioreg --"; ioreg -r -c IODisplay -w0 2>/dev/null | grep -E "^[ |]*\+-o|IODisplayParameters|IOClass|DisplayProductID|AppleSense|IODisplayConnectFlags" | cut -c1-400 | head -20
ioreg -w0 -l 2>/dev/null | grep -E "\+-o .*(XeGfxBacklight|AppleBacklightDisplay|AppleDisplay|IODisplayConnect|PNLF|XeGfxIntelFramebuffer|NVAccelFB|NMX[A-Za-z]*FB)" | cut -c1-200 | head -20
echo "== kamera =="; system_profiler SPCameraDataType 2>/dev/null | grep -E "Model ID|Unique ID|:$" | head -6; ioreg -p IOUSB -w0 2>/dev/null | grep -i -E "webcam|camera|UVC" | cut -c1-120 | head -3
echo "== zero-copy flip =="; cat "$R/xeflip.log" 2>/dev/null | tail -12
echo "== mode layar =="; U=$(stat -f %Su /dev/console); sudo launchctl asuser "$(id -u "$U")" sudo -u "$U" /usr/local/bin/dispmode list 2>&1 | head -24
echo "== daftar izin =="; cat /Library/GPUBundles/nvmtl-allow.txt 2>/dev/null
echo "== sysctl =="; sysctl debug.nvaccelfb debug.nvaccel_iop debug.xegfx_agdc debug.xegfx_agdc_k5 debug.nmxaccel_headless debug.xegfx_stage 2>&1 | tr '\n' ' '; echo
sysctl debug 2>/dev/null | grep -E 'nvaccel_(pipe|iop|xeflip|surface)|xegfx_spin' | cut -c1-200
echo "== WindowServer =="; ps -axo pid,etime,pcpu,rss,comm | grep -E 'WindowServer|loginwindow|Dock$|Finder$' | grep -v grep
echo "== Metal menurut sistem =="; system_profiler SPDisplaysDataType 2>&1 | grep -E 'Chipset|Type:|Resolution|UI Looks|Vendor|Device ID|Metal|VRAM|Framebuffer Depth|Display Type|Main Display' | cut -c1-110
echo "== crash WindowServer =="; ls -t /Library/Logs/DiagnosticReports/ ~/Library/Logs/DiagnosticReports/ 2>/dev/null | grep -iE 'WindowServer|panic' | head -6
echo "== log plugin WindowServer (akhir) =="; sudo tail -15 /tmp/nvmtl.log 2>/dev/null | tr -cd '\11\12\15\40-\176' | cut -c1-220
echo "== env + jalur surface WindowServer =="
sudo ps eww -o command= -p "$(pgrep -x WindowServer | head -1)" 2>/dev/null | tr ' ' '\n' | grep '^NVMTL_' | tr '\n' ' '; echo
sudo cat /tmp/nvmtl.log 2>/dev/null | tr -cd '\11\12\15\40-\176' | grep -E 'IOSurface (copies|textures)|host import|surface in through|copied in and out|surface-in' | sed -E 's/^pid [0-9]+ NVMTL: +//; s/surface [0-9]+/surface N/g; s/#[0-9]+/#N/g; s/seed [0-9]+/seed N/; s/row [0-9]+ bytes/row N bytes/' | cut -c1-170 | sort | uniq -c | sort -rn | head -8
echo "== plugin per proses (ringkas) =="
sudo cat /tmp/nvmtl.log 2>/dev/null | tr -cd '\11\12\15\40-\176' | grep -E 'allow-listed: |not allow-listed|denied by list|no device for|cannot|[Ff]ail|unsupported|UNSUPPORTED|abort|crash' | sed -E 's/^pid [0-9]+ NVMTL: +//; s/0x[0-9a-f]+/0x…/g; s/[0-9]{3,}/N/g' | cut -c1-150 | sort | uniq -c | sort -rn | head -30
echo "== crash aplikasi sesi ini =="; ls -t ~/Library/Logs/DiagnosticReports/ /Library/Logs/DiagnosticReports/ 2>/dev/null | grep -vE 'WindowServer|panic|shutdown_stall|^$|:$' | head -12
echo "== kernel (nvaccel/agdc, 40 baris terakhir) =="; sudo dmesg | grep -iE 'nvaccel|agdc|nmx|xeintelfb|XeGfx:' | tail -40 | cut -c1-230
echo "== penolakan library validation (8 menit terakhir) =="
/usr/bin/log show --last 8m --style compact --predicate 'eventMessage CONTAINS "Library Validation failed"' 2>/dev/null | grep -v '^Timestamp' | cut -c1-260 | sort -u -k5 | head -4
echo "== WindowServer: error/CoreDisplay/GPUWrangler (start terakhir, 40 baris) =="
/usr/bin/log show --info --last 8m --style compact --predicate 'process == "WindowServer" AND (messageType == error OR subsystem == "com.apple.CoreDisplay" OR subsystem == "com.apple.GPUWrangler" OR eventMessage CONTAINS[c] "metal" OR eventMessage CONTAINS[c] "NVMTL")' 2>/dev/null | grep -vE 'IOHID|ApplePCIe|CoreRCPlugin|User Defaults|AddMainOfflineBreadcrumb|^\s+[0-9]+\s+0x|HIDPlugins|No factory' | tail -40 | cut -c1-300
