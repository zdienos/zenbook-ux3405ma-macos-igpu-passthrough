#!/bin/bash
cd "$HOME/xnu-src" || exit 1; A=xnu-8796.141.3; B=xnu-11417.140.69
echo "== vm_fault.c $A around the phys_contiguous block mapping"; sed -n '6150,6215p' $A/vm_fault.c | cut -c1-140
echo "== printf: where %j is handled"; grep -n "'j'\|intmax\|'z'" $A/printf.c $B/printf.c | head -12
