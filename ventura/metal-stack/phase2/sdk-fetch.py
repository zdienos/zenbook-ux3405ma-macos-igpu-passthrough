#!/usr/bin/env python3
# sdk-fetch.py -- finds the Command Line Tools "macOS SDK" component packages in Apple's public software-update catalog
# (the same catalog softwareupdate reads; the 13 catalog only offers CLT 14.3) and prints / downloads the newest one for
# the requested Xcode major (default 16 = macOS 15 SDK). Nothing is installed: the pkg is only expanded by the caller,
# to read Metal.framework headers.
#   sdk-fetch.py list            sdk-fetch.py get <url> <out>
import plistlib, sys, urllib.request, re
CAT = "https://swscan.apple.com/content/catalogs/others/index-15-14-13-12-10.16-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog"
def get(u): return urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": "Software%20Update"}), timeout=120)
if sys.argv[1] == "list":
    cat = plistlib.loads(get(CAT).read())
    rows = []
    for pid, p in cat["Products"].items():
        for pk in p.get("Packages", []):
            u = pk.get("URL", "")
            if "CLTools" in u or "CommandLineTools" in u:
                rows.append((str(p.get("PostDate")), pid, pk.get("Size", 0) // 1000000, u))
    for r in sorted(rows): print(*r)
else:
    with get(sys.argv[2]) as r, open(sys.argv[3], "wb") as f:
        while True:
            b = r.read(1 << 20)
            if not b: break
            f.write(b)
    print("saved", sys.argv[3])
