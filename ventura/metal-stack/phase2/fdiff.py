#!/usr/bin/env python3
"""fdiff.py <fn A.json> <fn B.json> <mangled function> [context-regex]
Unified diff of one function's normalized instructions between the two builds; with a regex, also prints the 10
instructions before each matching instruction in both builds."""
import json, sys, difflib, re
sys.path.insert(0, __import__("os").path.dirname(__file__))
from kfunc import load
A = load(sys.argv[1]); B = load(sys.argv[2]); f = sys.argv[3]
a, b = A.get(f, []), B.get(f, [])
d = [l for l in difflib.unified_diff(a, b, "15.8.1", "13.7.7", n=1, lineterm="")]
print("%s: %d / %d instructions, %d diff lines" % (f, len(a), len(b), len(d)))
for l in d[:int(__import__("os").environ.get("MAXDIFF", "60"))]: print("   " + l)
if len(sys.argv) > 4:
    pat = re.compile(sys.argv[4])
    for name, x in (("15.8.1", a), ("13.7.7", b)):
        for i, ins in enumerate(x):
            if pat.search(ins):
                print("--- %s, before instruction %d" % (name, i))
                for l in x[max(0, i - 10): i + 3]: print("      " + l)
