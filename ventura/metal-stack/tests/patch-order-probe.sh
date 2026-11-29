#!/bin/bash
# patch-order-probe.sh -- VENTURA: which of samwu's patches apply to WTLIntelGfx v0.0.48 (+ wtl-ventura.patch) with and
# without xeflip/wtl-worktree.patch first. Works on throw-away copies under ~/src/ventura-tests/probe.
HERE="$(cd "$(dirname "$0")/.." && pwd)"; W=$HOME/src/WTLIntelGfx; T=$HOME/src/ventura-tests/probe
for variant in plain worktree; do
  D="$T/$variant"; rm -rf "$D"; mkdir -p "$D"
  ditto --norsrc --noextattr "$W/kexts" "$D/kexts"; ditto --norsrc --noextattr "$W/plugin" "$D/plugin"
  echo "##### $variant"
  if [ $variant = worktree ]; then (cd "$D" && patch -p1 -N < "$HERE/xeflip/wtl-worktree.patch" 2>&1 | grep -E 'patching|FAILED|failed|ignored|fuzz|offset' | sed 's/^/  worktree: /'); fi
  for n in xeflip gpufb wsmark backlight; do
    (cd "$D/kexts" && patch -p1 -N < "$HERE/xeflip/$n.patch" 2>&1 | grep -E 'FAILED|failed|ignored|fuzz|Reversed|previously' | sed "s/^/  kext $n: /"; echo "  kext $n: exit ${PIPESTATUS[0]}")
  done
  for n in wsmark-plugin hostsync-plugin renderfix-plugin framelog-plugin barrier-region-plugin surfpin-plugin hostalias-plugin; do
    (cd "$D" && patch -p1 -N < "$HERE/xeflip/$n.patch" 2>&1 | grep -E 'FAILED|failed|ignored|fuzz|Reversed|previously' | sed "s/^/  plugin $n: /"; echo "  plugin $n: exit ${PIPESTATUS[0]}")
  done
  (cd "$D" && patch -p1 -N < "$HERE/xeintelfb/bootvram.patch" 2>&1 | grep -E 'FAILED|failed|ignored|fuzz' | sed "s/^/  bootvram: /"; echo "  bootvram: exit ${PIPESTATUS[0]}")
  f="$D/kexts/XeGfxAccel/accel/nvrm-accel.cpp"
  echo "  markers: xeflip $(grep -c '<xeflip>' "$f")/5 XEFLIP_TRY $(grep -c 'XEFLIP_TRY' "$f")/3 nvXeHasPanel $(grep -c 'nvXeHasPanel' "$f")/3 nvXeWsMark $(grep -c 'nvXeWsMark' "$f")/3 plugin-mark $(grep -c 'nvmtl_xgdr_gpu_mark' "$D/plugin/nvmtl_vk.c")/2"
  find "$D" -name '*.rej' | sed 's/^/  reject: /'
done
