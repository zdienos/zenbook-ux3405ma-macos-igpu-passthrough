#!/usr/bin/env python3
# cache-obj.py -- names the object XeGfxAccel calls "cache" (IOAccelResource2+0xe0, then +0x10 / +0x20): prints, for both
# builds, the short IOAccelResource2 methods that load +0xe0 and immediately dereference it.
import sys, re
sys.path.insert(0, __import__("os").path.dirname(__file__))
from kfunc import load, cls_of
for name, f in (("15.8.1", sys.argv[1]), ("13.7.7", sys.argv[2])):
    F = load(f); print("==", name)
    for s, ins in sorted(F.items()):
        if cls_of(s) != "IOAccelResource2": continue
        for i, x in enumerate(ins):
            m = re.match(r"movq 0xe0\(%(\w+)\), %(\w+)", x)
            if not m: continue
            reg = m.group(2)
            for y in ins[i + 1:i + 6]:
                mm = re.search(r"0x(10|20)\(%" + reg + r"\)", y)
                if mm: print("   %-70s %s ; %s" % (s[:70], x, y)); break
