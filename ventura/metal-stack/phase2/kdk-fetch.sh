#!/bin/bash
# kdk-fetch.sh -- downloads two Apple Kernel Debug Kits from dortania/KdkSupportPkg and unpacks them WITHOUT installing
# (pkgutil --expand-full into ~/kdk/<build>): 13.7.7 22H722 (no KDK exists for 13.7.8 22H730; nearest) and 15.8.1 24H32
# (the Sequoia build samwu's/upstream's numbers are from).
set -u
D=$HOME/kdk; mkdir -p "$D"; cd "$D"
for spec in "22H722 Kernel_Debug_Kit_13.7.7_build_22H722.dmg" "24H32 Kernel_Debug_Kit_15.8.1_build_24H32.dmg"; do
  set -- $spec; b=$1; f=$2
  if [ -d "$D/$b/System/Library/Extensions" ]; then echo "$b already unpacked"; continue; fi
  rm -rf "$D/$b"
  [ -f "$f" ] || curl -fL --retry 3 -o "$f.part" "https://github.com/dortania/KdkSupportPkg/releases/download/$b/$f" && mv "$f.part" "$f" 2>/dev/null
  curl -fsL "https://github.com/dortania/KdkSupportPkg/releases/download/$b/SHA256SUM" -o "$b.sha256"
  want=$(awk '{print $1}' "$b.sha256" | head -1); got=$(shasum -a 256 "$f" | awk '{print $1}')
  [ "$want" = "$got" ] && echo "$b sha256 matches the release's SHA256SUM ($got)" || { echo "$b SHA256 MISMATCH: want $want got $got"; exit 1; }
  mnt=$(hdiutil attach -nobrowse -readonly "$f" | awk -F'\t' '/\/Volumes\//{print $NF}' | tail -1)
  echo "mounted: $mnt"; ls "$mnt"
  pkg=$(ls "$mnt"/*.pkg | head -1)
  pkgutil --check-signature "$pkg" | head -6
  rm -rf "$D/$b.exp"; pkgutil --expand-full "$pkg" "$D/$b.exp"
  hdiutil detach "$mnt" >/dev/null
  # the KDK pkg has two components (KDK and KDK.SDK): take the payload that holds System/Library/Extensions
  p=$(find "$D/$b.exp" -type d -path '*Payload/System/Library/Extensions' | head -1)
  [ -n "$p" ] || { echo "no Extensions payload in $b"; exit 1; }
  mkdir -p "$D/$b"; mv "${p%/System/Library/Extensions}"/* "$D/$b/"; rm -rf "$D/$b.exp" "$f"
  ls "$D/$b" "$D/$b/System/Library" | head; du -sh "$D/$b"
done
echo KDK-DONE
