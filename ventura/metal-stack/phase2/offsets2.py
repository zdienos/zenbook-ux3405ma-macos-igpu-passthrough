#!/usr/bin/env python3
"""offsets2.py -- the two raw-offset groups kfunc.py off cannot name a class for:
  (a) the IOAccelConfig block NVAccel::populateAccelConfig() fills at +0x00..+0x64: who calls that virtual in Apple's
      family and does the caller treat the block the same way in 15.8.1 and 13.7.7
  (b) the object at IOAccelResource2+0xe0 ("cache" in our source: +0x10 = IOSurface, +0x20 = owning context): the
      family methods that follow that pointer, compared between the two builds
Usage: offsets2.py <kabi 24H32-iofam.json> <kabi 22H722-iofam.json> <fn 24H32> <fn 22H722>"""
import json, re, sys, collections
sys.path.insert(0, __import__("os").path.dirname(__file__))
from kfunc import disps, load, cls_of
VA = json.load(open(sys.argv[1]))["classes"]; VB = json.load(open(sys.argv[2]))["classes"]
A = load(sys.argv[3]); B = load(sys.argv[4])
def slot(V, cls, needle):
    for i, s in enumerate(V[cls]["vtable"]):
        if needle in s: return i, s
    return None, None
print("(a) populateAccelConfig")
# the slot is taken from OUR kext's vtable (where the override is named), the Apple name at that index is printed
OUR = json.load(open(__import__("os").path.expanduser("~/kabi/our-accel13.json")))["classes"]
ia, _ = slot(OUR, "NMXAccel", "populateAccelConfig"); ib = ia
sa = VA["IOGraphicsAccelerator2"]["vtable"][ia]; sb = VB["IOGraphicsAccelerator2"]["vtable"][ib]
print("    vtable slot: 15.8.1 %s (%s)   13.7.7 %s (%s)" % (ia, sa, ib, sb))
for name, F, i in (("15.8.1", A, ia), ("13.7.7", B, ib)):
    pat = re.compile(r"call\w* \*0x%x\(%%r" % (8 * i))
    callers = [f for f, ins in F.items() if cls_of(f) in ("IOGraphicsAccelerator2", "IOAccelDevice2", "IOAccelSharedUserClient2") and any(pat.search(x) for x in ins)]
    print("    %s callers through slot +0x%x: %s" % (name, 8 * i, ", ".join(callers) or "none found"))
    for f in callers:
        other = B if F is A else A
        st = "identical in the other build" if other.get(f) == F[f] else ("same member offsets" if f in other and disps(other[f]) == disps(F[f]) else "DIFFERENT / absent in the other build")
        # how big is the block: a bzero/memset size or lea of a stack block right before the call
        sizes = [x for x in F[f] if re.search(r"movl \$0x[0-9a-f]+, %e(dx|si)", x)][:6]
        print("       %s: %d instructions, %s; immediates near: %s" % (f, len(F[f]), st, "; ".join(sizes)))
print("(b) methods of IOAccelResource2 / IOAccelSurface* that load +0xe0 and then touch +0x10 / +0x20")
tot = same = 0; diff = []
for f in sorted(set(A) & set(B)):
    if cls_of(f) != "IOAccelResource2": continue
    da, db = disps(A[f]), disps(B[f])
    if not da[0xe0]: continue
    tot += 1
    if da == db: same += 1
    else: diff.append((f, sorted((k, da[k], db[k]) for k in set(da) | set(db) if da[k] != db[k])))
print("    %d methods touch +0xe0 in 15.8.1; %d of them have exactly the same set of member offsets in 13.7.7" % (tot, same))
for f, d in diff[:12]: print("       differs: %s  offsets(count A,B): %s" % (f, ", ".join("+0x%x(%d,%d)" % (k if k >= 0 else k & 0xffffffff, a, b) for k, a, b in d[:8])))
