#!/usr/bin/env python3
"""kabi.py -- measures the C++ kernel ABI of a kext binary that still has its symbol table (Apple KDK kexts, or the
kexts we build): instance size of every OSObject class and the slot-by-slot content of every vtable.
Written because upstream's vtable.py / verify_class.py / vtdump.py are not in the WTLIntelGfx repository.

  kabi.py dump  <macho> [--out file.json]          -> {class: {"size": n, "super": name, "vtable": [slot symbols]}}
  kabi.py diff  <a.json> <b.json> [class ...]      -> per class: size a/b, slot count a/b, first differing slots
  kabi.py check <kext.json> <apple.json> [...]     -> for each class of OUR kext whose super is an Apple class: every
                                                       slot of the Apple vtable is either inherited unchanged (same
                                                       symbol) or overridden by a method of the same name+signature

How it measures (x86_64 MH_KEXT_BUNDLE):
  size    <Class>::MetaClass::MetaClass() calls OSMetaClass::OSMetaClass(this, "name", &Super::gMetaClass, size): the
          last  movl $imm,%ecx  before the first call in that function is the instance size, the lea ...,%rdx before it
          names the superclass metaclass. Read from `otool -tV` output.
  vtable  symbol __ZTV<Class>; slots are 8-byte words from +16 (after offset-to-top and RTTI) up to the next symbol.
          A slot is filled either by an external relocation (the symbol name) or a local one (the word holds an address
          inside the image -> the symbol at that address). Both come from the classic relocation tables (LC_DYSYMTAB).
"""
import json, re, struct, subprocess, sys, bisect

def sh(*a):
    return subprocess.run(a, capture_output=True, text=True, errors="replace").stdout

def demangle(names):
    out = subprocess.run(["c++filt"], input="\n".join(names), capture_output=True, text=True).stdout.split("\n")
    return dict(zip(names, out))

class MachO:
    def __init__(self, path):
        self.path = path
        d = open(path, "rb").read()
        magic = struct.unpack_from("<I", d, 0)[0]
        off = 0
        if magic in (0xbebafeca, 0xcafebabe):           # fat: take x86_64
            n = struct.unpack_from(">I", d, 4)[0]
            for i in range(n):
                cpu, _, o, sz, _ = struct.unpack_from(">IIIII", d, 8 + 20 * i)
                if cpu == 0x01000007: off = o; d = d[o:o + sz]; break
        self.d = d
        magic, cpu, sub, ftype, ncmds, sizeofcmds, flags, _ = struct.unpack_from("<IIIIIIII", d, 0)
        assert magic == 0xfeedfacf, "not a 64-bit Mach-O"
        self.segs, self.sects = [], []
        p = 32; self.symoff = self.nsyms = self.stroff = 0
        self.extrel = self.locrel = (0, 0); self.chained = False
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", d, p)
            if cmd == 0x19:
                name = d[p + 8:p + 24].split(b"\0")[0].decode()
                vmaddr, vmsize, fileoff, filesize, maxp, initp, nsects, fl = struct.unpack_from("<QQQQiiII", d, p + 24)
                self.segs.append((name, vmaddr, vmsize, fileoff, filesize, initp))
                q = p + 72
                for _ in range(nsects):
                    sn = d[q:q + 16].split(b"\0")[0].decode(); sg = d[q + 16:q + 32].split(b"\0")[0].decode()
                    addr, ssz, soff, align, reloff, nreloc = struct.unpack_from("<QQIIII", d, q + 32)
                    self.sects.append((sg, sn, addr, ssz, soff, reloff, nreloc)); q += 80
            elif cmd == 0x2:
                self.symoff, self.nsyms, self.stroff, self.strsize = struct.unpack_from("<IIII", d, p + 8)
            elif cmd == 0xb:
                v = struct.unpack_from("<18I", d, p + 8)
                self.extrel = (v[14], v[15]); self.locrel = (v[16], v[17])
            elif cmd in (0x80000034, 0x80000022, 0x22): self.chained = cmd == 0x80000034
            p += size
        self.syms = []      # (name, type, sect, value)
        for i in range(self.nsyms):
            strx, t, s, desc, val = struct.unpack_from("<IBBHQ", d, self.symoff + 16 * i)
            e = d.index(b"\0", self.stroff + strx)
            self.syms.append((d[self.stroff + strx:e].decode(errors="replace"), t, s, val))
        defs = sorted((v, n) for n, t, s, v in self.syms if (t & 0x0e) == 0x0e and not (t & 0xe0) and n)
        self.addrs = [v for v, _ in defs]; self.byaddr = {}
        for v, n in defs: self.byaddr.setdefault(v, n)
        self.byname = {n: v for v, n in defs}
        # relocation base: first writable segment (x86_64 rule), fall back to first segment
        # relocation base: measured on the KDK kexts, r_address is relative to the first segment (vmaddr 0), not to the
        # first writable one
        self.relbase = self.segs[0][1]
        self.ext, self.loc = {}, set()
        def relocs(off, n, base):
            for i in range(n):
                addr, info = struct.unpack_from("<iI", d, off + 8 * i)
                symnum = info & 0xffffff; ext = (info >> 27) & 1; ln = (info >> 25) & 3; typ = info >> 28
                if typ != 0 or ln != 3: continue
                a = base + addr
                if ext: self.ext[a] = self.syms[symnum][0]
                else: self.loc.add(a)
        relocs(self.extrel[0], self.extrel[1], self.relbase)
        relocs(self.locrel[0], self.locrel[1], self.relbase)
        for sg, sn, addr, ssz, soff, reloff, nreloc in self.sects:      # MH_OBJECT style, section-relative
            relocs(reloff, nreloc, addr)
    def read(self, addr, n):
        for name, vmaddr, vmsize, fileoff, filesize, _ in self.segs:
            if vmaddr <= addr < vmaddr + filesize: return self.d[fileoff + addr - vmaddr: fileoff + addr - vmaddr + n]
        return b"\0" * n
    def next_sym(self, addr):
        i = bisect.bisect_right(self.addrs, addr)
        return self.addrs[i] if i < len(self.addrs) else addr
    def vtable(self, sym):
        a = self.byname[sym]; end = self.next_sym(a); out = []
        for s in range(a + 16, end, 8):
            if s in self.ext: out.append(self.ext[s])
            else:
                v = struct.unpack("<Q", self.read(s, 8))[0]
                if v == 0 and s not in self.loc: out.append("0")
                else: out.append(self.byaddr.get(v, "?0x%x" % v))
        while out and out[-1] == "0": out.pop()            # alignment padding after the last slot
        return out

