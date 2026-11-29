#!/bin/bash
# air-test.sh -- VENTURA item 4: (a) the air-runtime step of samwu's desktop/add-bitcode-reader.sh (step 1 only):
# MacPorts LLVM 20's libLLVM.dylib and every MacPorts library it needs, relinked to @loader_path, into
# /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime  (b) offline translation test of this macOS's
# system metallibs with phase2/air-test.m. No GPU needed; no WindowServer involvement.
#   bash ~/metal-stack/phase2/air-test.sh
set -uo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; T=$HOME/src/ventura-tests/air; mkdir -p "$T"
LLVMLIB=/opt/local/libexec/llvm-20/lib; B=/Library/GPUBundles/NVMTLDriver.bundle; STAGE=$T/air-runtime
resolve() { case "$1" in /opt/local/*) echo "$1" ;; @rpath/*) local b=${1#@rpath/}; for d in "$LLVMLIB" /opt/local/lib; do [ -f "$d/$b" ] && { echo "$d/$b"; return; }; done ;; esac; }
pull() {
  local src=$1 base; base=$(basename "$src"); [ -f "$STAGE/$base" ] && return 0
  cp -L "$src" "$STAGE/$base" && chmod 755 "$STAGE/$base"; install_name_tool -id "@loader_path/$base" "$STAGE/$base" 2>/dev/null
  local dep real
  for dep in $(otool -L "$src" | tail -n +2 | awk '{print $1}'); do
    real=$(resolve "$dep"); [ -n "$real" ] || continue; [ "$(basename "$real")" = "$base" ] && continue
    install_name_tool -change "$dep" "@loader_path/$(basename "$real")" "$STAGE/$base" 2>/dev/null; pull "$real" || return 1
  done
}
echo "== air-runtime"
rm -rf "$STAGE"; mkdir -p "$STAGE"; pull "$LLVMLIB/libLLVM.dylib" || { echo "pull failed"; exit 1; }
for f in "$STAGE"/*.dylib; do codesign -s - -f "$f" >/dev/null 2>&1; done
echo "files: $(ls "$STAGE" | tr '\n' ' ')"; du -sh "$STAGE" | cut -f1
left=$(for f in "$STAGE"/*.dylib; do otool -L "$f" | tail -n +2 | awk '{print $1}' | grep -E '^(/opt/local|@rpath)'; done); [ -z "$left" ] || { echo "still outside: $left"; exit 1; }
for f in "$STAGE"/*.dylib; do printf '%-24s %s\n' "$(basename "$f")" "$(vtool -show-build "$f" | grep -E 'minos' | tr -s ' ')"; done
nm -gU "$STAGE/libLLVM.dylib" > "$T/exports.txt" 2>/dev/null
for s in LLVMContextCreate LLVMContextDispose LLVMContextSetDiagnosticHandler LLVMCreateMemoryBufferWithMemoryRangeCopy LLVMDisposeMemoryBuffer \
         LLVMParseBitcodeInContext2 LLVMPrintModuleToString LLVMDisposeModule LLVMDisposeMessage LLVMGetDiagInfoDescription LLVMGetDiagInfoSeverity; do
  grep -q " _$s\$" "$T/exports.txt" || echo "MISSING in libLLVM: $s"; done
sudo rm -rf "$B/Contents/MacOS/air-runtime"; sudo ditto --norsrc --noextattr "$STAGE" "$B/Contents/MacOS/air-runtime"
sudo chown -R root:wheel "$B"; sudo chmod -R u=rwX,go=rX "$B"; sudo codesign -s - -f "$B" >/dev/null 2>&1; codesign -v "$B" && echo "bundle signature valid"
ls -la /Library/GPUBundles/nvmtl/air-opt 2>/dev/null || echo "no /Library/GPUBundles/nvmtl/air-opt (samwu takes it from VedCloud's package: Apple LLVM 32023, macOS 14+; not available here)"
echo "== metallibs of this macOS"
/usr/bin/clang -fobjc-arc -O1 -mmacosx-version-min=13.0 -o "$T/air-test" "$H/air-test.m" -framework Foundation || exit 1
L="$T/metallibs.txt"; : > "$L"
for d in /System/Library/Frameworks/CoreDisplay.framework /System/Library/Frameworks/QuartzCore.framework /System/Library/PrivateFrameworks/SkyLight.framework \
         /System/Library/Frameworks/CoreImage.framework /System/Library/Frameworks/Metal.framework /System/Library/Frameworks/MetalPerformanceShaders.framework \
         /System/Library/Frameworks/AppKit.framework /System/Library/PrivateFrameworks/CoreUI.framework /System/Library/Frameworks/CoreVideo.framework \
         /System/Library/PrivateFrameworks/VideoProcessing.framework /System/Library/Frameworks/VideoToolbox.framework /System/Library/Frameworks/WebKit.framework \
         /System/Library/PrivateFrameworks/CoreRE.framework /System/Library/Frameworks/SpriteKit.framework /System/Library/Frameworks/SceneKit.framework; do
  [ -d "$d" ] && find "$d" -name '*.metallib' 2>/dev/null >> "$L"
done
echo "found $(wc -l < "$L" | tr -d ' ') metallibs"; head -c 16 /System/Library/Frameworks/CoreDisplay.framework/Versions/A/Resources/default.metallib | xxd | head -1
: > /tmp/nvmtl.log 2>/dev/null
# the three the desktop needs first, then the rest (at most 60)
# the three the desktop needs first, then every other one below 300 kB (the plain per-function path of this test hands
# the whole module text to the translator for each function: CoreImage's 1.2 MB library takes many minutes that way)
PRI=$(grep -E 'CoreDisplay|QuartzCore|SkyLight' "$L")
REST=$(grep -v -E 'CoreDisplay|QuartzCore|SkyLight' "$L" | while read -r f; do [ "$(stat -f %z "$f")" -lt 300000 ] && echo "$f"; done | head -40)
NVMTL_AIRCACHE=$T/aircache "$T/air-test" "$B/Contents/MacOS/NVMTLDriver" /Library/GPUBundles/nvmtl/libnvmtl_translate.dylib $PRI $REST > "$T/air-test.out" 2>&1
cut -c1-330 "$T/air-test.out"
echo "== /tmp/nvmtl.log (reader lines)"; grep -c . /tmp/nvmtl.log; grep -E 'bitcode reader|air-opt|unavailable|FAILED|failed|refus' /tmp/nvmtl.log | sed -E 's/^pid [0-9]+ //' | cut -c1-220 | sort | uniq -c | sort -rn | head -25
ls "$HOME/Library/Logs/DiagnosticReports" | tail -3
