#!/bin/bash
# 7-install-test.sh -- VENTURA milestone test. Userland only: NO kext is installed, no kernel collection or boot
# setting is touched.
#   install: libdrm, libvulkan_intel, libnvmtl_translate -> /Library/GPUBundles/nvmtl (install names fixed the way
#            samwu's install/install-metal.sh does it, ad-hoc signed, intel_icd.json), NVMTLDriver.bundle ->
#            /Library/GPUBundles/NVMTLDriver.bundle; root:wheel, a+rX
#   test:    each binary in its own process with  perl -MDynaLoader -e 'DynaLoader::dl_load_file(path,0)' ; exit code,
#            new crash reports in ~/Library/Logs/DiagnosticReports and /Library/Logs/DiagnosticReports, minos/sdk,
#            what the plugin wrote to /tmp/nvmtl.log
#   bash ~/metal-stack/7-install-test.sh            (sudo is used for the copy)
. "$(dirname "$0")/common.sh"
GB=/Library/GPUBundles/nvmtl; PB=/Library/GPUBundles/NVMTLDriver.bundle
install_userland() {
  sudo mkdir -p "$GB"
  local f
  for f in libdrm.2.dylib libvulkan_intel.dylib; do sudo cp "$X/prefix/lib/$f" "$GB/$f.new"; done
  sudo cp "$OUTROOT/xlate/libnvmtl_translate.dylib" "$GB/libnvmtl_translate.dylib.new"
  local OLDDRM; OLDDRM=$(otool -L "$GB/libvulkan_intel.dylib.new" | awk '/libdrm\.2\.dylib/ {print $1; exit}')
  sudo install_name_tool -id "$GB/libdrm.2.dylib" "$GB/libdrm.2.dylib.new"
  sudo install_name_tool -id "$GB/libvulkan_intel.dylib" -change "$OLDDRM" "$GB/libdrm.2.dylib" "$GB/libvulkan_intel.dylib.new"
  sudo install_name_tool -id "$GB/libnvmtl_translate.dylib" "$GB/libnvmtl_translate.dylib.new"
  for f in libdrm.2.dylib libvulkan_intel.dylib libnvmtl_translate.dylib; do
    sudo codesign -s - -f "$GB/$f.new"; sudo mv -f "$GB/$f.new" "$GB/$f"
  done
  printf '{\n    "file_format_version": "1.0.1",\n    "ICD": {\n        "library_path": "%s",\n        "api_version": "1.4.363",\n        "library_arch": "64"\n    }\n}\n' \
    "$GB/libvulkan_intel.dylib" | sudo tee "$GB/intel_icd.json" > /dev/null
  sudo rm -rf "$PB"
  sudo ditto --norsrc --noextattr "$OUTROOT/plugin/NVMTLDriver.bundle" "$PB"
  sudo codesign -s - -f "$PB"
  sudo chown -R root:wheel /Library/GPUBundles; sudo chmod -R u=rwX,go=rX /Library/GPUBundles
  ls -lR /Library/GPUBundles
}
loadtest() {
  local f rc bad=0
  local D1=$HOME/Library/Logs/DiagnosticReports D2=/Library/Logs/DiagnosticReports
  mkdir -p "$D1"
  ls "$D1" "$D2" 2>/dev/null | sort > /tmp/ventura-crash-before.txt
  : > /tmp/nvmtl.log 2>/dev/null || sudo rm -f /tmp/nvmtl.log
  for f in "$GB/libdrm.2.dylib" "$GB/libvulkan_intel.dylib" "$GB/libnvmtl_translate.dylib" "$PB/Contents/MacOS/NVMTLDriver"; do
    echo "##### $f"
    shasum -a 256 "$f" | cut -c1-16
    vtool -show-build "$f" | grep -E 'minos|sdk' | tr -s ' '
    codesign -v "$f" 2>&1 | sed 's/^/codesign: /'; codesign -v "$f" 2>/dev/null && echo "codesign: valid"
    set +e
    F="$f" /usr/bin/perl -MDynaLoader -e 'DynaLoader::dl_load_file($ENV{F},0) or die DynaLoader::dl_error(); print "dlopen ok\n"'
    rc=$?
    set -e
    echo "exit code: $rc"; [ $rc -eq 0 ] || bad=1
  done
  sleep 12   # ReportCrash writes its .ips a few seconds after a crash
  ls "$D1" "$D2" 2>/dev/null | sort > /tmp/ventura-crash-after.txt
  echo "##### new crash reports:"; comm -13 /tmp/ventura-crash-before.txt /tmp/ventura-crash-after.txt | sed 's/^/NEW: /'
  [ -z "$(comm -13 /tmp/ventura-crash-before.txt /tmp/ventura-crash-after.txt)" ] && echo "none"
  echo "##### /tmp/nvmtl.log"; cat /tmp/nvmtl.log 2>/dev/null || echo "(no log)"
  echo "##### verdict: $([ $bad -eq 0 ] && echo 'every dlopen returned 0' || echo 'AT LEAST ONE dlopen FAILED')"
}
step install-userland install_userland
step loadtest loadtest
cat "$LOGS/loadtest.log"
