#!/bin/bash
# lib-census.sh -- VENTURA: the stage-less (library / visible) functions of the census, through nvmtl_visible_refs, with
# the translator before and after the sampler pass. Needs census.sh's dump (~/src/ventura-tests/census/ll).
#   bash ~/metal-stack/phase7/lib-census.sh [seconds per file, default 30]
H="$(cd "$(dirname "$0")" && pwd)"; C=$HOME/src/ventura-tests/census; X=$HOME/src/XeGfx-build/xlate; LIM=${1:-30}
cd "$C" || exit 1
clang -O1 -Wall -o "$C/lib-run" "$H/lib-run.c" || exit 1
run() { # run <tag> <dylib>
  : > "$C/lib-$1.txt"
  for d in "$C"/ll/*/; do k=$(basename "$d")
    find "$d" -name '*.ll' ! -name '*.vertex.ll' ! -name '*.fragment.ll' ! -name '*.kernel.ll' -print0 | xargs -0 -n 200 "$C/lib-run" "$2" "$LIM" 2>&1 | sed "s#^\([A-Z]*\) #\1 $k/#" >> "$C/lib-$1.txt"
  done
  echo "== lib $1 ($(basename "$2")): $(awk '{print $1}' "$C/lib-$1.txt" | sort | uniq -c | tr '\n' ' ')"
}
run after "$X/libnvmtl_translate.dylib"
run before "$X/libnvmtl_translate.dylib.pre-sampler"
echo "== stage-less files holding the Metal-31001 sampler object global: $(find "$C/ll" -name '*.ll' ! -name '*.vertex.ll' ! -name '*.fragment.ll' ! -name '*.kernel.ll' -print0 | xargs -0 grep -l 'constant %"struct.metal::sampler" {' 2>/dev/null | wc -l | tr -d ' ')"
echo "== reasons AFTER"
grep -E '^LIB(FAIL|TIMEOUT|CRASH) ' "$C/lib-after.txt" | sed -E 's/^[A-Z]+ [^ ]+ //' | cut -c1-150 | sort | uniq -c | sort -rn | head -20
echo "== not ok AFTER, by metallib"
grep -E '^LIB(FAIL|TIMEOUT|CRASH) ' "$C/lib-after.txt" | awk '{split($2,a,"/"); print a[1]}' | sort | uniq -c | while read -r c k; do echo "  $c  $(awk -v k="$k" '$1==k {print $4}' "$C/index.txt")"; done
echo "== regressions (LIBOK before, not after)"; join <(grep '^LIBOK ' "$C/lib-before.txt" | awk '{print $2}' | sort) <(grep -E '^LIB(FAIL|TIMEOUT|CRASH) ' "$C/lib-after.txt" | awk '{print $2}' | sort) | head -20
echo LIBCENSUS-DONE
