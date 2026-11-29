#!/usr/bin/env python3
"""kfunc.py -- function-level comparison of two builds of the same Apple kext (KDK binaries with symbols), used as the
evidence for raw member offsets that XeGfxAccel reads out of Apple objects (no headers, no DWARF for IOAcceleratorFamily2).

  kfunc.py dump <macho> <out.json>
  kfunc.py cmp  <a.json> <b.json>                       per class: functions identical / same field offsets / different
  kfunc.py off  <a.json> <b.json> <Class> <hexoff> ...  for one member offset of one class: which methods of that class
                                                       (and its subclasses given as Class+Sub1+Sub2) touch it in A, and
                                                       whether the same methods touch it in B

A function is "identical" when its instructions are the same after removing what legitimately moves between builds
(addresses, rip-relative displacements, call targets without a name). It has the "same offsets" when the multiset of
register-relative displacements (0xNN(%reg), not %rsp/%rbp/%rip) is equal: same members touched the same number of times,
whatever the register allocation."""
import json, re, subprocess, sys, collections

def dump(path, out):
    txt = subprocess.run(["otool", "-arch", "x86_64", "-tV", path], capture_output=True, text=True, errors="replace").stdout
    funcs, cur, start = {}, None, 0
    for line in txt.split("\n"):
        if line.endswith(":") and not line.startswith("0") and "\t" not in line:
            cur = line[:-1]; funcs[cur] = []; start = None; continue
        if cur is None: continue
        p = line.split("\t")
        if len(p) < 2 or not re.match(r"^[0-9a-f]{16}$", p[0]): continue
        addr = int(p[0], 16)
        if start is None: start = addr
        mn = p[1]; ops = p[2] if len(p) > 2 else ""
        cm = ""
        if "##" in ops: ops, cm = ops.split("##", 1)
        ops = ops.strip(); cm = cm.strip()
        if mn.startswith("j") or mn.startswith("call"):
            m = re.match(r"^0x([0-9a-f]+)$", ops)
            if m:
                t = int(m.group(1), 16)
                ops = ("L%+d" % (t - start)) if mn.startswith("j") and 0 <= t - start < 0x4000 else "T"
            elif ops.startswith('"'): ops = "STUB"
        if "(%rip)" in ops:
            lit = re.search(r'literal pool for: (".*")', cm)
            ops = re.sub(r"-?0x[0-9a-f]+\(%rip\)", (lit.group(1) if lit else "RIP") + "(%rip)", ops)
        funcs[cur].append(mn + " " + ops)
    json.dump(funcs, open(out, "w"))
    print("%s: %d functions" % (path, len(funcs)))

def cls_of(sym):
    m = re.match(r"^__ZNK?(\d+)", sym)
    if not m: return None
    n = int(m.group(1)); return sym[len(m.group(0)):][:n]

DISP = re.compile(r"(?<![\w$])(-?0x[0-9a-f]+)\(%(?!rsp|rbp|rip)(\w+)(?:,[^)]*)?\)")
def disps(ins):
    c = collections.Counter()
    for i in ins:
        for m in DISP.finditer(i): c[int(m.group(1), 16)] += 1
    return c

def norm(sym):
    for e in ("9eLockType", "24eIOAccelSurfaceShapeBits", "7eDoSwap", "17IOAccelStereoMode"): sym = sym.replace(e, "j")
    return sym

def load(f):
    return {norm(k): v for k, v in json.load(open(f)).items()}

def main():
    a = sys.argv
    if a[1] == "dump": dump(a[2], a[3]); return
    A, B = load(a[2]), load(a[3])
    if a[1] == "cmp":
        st = collections.defaultdict(lambda: [0, 0, 0, 0, 0])
        for s in set(A) | set(B):
            c = cls_of(s) or "(C functions)"
            if s not in A: st[c][4] += 1
            elif s not in B: st[c][3] += 1
            elif A[s] == B[s]: st[c][0] += 1
            elif disps(A[s]) == disps(B[s]): st[c][1] += 1
            else: st[c][2] += 1
        print("%-34s %9s %12s %9s %8s %8s" % ("class", "identical", "same offsets", "different", "only A", "only B"))
        tot = [0] * 5
        for c in sorted(st):
            print("%-34s %9d %12d %9d %8d %8d" % (c, *st[c]))
            for i in range(5): tot[i] += st[c][i]
        print("%-34s %9d %12d %9d %8d %8d" % ("TOTAL", *tot))
    elif a[1] == "off":
        classes = a[4].split("+"); verdicts = []
        for h in a[5:]:
            off = int(h, 16); useA = useB = both = ident = sameoff = 0; lost = []; gained = []
            for s in sorted(set(A) | set(B)):
                if cls_of(s) not in classes: continue
                ua = s in A and disps(A[s])[off]; ub = s in B and disps(B[s])[off]
                useA += bool(ua); useB += bool(ub)
                if ua and ub:
                    both += 1
                    if A[s] == B[s]: ident += 1
                    elif ua == ub: sameoff += 1
                elif ua and s in B: lost.append(s)
                elif ub and s in A: gained.append(s)
            v = "CONFIRMED" if both and not lost and not gained and ident + sameoff == both else ("LIKELY" if both and len(lost) + len(gained) <= max(1, both // 5) else ("NO EVIDENCE" if not useA else "CHANGED?"))
            print("%-28s +0x%-4x methods touching it: A %3d  B %3d  both %3d (identical code %3d, same count %3d)  lost-in-B %d gained-in-B %d  -> %s" % (classes[0], off, useA, useB, both, ident, sameoff, len(lost), len(gained), v))
            for s in (lost + gained)[:4]: print("      %s %s" % ("lost  " if s in lost else "gained", s))

if __name__ == "__main__":
    main()
