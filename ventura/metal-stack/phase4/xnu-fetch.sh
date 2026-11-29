#!/bin/bash
# xnu-fetch.sh -- Apple's open-source XNU for the two kernels (13.7.x = xnu-8796.141.3, 15.x = xnu-11417.*), only the
# files the vmap question needs, into ~/xnu-src/<tag>/ (read for comparison; nothing is built).
D=$HOME/xnu-src; mkdir -p "$D"; cd "$D" || exit 1
tags() { curl -fsSL "https://api.github.com/repos/apple-oss-distributions/xnu/tags?per_page=100" | grep '"name"' | sed -E 's/.*"name": "([^"]+)".*/\1/'; }
T=$(tags); echo "$T" | grep -E 'xnu-8796|xnu-1141|xnu-1121' | tr '\n' ' '; echo
for t in "${@:-xnu-8796.141.3 xnu-11417.140.69}"; do for tag in $t; do
  mkdir -p "$tag"
  for f in iokit/Kernel/IOMemoryDescriptor.cpp osfmk/i386/trap.c osfmk/device/device_vm.c osfmk/vm/vm_fault.c osfmk/kern/printf.c osfmk/kern/debug.c; do
    o="$tag/$(basename "$f")"; [ -s "$o" ] || curl -fsSL "https://raw.githubusercontent.com/apple-oss-distributions/xnu/$tag/$f" -o "$o" || echo "FAILED $tag $f"
  done; ls -la "$tag" | awk '{print $5, $9}' | tr '\n' ' '; echo
done; done