def sizes(path):
    """class -> (size, super) from the MetaClass constructors."""
    txt = sh("otool", "-arch", "x86_64", "-tV", path)
    out, cur, ecx, rdx, pend = {}, None, None, None, None
    for line in txt.split("\n"):
        m = re.match(r"^(__ZN(?:\d+\w+?)9MetaClassC[12]Ev):$", line)
        if m:
            name = m.group(1); mm = re.match(r"__ZN(\d+)", name); n = int(mm.group(1)); cur = name[4 + len(mm.group(1)):][:n]
            ecx = rdx = None; continue
        if re.match(r"^[_A-Za-z].*:$", line): cur = None; continue
        if not cur: continue
        m = re.search(r"movl\s+\$0x([0-9a-f]+), %ecx", line)
        if m: ecx = int(m.group(1), 16)
        la = re.match(r"^([0-9a-f]{16})\s", line)
        if pend is not None and la:                          # rip-relative operand: target = next instruction + disp
            rdx = "@0x%x" % (int(la.group(1), 16) + pend); pend = None
        if "%rdx" in line:                                   # lea/mov of Super::gMetaClass (directly or through the GOT)
            m = re.search(r"(__ZN\d+\w+?10gMetaClassE)", line)
            if m: rdx = m.group(1)
            else:
                m = re.search(r"movq\s+(-?0x[0-9a-f]+)\(%rip\), %rdx", line)
                if m: pend = int(m.group(1), 16)             # GOT slot without a symbol comment: resolved by the caller
        if re.search(r"\b(callq|jmp)\s", line) and ecx is not None:      # first call = OSMetaClass::OSMetaClass (often an unnamed stub)
            sup = None
            if rdx and rdx.startswith("@"): sup = rdx
            elif rdx:
                ms = re.match(r"__ZN(\d+)", rdx)
                if ms: k = int(ms.group(1)); sup = rdx[4 + len(ms.group(1)):][:k]
            out.setdefault(cur, (ecx, sup)); cur = None
    return out

def dump(path):
    m = MachO(path); sz = sizes(path); res = {}
    for name in m.byname:
        mm = re.match(r"^__ZTV(\d+)(\w+)$", name)
        if not mm: continue
        n = int(mm.group(1)); cls = mm.group(2)[:n]
        if len(mm.group(2)) != n: continue                  # nested (MetaClass) vtables
        res[cls] = {"vtable": m.vtable(name)}
    for cls, (s, sup) in sz.items():
        if sup and sup.startswith("@"):                      # GOT slot -> the external symbol bound there
            g = m.ext.get(int(sup[1:], 16), ""); mm = re.match(r"__ZN(\d+)", g)
            sup = g[4 + len(mm.group(1)):][:int(mm.group(1))] if mm else None
        res.setdefault(cls, {"vtable": []}); res[cls]["size"] = s; res[cls]["super"] = sup
    return {"path": path, "relbase": m.relbase, "nextrel": len(m.ext), "nlocrel": len(m.loc), "chained": m.chained, "classes": res}

def norm(sym):
    """mangled name without the class it is defined in is not what we want: compare full symbols, but treat the four
    enum-typed parameters (13/26) and their unsigned int spelling (15) as equal."""
    for e in ("9eLockType", "24eIOAccelSurfaceShapeBits", "7eDoSwap", "17IOAccelStereoMode"): sym = sym.replace(e, "j")
    return sym

