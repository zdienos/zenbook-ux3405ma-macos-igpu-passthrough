#!/bin/bash
# census2.sh -- VENTURA: finishes census.sh after it was stopped inside MPSMatrix (its kernels need ~60 s each).
#   after.txt  : kept; libraries that have no line in it yet are run now, except SKIP (the MPS / Espresso compute
#                libraries not already done: listed in the summary as NOT RUN)
#   before.txt : every library that after.txt covers, same files (sampled libraries: the same sample), old translator
#   bash ~/metal-stack/phase7/census2.sh [seconds per translation, default 20]
C=$HOME/src/ventura-tests/census; X=$HOME/src/XeGfx-build/xlate; LIM=${1:-20}; SKIP=" 69 70 71 72 93 "
cd "$C" || exit 1
for d in "$C"/ll/*/; do k=$(basename "$d"); ls "$d" | grep -q '\.ll$' || continue
  grep -q -E "^[A-Z]+ $k/" after.txt && continue
  case "$SKIP" in *" $k "*) echo "NOTRUN $k/ $(ls "$d" | grep -c '\.ll$') files" >> after.txt; continue ;; esac
  "$C/xl-run" "$X/libnvmtl_translate.dylib" "$LIM" "$d"*.ll 2>&1 | sed "s#^\([A-Z]*\) #\1 $k/#" >> after.txt; echo "after2 $k $(date +%T)" >> progress.txt
done
echo "== after: $(awk '{print $1}' after.txt | sort | uniq -c | tr '\n' ' ')"
: > before.txt
for k in $(grep -E '^(OK|FAIL|TIMEOUT|CRASH|LIB) ' after.txt | awk '{split($2,a,"/"); print a[1]}' | sort -un); do
  grep -E "^(OK|FAIL|TIMEOUT|CRASH|LIB) $k/" after.txt | awk -v c="$C/ll/" '{print c $2}' | tr '\n' '\0' | xargs -0 -n 300 "$C/xl-run" "$X/libnvmtl_translate.dylib.pre-sampler" "$LIM" 2>&1 | sed "s#^\([A-Z]*\) #\1 $k/#" >> before.txt
  echo "before2 $k $(date +%T)" >> progress.txt
done
echo "== before: $(awk '{print $1}' before.txt | sort | uniq -c | tr '\n' ' ')"
echo "== reasons AFTER (first line of the error, counted)"
grep -E '^(FAIL|TIMEOUT|CRASH) ' after.txt | sed -E 's/^[A-Z]+ [^ ]+ [a-z]+\[[^]]*\] //' | cut -c1-110 | sort | uniq -c | sort -rn | head -40
echo "== per metallib AFTER: ok fail timeout crash lib"
for k in $(awk '{split($2,a,"/"); print a[1]}' after.txt | sort -un); do
  echo "  $(grep -c "^OK $k/" after.txt) $(grep -c "^FAIL $k/" after.txt) $(grep -c "^TIMEOUT $k/" after.txt) $(grep -c "^CRASH $k/" after.txt) $(grep -c "^LIB $k/" after.txt) $(grep -E "^(SAMPLED|NOTRUN) $k/" after.txt | cut -d' ' -f1,3-) $(awk -v k="$k" '$1==k {print $4}' index.txt)"
done | awk '$2+$3+$4>0 || /SAMPLED|NOTRUN/'
echo "== fixed by the sampler pass (not OK before, OK after)"; join <(grep -E '^(FAIL|TIMEOUT|CRASH) ' before.txt | awk '{print $2}' | sort) <(grep '^OK ' after.txt | awk '{print $2}' | sort)
echo "== regressions (OK before, not OK after)"; join <(grep '^OK ' before.txt | awk '{print $2}' | sort) <(grep -E '^(FAIL|TIMEOUT|CRASH) ' after.txt | awk '{print $2}' | sort) | head -20
echo "== changed in the other direction or only by time limit (OK after with limit differences are possible: after ran at 60 s up to MPSImage, before at $LIM s)"
echo CENSUS2-DONE
