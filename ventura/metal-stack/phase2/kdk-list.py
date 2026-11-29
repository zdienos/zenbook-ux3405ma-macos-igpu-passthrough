#!/usr/bin/env python3
# kdk-list.py -- lists KDK releases of dortania/KdkSupportPkg that match the given substrings (build or version).
import json, sys, urllib.request
want = sys.argv[1:]
out = []
for page in range(1, 6):
    u = "https://api.github.com/repos/dortania/KdkSupportPkg/releases?per_page=100&page=%d" % page
    try:
        d = json.load(urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": "curl/8"})))
    except Exception as e:
        print("page", page, "error", e); break
    if not d: break
    for r in d:
        n = (r.get("name") or "") + " " + r["tag_name"]
        if any(w in n for w in want):
            for a in r["assets"]:
                print(r["tag_name"], "|", r.get("name"), "|", a["name"], a["size"] // 1000000, "MB", a["browser_download_url"])
        out.append(n)
print("releases seen:", len(out))
