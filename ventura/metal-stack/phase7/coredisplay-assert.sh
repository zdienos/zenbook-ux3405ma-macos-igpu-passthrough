#!/bin/bash
# coredisplay-assert.sh -- read-only: which assertion in CoreDisplay_CreateDisplayForCGXDisplayDevice (macOS 13.7.8) is
# at +3434 (WindowServer crash B of 2026-11-29 14:13:43ff). The function is not exported and the framework lives only
# in the dyld shared cache, so a tiny process that loads CoreDisplay is run under lldb (as root: no debugger
# authorisation dialog over SSH) and the function is disassembled there.
T=$HOME/src/ventura-tests/cd; mkdir -p "$T"
printf '#include <dlfcn.h>\n#include <unistd.h>\nint main(void){ dlopen("/System/Library/Frameworks/CoreDisplay.framework/Versions/A/CoreDisplay",2); pause(); return 0; }\n' > "$T/cd.c"
clang -o "$T/cd" "$T/cd.c"
"$T/cd" & pid=$!; sleep 1
sudo lldb -b -p $pid -o "disassemble -n CoreDisplay_CreateDisplayForCGXDisplayDevice" -o "detach" > "$T/dis.txt" 2>&1
kill $pid 2>/dev/null
echo "disassembly lines: $(wc -l < "$T/dis.txt")"
n=$(grep -n "<+3429>" "$T/dis.txt" | head -1 | cut -d: -f1)
[ -n "$n" ] || n=$(grep -n "<+34[0-3][0-9]>" "$T/dis.txt" | head -1 | cut -d: -f1)
[ -n "$n" ] && sed -n "$((n-14)),$((n+1))p" "$T/dis.txt" | sed -E 's/^ +//' | cut -c1-200
echo "== __assert_rtn call sites in the function: $(grep -c '__assert_rtn' "$T/dis.txt")"
