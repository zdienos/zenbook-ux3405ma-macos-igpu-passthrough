#!/bin/bash
# make-wtl-kext-patch.sh -- (re)generates patches/wtl-ventura-kext.patch in the guest and leaves it APPLIED in
# ~/src/WTLIntelGfx (other local changes there, i.e. wtl-ventura.patch, are kept).
# What: kexts/XeGfxAccel/accel/iofam/iofam_types.h typedefs eLockType, eIOAccelSurfaceShapeBits, eDoSwap and
# IOAccelStereoMode to unsigned int (the names IOAcceleratorFamily2 exports on macOS 15). macOS 13.7.8's
# IOAcceleratorFamily2 475.40.6 exports the seven methods that take them with ENUM-typed names (measured with
# tests/iofam-names-probe.sh), so for the 13 build (-DNM_IOFAM_ENUM_PARAMS) they become real enums.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; W=$HOME/src/WTLIntelGfx; F=kexts/XeGfxAccel/accel/iofam/iofam_types.h
cd "$W"; git checkout -q -- "$F"
perl -0pi -e 's{typedef unsigned int IOAccelStereoMode;\ntypedef unsigned int eDoSwap;\ntypedef unsigned int eIOAccelSurfaceShapeBits;\ntypedef unsigned int eLockType;\n}{#ifdef NM_IOFAM_ENUM_PARAMS\n// VENTURA: IOAcceleratorFamily2 475.40.6 (macOS 13.7.8) exports set_shape, set_shape_backing_length_ext,\n// surface_lock_options, surface_unlock_options, processSwap and both setStereo with these as enum types\n// (..E9eLockTypej.. and so on), not as unsigned int as on macOS 15. Only the mangled name changes: same size.\nenum IOAccelStereoMode : unsigned int { kNMStereoMode0 = 0 };\nenum eDoSwap : unsigned int { kNMDoSwap0 = 0 };\nenum eIOAccelSurfaceShapeBits : unsigned int { kNMShapeBits0 = 0 };\nenum eLockType : unsigned int { kNMLockType0 = 0 };\n#else\ntypedef unsigned int IOAccelStereoMode;\ntypedef unsigned int eDoSwap;\ntypedef unsigned int eIOAccelSurfaceShapeBits;\ntypedef unsigned int eLockType;\n#endif\n} or die "typedef block not found"' "$F"
{ echo "VENTURA: XeGfxAccel for macOS 13: with -DNM_IOFAM_ENUM_PARAMS the four IOAcceleratorFamily2 parameter types are"
  echo "real enums, because macOS 13.7.8 exports the seven methods taking them under enum-typed names (on macOS 15"
  echo "they are unsigned int). Without the define nothing changes. git apply in the WTLIntelGfx checkout."
  git diff -- "$F"; } > "$HERE/wtl-ventura-kext.patch"
wc -l "$HERE/wtl-ventura-kext.patch"
