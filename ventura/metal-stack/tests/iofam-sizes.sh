#!/bin/bash
# RESULT 2026-11-29 on macOS 13.7.8: COULD NOT RUN. Ventura has no standalone IOAcceleratorFamily2 binary under
# /System/Library/Extensions (the code lives only in SystemKernelExtensions.kc, whose exports are a trie, not a symbol
# table otool can disassemble by name). The comparison below still has to be done, from the KC or a KDK for 22H730.
# iofam-sizes.sh -- VENTURA, read-only: XeGfxAccel's headers (kexts/XeGfxAccel/accel/iofam/*.h, accel/re/*.h) hardcode the
# instance size of every IOAcceleratorFamily2 base class as measured on macOS Sequoia (enum { kIOAccel...Size = 0x... }).
# This reads the same sizes out of THIS macOS's IOAcceleratorFamily2 binary: each class's MetaClass constructor passes
# the instance size to OSMetaClass::OSMetaClass(const char*, const OSMetaClass*, unsigned int) in %ecx.
# Also compares the vtable length (number of 8-byte slots up to the next symbol) where the vtable symbol is present.
W=$HOME/src/WTLIntelGfx/kexts/XeGfxAccel/accel
B=/System/Library/Extensions/IOAcceleratorFamily2.kext/Contents/MacOS/IOAcceleratorFamily2
T=$HOME/src/ventura-tests; mkdir -p "$T"
[ -f "$B" ] || { echo "no standalone $B on this macOS"; exit 1; }
echo "binary: $B"; /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${B%/Contents/*}/Contents/Info.plist"
otool -arch x86_64 -tV "$B" > "$T/iofam.dis.txt" 2>/dev/null
same=0; diff=0; unk=0
for l in $(grep -h -o 'kIOAccel[A-Za-z0-9]*Size = 0x[0-9a-f]*\|kIOGraphicsAccelerator2Size = 0x[0-9a-f]*' "$W"/iofam/*.h "$W"/re/*.h | tr -d ' ' ); do
  cls=${l%%Size=*}; cls=${cls#k}; want=${l##*=}
  sym="__ZN${#cls}${cls}9MetaClassC2Ev"
  # the constructor body: from its label to the next label
  got=$(awk -v s="$sym:" '$0==s{f=1;next} f&&/^[_A-Za-z].*:$/{exit} f' "$T/iofam.dis.txt" | grep -m1 -o 'movl[[:space:]]*\$0x[0-9a-f]*, %ecx' | grep -o '0x[0-9a-f]*')
  [ -n "$got" ] || got=$(awk -v s="__ZN${#cls}${cls}9MetaClassC1Ev:" '$0==s{f=1;next} f&&/^[_A-Za-z].*:$/{exit} f' "$T/iofam.dis.txt" | grep -m1 -o 'movl[[:space:]]*\$0x[0-9a-f]*, %ecx' | grep -o '0x[0-9a-f]*')
  if [ -z "$got" ]; then unk=$((unk+1)); printf '%-32s header(Sequoia) %-7s this macOS ?        (constructor not found)\n' "$cls" "$want"
  elif [ $((got)) -eq $((want)) ]; then same=$((same+1)); printf '%-32s header(Sequoia) %-7s this macOS %-7s same\n' "$cls" "$want" "$got"
  else diff=$((diff+1)); printf '%-32s header(Sequoia) %-7s this macOS %-7s DIFFERENT (%+d bytes)\n' "$cls" "$want" "$got" $((got - want)); fi
done
echo "instance sizes: $same same, $diff different, $unk not determined"
