#!/bin/bash
# xnu-evidence.sh -- the XNU source lines (xnu-8796.141.3 = macOS 13.7.x) behind the stage-4 panic analysis, and the same
# places in xnu-11417 (macOS 15) for comparison. Needs phase4/xnu-fetch.sh first. Read-only.
cd "$HOME/xnu-src" || exit 1; A=xnu-8796.141.3; B=xnu-11417.140.69
echo "== 1. what 'PL: n, VF: m' in the panic line means (trap.c, panic_trap)"
grep -n 'PL: %d, VF: %d\|"Fault CR2' -B2 -A8 $A/trap.c | grep -n 'PL:\|VF\|fault_result\|pl,' | cut -c1-170
echo "== 2. vm_fault refuses to run with preemption disabled (vm_fault.c)"
for t in $A $B; do echo "-- $t"; grep -n 'get_preemption_level() != 0' -B4 -A6 $t/vm_fault.c | grep -v '^--$' | head -24 | cut -c1-150; done
echo "== 3. IOKit pre-faults ONE page per physical segment of a kernel mapping (IOMemoryDescriptor.cpp populateDevicePager); identical in both"
f() { awk '/^IOMemoryDescriptor::populateDevicePager\(/,/^}/' "$1/IOMemoryDescriptor.cpp"; }
diff <(f $A) <(f $B) > /dev/null && echo "populateDevicePager: identical in $A and $B"
f $A | grep -n 'vm_fault\|trunc_page_64(address)\|address += segLen\|chunk = ' | cut -c1-150
echo "== 4. a descriptor with ONE range gets a contiguous device pager; with several ranges it does not"
grep -n 'pagerContig = ' $A/IOMemoryDescriptor.cpp $B/IOMemoryDescriptor.cpp | cut -c1-150
echo "== 5. getPhysicalSegment merges adjacent ranges into one segment (so adjacent pages are ONE segment for step 3)"
awk '/^IOGeneralMemoryDescriptor::getPhysicalSegment\(/,/^}/' $A/IOMemoryDescriptor.cpp | grep -n 'contig\|Contig\|length +=\|address + length' | head -12 | cut -c1-150
echo "== 6. phys_contiguous objects: how much one fault maps (vm_fault.c)"
grep -n 'phys_contiguous' $A/vm_fault.c | head -20 | cut -c1-150
echo "== 7. kernel printf length modifiers (printf.c __doprnt): 13 vs 15"
for t in $A $B; do echo "-- $t: $(grep -c "case 'j'" $t/printf.c) x case 'j', $(grep -c "case 'z'" $t/printf.c) x case 'z', $(grep -c "case 't'" $t/printf.c) x case 't'"; done
