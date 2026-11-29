#!/usr/bin/env python3
"""patch-import.py <XeGfx binary> -- renames ONE undefined symbol in the Mach-O string table, in place, same length:
     __ZN18IOMemoryDescriptor19createMappingInTaskEP4taskyjyy   (kernel, com.apple.kpi.iokit)
  -> __ZN18XgCompat13MemDescr19createMappingInTaskEP4taskyjyy   (XgCompat13.kext 1.1.0: calls the kernel's method, then
                                                                 enters every page of a multi-segment kernel mapping)
Nothing else in the file changes (no code, no offsets): every call XeGfx makes to createMappingInTask simply binds to
the wrapper when the kernel collection is linked. Refuses unless the old name occurs exactly once and the new one
never. Prints the sha256 before/after and the number of differing bytes."""
import sys, hashlib, struct
OLD = b"__ZN18IOMemoryDescriptor19createMappingInTaskEP4taskyjyy\0"
NEW = b"__ZN18XgCompat13MemDescr19createMappingInTaskEP4taskyjyy\0"
assert len(OLD) == len(NEW)
p = sys.argv[1]; d = bytearray(open(p, "rb").read()); h0 = hashlib.sha256(d).hexdigest()
if d.count(NEW): sys.exit("already patched")
if d.count(OLD) != 1: sys.exit("expected the import name exactly once, found %d" % d.count(OLD))
i = d.index(OLD)
# must lie inside the string table (LC_SYMTAB stroff..stroff+strsize)
assert struct.unpack_from("<I", d, 0)[0] == 0xfeedfacf, "thin x86_64 Mach-O expected"
ncmds = struct.unpack_from("<I", d, 16)[0]; q = 32; ok = False
for _ in range(ncmds):
    cmd, size = struct.unpack_from("<II", d, q)
    if cmd == 0x2:
        symoff, nsyms, stroff, strsize = struct.unpack_from("<IIII", d, q + 8); ok = stroff <= i < stroff + strsize
    q += size
if not ok: sys.exit("the name is not inside the symbol string table")
d[i:i + len(OLD)] = NEW
open(p, "wb").write(d)
print("patched %s at file offset 0x%x: %d bytes differ; sha256 %s -> %s" % (p, i, sum(a != b for a, b in zip(OLD, NEW)), h0[:16], hashlib.sha256(d).hexdigest()[:16]))
