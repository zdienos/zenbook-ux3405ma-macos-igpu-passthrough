#!/bin/bash
# why-touch-failed.sh -- read-only: the machine code of XgCompat13 1.1.0's page-touch loop (the installed binary), and
# the XNU 8796 sources of the two alternatives (IOMemoryMap::wireRange, getPhysicalSegment's coalescing).
B=/Library/Extensions/XgCompat13.kext/Contents/MacOS/XgCompat13
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' /Library/Extensions/XgCompat13.kext/Contents/Info.plist
echo "== 1. wrapper in the installed 1.1.0: every instruction that reads or writes memory through a register other than rsp/rbp/rip"
otool -tV "$B" | awk '/^__ZN18XgCompat13MemDescr19createMappingInTaskEP4taskyjyy:/{f=1;next} f&&/^[_A-Za-z].*:$/{exit} f' > /tmp/wrap.dis
wc -l < /tmp/wrap.dis | xargs echo "instructions:"
echo "-- lock-prefixed instructions:"; grep -n 'lock' -A1 /tmp/wrap.dis | cut -c1-120
echo "-- the loop that should touch the pages (around the pages-touched counter, OSAddAtomic64/incq):"
grep -n 'orb\|orl\|xaddq\|incq\|addq.*\$0x1000\|mfence' /tmp/wrap.dis | cut -c1-120 | head -20
echo "== 2. xnu-8796 IOMemoryMap::wireRange"
awk '/^IOMemoryMap::wireRange\(/,/^}/' "$HOME/xnu-src/xnu-8796.141.3/IOMemoryDescriptor.cpp" | cut -c1-150
echo "== 3. xnu-8796 getPhysicalSegment, physical types: adjacent ranges are merged (so splitting ranges into single pages changes nothing)"
awk '/^IOGeneralMemoryDescriptor::getPhysicalSegment\(/,/^}/' "$HOME/xnu-src/xnu-8796.141.3/IOMemoryDescriptor.cpp" | sed -n '25,56p' | cut -c1-150