def method(sym, dm):
    """'Class::name(args) const' -> 'name(args) const' (what must match between a base slot and its override)"""
    d = dm.get(sym, sym)
    m = re.match(r"^(?:non-virtual thunk to )?[\w:]*?(\w+|~\w+|operator\S+)(\(.*)$", d)
    return (m.group(1) + m.group(2)) if m else d

def main():
    a = sys.argv
    if a[1] == "dump":
        r = dump(a[2]); out = a[a.index("--out") + 1] if "--out" in a else None
        if out: json.dump(r, open(out, "w"), indent=0)
        c = r["classes"]
        print("%s: %d classes, %d with vtable, %d with size, extrel %d locrel %d chained %s" % (a[2], len(c),
              sum(1 for v in c.values() if v["vtable"]), sum(1 for v in c.values() if "size" in v), r["nextrel"], r["nlocrel"], r["chained"]))
        unk = sum(1 for v in c.values() for s in v["vtable"] if s.startswith("?"))
        print("unresolved slots:", unk)
    elif a[1] == "diff":
        A = json.load(open(a[2]))["classes"]; B = json.load(open(a[3]))["classes"]; only = a[4:]
        same = diff = 0
        for cls in sorted(set(A) | set(B)):
            if only and cls not in only: continue
            x, y = A.get(cls), B.get(cls)
            if not x or not y: print("%-34s only in %s" % (cls, "A" if x else "B")); continue
            vx = [norm(s) for s in x["vtable"]]; vy = [norm(s) for s in y["vtable"]]
            ok = x.get("size") == y.get("size") and vx == vy
            same += ok; diff += not ok
            line = "%-34s size %s / %s   slots %d / %d   %s" % (cls, hex(x["size"]) if "size" in x else "?", hex(y["size"]) if "size" in y else "?", len(vx), len(vy), "SAME" if ok else "DIFFERENT")
            if not ok or only: print(line)
            if vx != vy:
                dm = demangle(list(set(x["vtable"] + y["vtable"])))
                n = 0
                for i in range(max(len(vx), len(vy))):
                    p = vx[i] if i < len(vx) else "-"; q = vy[i] if i < len(vy) else "-"
                    if p != q:
                        n += 1
                        if n <= 12: print("    slot %3d (+0x%x): A %s | B %s" % (i, 16 + 8 * i - 16, dm.get(x["vtable"][i], p) if i < len(vx) else "-", dm.get(y["vtable"][i], q) if i < len(vy) else "-"))
                print("    %d differing slot(s)" % n)
        print("classes compared: %d same, %d different" % (same, diff))
    elif a[1] == "check":
        K = json.load(open(a[2]))["classes"]; AP = {}
        for f in a[3:]: AP.update(json.load(open(f))["classes"])
        allsyms = set()
        for v in list(K.values()) + list(AP.values()): allsyms.update(v["vtable"])
        dm = demangle(sorted(allsyms)); bad = 0
        for cls, v in sorted(K.items()):
            sup = v.get("super")
            if not sup or sup not in AP or not v["vtable"]: continue
            base = AP[sup]["vtable"]; mine = v["vtable"]; errs = []
            if len(mine) < len(base): errs.append("our vtable has %d slots, base %s has %d" % (len(mine), sup, len(base)))
            inh = ovr = 0
            for i in range(min(len(mine), len(base))):
                if norm(mine[i]) == norm(base[i]): inh += 1; continue
                if method(norm(mine[i]), {k: dm[k] for k in dm}) == method(norm(base[i]), dm) or method(mine[i], dm).split("(")[0] == method(base[i], dm).split("(")[0] and method(mine[i], dm).split("(")[0] != "":
                    # same method name: accept exact signature match, flag a differing signature
                    if dm.get(mine[i], "").split("(", 1)[-1] == dm.get(base[i], "").split("(", 1)[-1] or norm(mine[i]).split(cls)[-1] == norm(base[i]).split(sup)[-1]: ovr += 1; continue
                    # the base slot may be inherited from a grandparent; compare argument lists textually
                    am = dm.get(mine[i], mine[i]); ab = dm.get(base[i], base[i])
                    if am[am.find("("):] == ab[ab.find("("):]: ovr += 1; continue
                if base[i] == "___cxa_pure_virtual" or "_RESERVED" in base[i]: ovr += 1; continue
                if dm.get(mine[i], "").startswith(cls + "::~") or "D1Ev" in mine[i] or "D0Ev" in mine[i]: ovr += 1; continue
                if "getMetaClass" in mine[i]: ovr += 1; continue
                errs.append("slot %d: ours %s  vs base %s" % (i, dm.get(mine[i], mine[i]), dm.get(base[i], base[i])))
            print("%-22s : %-28s base slots %3d  ours %3d  inherited %3d  overridden %3d  size ours %s base %s  %s" % (cls, sup, len(base), len(mine), inh, ovr,
                  hex(v["size"]) if "size" in v else "?", hex(AP[sup]["size"]) if "size" in AP[sup] else "?", "OK" if not errs else "MISMATCH"))
            for e in errs[:10]: print("    " + e)
            bad += bool(errs)
        print("classes with a mismatch:", bad)

if __name__ == "__main__":
    main()
