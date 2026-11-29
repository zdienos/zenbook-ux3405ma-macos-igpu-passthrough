#!/bin/bash
# census.sh -- VENTURA: offline translation census over EVERY metallib under /System/Library (no GPU).
#   1. air-dump: the AIR text of every function of every metallib, as the plugin produces it  -> ~/src/ventura-tests/census/ll/<n>/
#   2. xl-run with the translator BEFORE the sampler fix (libnvmtl_translate.dylib.pre-sampler) and AFTER (current build)
#   3. summary: per translator OK / FAIL / TIMEOUT / CRASH / LIB counts, reasons, and every file that is not OK after
#   bash ~/metal-stack/phase7/census.sh [seconds per translation, default 90]
H="$(cd "$(dirname "$0")" && pwd)"; C=$HOME/src/ventura-tests/census; X=$HOME/src/XeGfx-build/xlate; LIM=${1:-90}
PL=/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver
mkdir -p "$C/ll"; cd "$C" || exit 1
clang -fobjc-arc -O1 -o "$C/air-dump" "$H/air-dump.m" -framework Foundation || exit 1
clang -O1 -Wall -o "$C/xl-run" "$H/xl-run.c" || exit 1
if [ ! -s "$C/metallibs.txt" ]; then find /System/Library /Library/Apple -name '*.metallib' 2>/dev/null | sort > "$C/metallibs.txt"; fi
echo "metallibs: $(wc -l < "$C/metallibs.txt" | tr -d ' ')"
n=0; : > "$C/index.txt"
while read -r m; do
  n=$((n+1)); d="$C/ll/$n"
  if [ ! -f "$d/.done" ]; then mkdir -p "$d"; NVMTL_AIRCACHE="$C/aircache" NVMTL_LOG_PATH="$C/dump-nvmtl.log" "$C/air-dump" "$PL" "$m" "$d" '*' > "$d/.dump.txt" 2>&1; touch "$d/.done"; fi
  echo "$n $(ls "$d" | grep -c '\.ll$') $(stat -f %z "$m") $m" >> "$C/index.txt"
done < "$C/metallibs.txt"
echo "functions dumped: $(find "$C/ll" -name '*.ll' | wc -l | tr -d ' ') from $(grep -c . "$C/index.txt") metallibs ($(awk '$2==0' "$C/index.txt" | wc -l | tr -d ' ') gave none)"
echo "modules containing the Metal-31001 sampler object global: $(grep -l 'constant %"struct.metal::sampler" {' -r "$C/ll" 2>/dev/null | wc -l | tr -d ' ')"
run() { # run <tag> <dylib>
  [ -f "$2" ] || { echo "no $2"; return; }
  : > "$C/$1.txt"
  for d in "$C"/ll/*/; do k=$(basename "$d"); ls "$d" | grep -q '\.ll$' || continue
    # the four MPS/Espresso libraries hold ~8800 compute kernels (hours at one process each) and are not on the desktop
    # path: SAMPLE files of each (default 150) unless SAMPLE=0
    nf=$(ls "$d" | grep -c '\.ll$')
    if [ "$nf" -gt 800 ] && [ "${SAMPLE:-150}" != 0 ]; then
      ls "$d"*.ll | awk -v n="$nf" -v s="${SAMPLE:-150}" 'NR % int(n / s) == 1' | head -"${SAMPLE:-150}" > "$C/.sample"; echo "SAMPLED $k/ $(wc -l < "$C/.sample" | tr -d ' ') of $nf" >> "$C/$1.txt"
      xargs "$C/xl-run" "$2" "$LIM" < "$C/.sample" 2>&1 | sed "s#^\([A-Z]*\) #\1 $k/#" >> "$C/$1.txt"; echo "$1 $k $(date +%T) sampled" >> "$C/progress.txt"; continue
    fi
    "$C/xl-run" "$2" "$LIM" "$d"*.ll 2>&1 | sed "s#^\([A-Z]*\) #\1 $k/#" >> "$C/$1.txt"; echo "$1 $k $(date +%T)" >> "$C/progress.txt"; done
  echo "== $1 ($(basename "$2")): $(awk '{print $1}' "$C/$1.txt" | sort | uniq -c | tr '\n' ' ')"
}
run after "$X/libnvmtl_translate.dylib"
[ "${SKIP_BEFORE:-0}" = 1 ] || run before "$X/libnvmtl_translate.dylib.pre-sampler"
echo "== reasons AFTER (first line of the error, counted)"
grep -E '^(FAIL|TIMEOUT|CRASH) ' "$C/after.txt" | sed -E 's/^[A-Z]+ [^ ]+ [a-z]+\[[^]]*\] //' | cut -c1-150 | sort | uniq -c | sort -rn | head -40
echo "== not OK AFTER, by metallib"
grep -E '^(FAIL|TIMEOUT|CRASH) ' "$C/after.txt" | awk '{split($2,a,"/"); print a[1]}' | sort | uniq -c | while read -r c k; do echo "  $c  $(awk -v k="$k" '$1==k {print $4}' "$C/index.txt")"; done
echo "== fixed by the sampler pass (FAIL before, OK after)"; join <(grep '^FAIL ' "$C/before.txt" | awk '{print $2}' | sort) <(grep '^OK ' "$C/after.txt" | awk '{print $2}' | sort) | head -20
echo "== regressions (OK before, not OK after)"; join <(grep '^OK ' "$C/before.txt" | awk '{print $2}' | sort) <(grep -E '^(FAIL|TIMEOUT|CRASH) ' "$C/after.txt" | awk '{print $2}' | sort) | head -20
echo CENSUS-DONE
