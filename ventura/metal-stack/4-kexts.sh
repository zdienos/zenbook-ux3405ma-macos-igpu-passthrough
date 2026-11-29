#!/bin/bash
# 4-kexts.sh -- VENTURA adaptation of samwu's 4-kexts.sh: BUILD ONLY, for the macOS 13 SDK (Kernel.framework headers of
# MacOSX13.3.sdk) with -mmacosx-version-min=13.0. Nothing is installed, no kernel collection is rebuilt.
#   XeGfxAccel.kext   upstream builds only the macOS 26 variant (-DNM_TAHOE); samwu's macOS 15 variant is the same
#                     command line without it. Here: that non-Tahoe variant against the 13 SDK -> kexts/XeGfxAccel/13/
#   XeGfxAGDC.kext, NMIntelFB.kext, XeGfxIntelFB.kext: upstream scripts with 15.0 replaced by 13.0 where it is hardcoded
# Each kext is its own step and a failure does not stop the others (the point is to see what breaks on 13).
#   bash ~/metal-stack/4-kexts.sh
. "$(dirname "$0")/common.sh"
[ -f "$WTL/build/kext_flags.sh" ] || { echo "run 1-fetch.sh first"; exit 1; }
[ -d "$OGKM/src/nvidia/generated" ] || { echo "run 1-fetch.sh first (NVIDIA headers)"; exit 1; }
export OUTROOT=$OUTROOT/kexts OGKM SDKROOT
# kext_flags.sh takes the compiler from CXX: the deployment target rides along (compile and link)
export CXX="xcrun clang++ -mmacosx-version-min=$MIN"

accel13() {
  local s="$WTL/build/build_xegfxaccel_13.sh"
  # patches/wtl-ventura-kext.patch: with -DNM_IOFAM_ENUM_PARAMS four parameter types are enums, as macOS 13's
  # IOAcceleratorFamily2 exports them (7 symbols do not resolve otherwise; tests/iofam-names-probe.sh)
  grep -q NM_IOFAM_ENUM_PARAMS "$WTL/kexts/XeGfxAccel/accel/iofam/iofam_types.h" || (cd "$WTL" && git apply "$HERE/patches/wtl-ventura-kext.patch")
  sed -e 's/ -DNM_TAHOE/ -DNM_IOFAM_ENUM_PARAMS/' -e 's#out="$OUTROOT/$name/26"#out="$OUTROOT/$name/13"#' -e "s/printf '26  '/printf '13  '/" \
    "$WTL/build/build_xegfxaccel.sh" > "$s"
  if grep -q -- '-DNM_TAHOE' "$s"; then echo "sed left -DNM_TAHOE in $s"; return 1; fi
  grep -q 'name/13"' "$s" || { echo "sed did not move the output to .../13"; return 1; }
  local rc=0; bash "$s" || rc=$?
  local o="$OUTROOT/XeGfxAccel/13"
  echo "--- compiler: $(grep -c ': error:' "$o/accel.err" 2>/dev/null) error(s), $(grep -c ': warning:' "$o/accel.err" 2>/dev/null) warning(s)"
  grep ': error:' "$o/accel.err" | sed -E 's/^[^ ]+ error: //' | sort | uniq -c | sort -rn | head -60
  [ -s "$o/accelld.err" ] && { echo "--- linker:"; head -30 "$o/accelld.err"; }
  [ $rc -eq 0 ] || return $rc
  local k="$o/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel"
  [ -f "$k" ]
  echo "(kext binaries carry no LC_BUILD_VERSION: nothing to read a minos from)"
  nm -m "$k" | grep -c 'undefined' | xargs echo "undefined symbols (resolved at kernel-collection link):"
  # read-only: which of them this macOS can supply by name
  kmutil libraries -p "$o/XeGfxAccel.kext" > "$o/kmutil-libraries.txt" 2>&1; echo "kmutil libraries exit code: $?"
  grep -E ' in /| in multiple:' "$o/kmutil-libraries.txt" | sed -E 's/^[[:space:]]+//' | cut -d' ' -f1 | sort -u > "$o/resolved.txt"
  nm -u "$k" | sort -u | comm -23 - "$o/resolved.txt" > "$o/unresolved.txt"
  echo "symbols this macOS does NOT supply: $(wc -l < "$o/unresolved.txt" | tr -d ' ')"; c++filt < "$o/unresolved.txt" | head -40
}
agdc() {
  local s="$WTL/build/build_xegfxagdc_13.sh"
  sed -e "s/xcrun clang++ -arch x86_64/xcrun clang++ -mmacosx-version-min=$MIN -arch x86_64/g" "$WTL/build/build_xegfxagdc.sh" > "$s"
  [ "$(grep -c -- "-mmacosx-version-min=$MIN" "$s")" = 2 ]
  local rc=0; bash "$s" || rc=$?
  local o="$OUTROOT/XeGfxAGDC"
  echo "--- compiler: $(grep -c ': error:' "$o/cc.err" 2>/dev/null) error(s), $(grep -c ': warning:' "$o/cc.err" 2>/dev/null) warning(s)"
  grep ': error:' "$o/cc.err" | sed -E 's/^[^ ]+ error: //' | sort | uniq -c | sort -rn | head -40
  [ -s "$o/ld.err" ] && { echo "--- linker:"; head -30 "$o/ld.err"; }
  [ $rc -eq 0 ] || return $rc
}
fb() {   # fb <NMIntelFB|XeGfxIntelFB> <upstream script>
  local name=$1 s="$WTL/build/${2%.sh}_13.sh"
  sed -e "s/-mmacosx-version-min=15\.0/-mmacosx-version-min=$MIN/g" "$WTL/build/$2" > "$s"
  grep -n 'mmacosx-version-min\|SDK=' "$s" | cut -c1-160
  bash "$s" 2>&1
}
report() {
  local k
  for k in XeGfxAccel/13/XeGfxAccel XeGfxAGDC/XeGfxAGDC NMIntelFB/NMIntelFB XeGfxIntelFB/XeGfxIntelFB; do
    local b="$OUTROOT/$k.kext/Contents/MacOS/$(basename "$k")"
    printf '%-40s ' "$k.kext"; [ -f "$b" ] && echo "$(stat -f %z "$b") B $(shasum -a 256 "$b" | cut -c1-16)" || echo MISSING
  done
}
# step() exits the script on failure; here every kext gets its turn
try() { ( step "$@" ) || true; }
try build-accel-13 accel13
try build-agdc agdc
try build-nmintelfb fb NMIntelFB build_nmintelfb.sh
try build-xegfxintelfb fb XeGfxIntelFB build_xegfxintelfb.sh
step kext-report report
cat "$LOGS/kext-report.log"
