#!/bin/bash
# kfunc-other.sh -- function-level comparison 15.8.1 vs 13.7.7 for the other Apple kexts our kexts subclass or call:
# AppleGraphicsDeviceControl, IOGraphicsFamily, IONDRVSupport (kfunc.py cmp). Read-only.
P=/opt/local/bin/python3.14; H="$(cd "$(dirname "$0")" && pwd)"; K=$HOME/kabi
for spec in "agdc AppleGraphicsControl.kext/Contents/PlugIns/AppleGraphicsDeviceControl.kext/Contents/MacOS/AppleGraphicsDeviceControl" \
            "iogfx IOGraphicsFamily.kext/IOGraphicsFamily" "ndrv IONDRVSupport.kext/Contents/MacOS/IONDRVSupport"; do
  set -- $spec
  for b in 24H32 22H722; do $P "$H/kfunc.py" dump "$HOME/kdk/$b/System/Library/Extensions/$2" "$K/$b-$1.fn.json" > /dev/null; done
  echo "== $1"; $P "$H/kfunc.py" cmp "$K/24H32-$1.fn.json" "$K/22H722-$1.fn.json" | grep -E "^class|TOTAL|^AppleGraphicsDeviceControl |^IOFramebuffer |^IONDRVFramebuffer |^IODisplayParameterHandler |^IOAccelerator |^AGDC"
done
