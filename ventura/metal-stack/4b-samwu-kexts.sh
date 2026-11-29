#!/bin/bash
# 4b-samwu-kexts.sh -- VENTURA: the prepare+build halves of samwu's 7-xeflip.sh (XeGfxAccel 0.9.6 = v0.0.48 + xeflip,
# gpufb, wsmark, backlight) and 8-xeintelfb.sh (XeGfxIntelFB 0.9.7 = bootvram + backlight), for the macOS 13 SDK with
# -mmacosx-version-min=13.0. BUILD ONLY: no collect, nothing installed, no kernel collection touched.
#   bash ~/metal-stack/4b-samwu-kexts.sh
. "$(dirname "$0")/common.sh"
[ "$(git -C "$WTL" rev-parse HEAD)" = "$WTL_REV" ] || { echo "$WTL is not at $WTL_TAG"; exit 1; }
KOUT=$OUTROOT/kexts
export OGKM SDKROOT
S="$HERE/xeflip"; P="$SRC/XeGfxAccel-xeflip"; B="$KOUT/XeGfxAccel/xeflip"
S2="$HERE/xeintelfb"; P2="$SRC/XeGfxIntelFB-bootvram"; B2="$KOUT/XeGfxIntelFB-bootvram"

accel_prepare() {
  # The released binaries are v0.0.48 + xeflip/wtl-worktree.patch (samwu's uncommitted edits to XeGfxAGDC, XeGfxAccel
  # and the plugin; release/THIRD-PARTY.txt); gpufb.patch only applies on top of it. So the copy gets it first.
  rm -rf "$P"; mkdir -p "$P/build"
  ditto --norsrc --noextattr "$WTL/kexts" "$P/kexts"; ditto --norsrc --noextattr "$WTL/plugin" "$P/plugin"
  (cd "$P" && patch -p1 -N < "$S/wtl-worktree.patch")
  local n; for n in xeflip gpufb wsmark backlight; do (cd "$P/kexts" && patch -p1 -N < "$S/$n.patch"); done
  cp "$S/xeflip_core.h" "$S/xeflip_glue.inc" "$P/kexts/XeGfxAccel/accel/"
  [ -z "$(find "$P" -name '*.rej')" ]
  local f="$P/kexts/XeGfxAccel/accel/nvrm-accel.cpp"
  [ "$(grep -c '<xeflip>' "$f")" = 5 ] && [ "$(grep -c 'XEFLIP_TRY' "$f")" = 3 ] && [ "$(grep -c 'nvXeHasPanel' "$f")" = 3 ] && [ "$(grep -c 'nvXeWsMark' "$f")" = 3 ]
}
accel_build() {
  local s="$WTL/build/build_xegfxaccel_xeflip13.sh" k="$B/XeGfxAccel.kext"
  grep -q NM_IOFAM_ENUM_PARAMS "$P/kexts/XeGfxAccel/accel/iofam/iofam_types.h" || { echo "run 4-kexts.sh first (wtl-ventura-kext.patch is not in the tree)"; return 1; }
  sed -e 's/ -DNM_TAHOE/ -DNM_IOFAM_ENUM_PARAMS/' -e "s#^SRC=\"\$REPO/kexts/XeGfxAccel\"#SRC=\"$P/kexts/XeGfxAccel\"#" \
      -e 's#out="$OUTROOT/$name/26"#out="$OUTROOT/$name/xeflip"#' -e "s/printf '26  '/printf 'xeflip13  '/" \
      "$WTL/build/build_xegfxaccel.sh" > "$s"
  local rc=0
  OUTROOT="$KOUT" CXX="xcrun clang++ -mmacosx-version-min=$MIN" bash "$s" || rc=$?
  echo "--- compiler: $(grep -c ': error:' "$B/accel.err" 2>/dev/null) error(s), $(grep -c ': warning:' "$B/accel.err" 2>/dev/null) warning(s)"
  grep ': error:' "$B/accel.err" | cut -c1-220 | head -40 || true
  [ $rc -eq 0 ] && [ -f "$k/Contents/MacOS/XeGfxAccel" ]
  plutil -replace CFBundleVersion -string 0.9.6 "$k/Contents/Info.plist"
  strings "$k/Contents/MacOS/XeGfxAccel" | grep 'xeflip: frame #' > /dev/null || { echo "the binary has no xeflip code"; return 1; }
  nm -m "$k/Contents/MacOS/XeGfxAccel" | grep -c 'undefined' | xargs echo "undefined symbols:"
  kmutil libraries -p "$k" > "$B/kmutil-libraries.txt" 2>&1; echo "kmutil libraries exit code: $?"
  grep -E ' in /| in multiple:' "$B/kmutil-libraries.txt" | sed -E 's/^[[:space:]]+//' | cut -d' ' -f1 | sort -u > "$B/resolved.txt"
  nm -u "$k/Contents/MacOS/XeGfxAccel" | sort -u | comm -23 - "$B/resolved.txt" > "$B/unresolved.txt"
  echo "symbols this macOS does NOT supply: $(wc -l < "$B/unresolved.txt" | tr -d ' ')"; c++filt < "$B/unresolved.txt" | head -40
}
agdc_build() {   # XeGfxAGDC from the copy with wtl-worktree.patch -> kexts/XeGfxAGDC-worktree
  sed -e "s/xcrun clang++ -arch x86_64/xcrun clang++ -mmacosx-version-min=$MIN -arch x86_64/g" "$WTL/build/build_xegfxagdc.sh" > "$P/build/build_xegfxagdc.sh"
  local o="$KOUT/XeGfxAGDC-worktree"
  OUTROOT="$o" bash "$P/build/build_xegfxagdc.sh"
  echo "--- compiler: $(grep -c ': error:' "$o/XeGfxAGDC/cc.err") error(s), $(grep -c ': warning:' "$o/XeGfxAGDC/cc.err") warning(s)"
  nm -m "$o/XeGfxAGDC/XeGfxAGDC.kext/Contents/MacOS/XeGfxAGDC" | grep -c 'undefined' | xargs echo "undefined symbols:"
  kmutil libraries -p "$o/XeGfxAGDC/XeGfxAGDC.kext" > "$o/kmutil-libraries.txt" 2>&1; echo "kmutil libraries exit code: $?"
  grep -c ' in /\| in multiple:' "$o/kmutil-libraries.txt" | xargs echo "symbols this macOS supplies:"
}
fb_prepare() {
  rm -rf "$P2"; mkdir -p "$P2/kexts" "$P2/build"
  ditto --norsrc --noextattr "$WTL/kexts/XeGfxIntelFB" "$P2/kexts/XeGfxIntelFB"
  sed -e "s/-mmacosx-version-min=15\.0/-mmacosx-version-min=$MIN/g" "$WTL/build/build_xegfxintelfb.sh" > "$P2/build/build_xegfxintelfb.sh"
  (cd "$P2" && patch -p1 -N < "$S2/bootvram.patch")
  [ "$(grep -c 'xifbAddConsoleRange' "$P2/kexts/XeGfxIntelFB/intelfb.cpp")" = 2 ]
}
fb_build() {
  local k="$B2/XeGfxIntelFB/XeGfxIntelFB.kext"
  OUTROOT="$B2" bash "$P2/build/build_xegfxintelfb.sh" 2>&1
  [ -f "$k/Contents/MacOS/XeGfxIntelFB" ]
  strings "$k/Contents/MacOS/XeGfxIntelFB" | grep 'boot vram: console' > /dev/null || { echo "the binary has no bootvram code"; return 1; }
  nm -m "$k/Contents/MacOS/XeGfxIntelFB" | grep -c 'undefined' | xargs echo "undefined symbols:"
  kmutil libraries -p "$k" > "$B2/kmutil-libraries.txt" 2>&1; echo "kmutil libraries exit code: $?"
  grep -c ' in /\| in multiple:' "$B2/kmutil-libraries.txt" | xargs echo "symbols this macOS supplies:"
}
# a failed prepare skips its builds; the other kext still gets its turn
if ( step samwu-accel-prepare accel_prepare ); then ( step samwu-accel-build accel_build ) || true; ( step samwu-agdc-build agdc_build ) || true; fi
if ( step samwu-fb-prepare fb_prepare ); then ( step samwu-fb-build fb_build ) || true; fi
for l in samwu-accel-build samwu-agdc-build samwu-fb-build; do echo "--- $l"; grep -v 'was built for newer macOS version' "$LOGS/$l.log" | tail -8; done
