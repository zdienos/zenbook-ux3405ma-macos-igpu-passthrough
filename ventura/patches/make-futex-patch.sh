#!/bin/bash
# make-futex-patch.sh -- (re)generates patches/mesa-futex-ulock.patch in the guest: applies upstream mesa-macos.patch +
# mesa-xegfx.patch to the pinned Mesa, replaces the __APPLE__ block of src/util/futex.c with
# patches/futex-apple-block.c, and writes the diff. Leaves the Mesa tree at the pinned commit.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; M=$HOME/src/xe-userland/mesa; P=$HOME/src/WTLIntelGfx/userland/patches
cd "$M"; git reset -q --hard HEAD; git clean -qfdx
git apply "$P/mesa-macos.patch"; git apply "$P/mesa-xegfx.patch"; git add -A
BLOCK="$HERE/futex-apple-block.c" perl -0pi -e 'open(F,"<",$ENV{BLOCK}) or die; local $/; my $b=<F>; s/#elif defined\(__APPLE__\)\n.*?(?=#elif defined\(_WIN32\) && !defined\(WINDOWS_NO_FUTEX\))/$b/s or die "block not found"' src/util/futex.c
{ echo "VENTURA: futex fallback below macOS 14.4. mesa-macos.patch implements futex_wait/futex_wake with"
  echo "os_sync_wait_on_address/os_sync_wake_by_address_*, which exist only from macOS 14.4 (header missing from the"
  echo "macOS 13 SDK; weak-linked NULL calls on older systems). With a deployment target below 14.4 this uses"
  echo "__ulock_wait/__ulock_wake (UL_COMPARE_AND_WAIT) instead; at 14.4 and above the code is unchanged."
  echo "Apply after mesa-macos.patch and mesa-xegfx.patch (git apply)."
  git diff -- src/util/futex.c; } > "$HERE/mesa-futex-ulock.patch"
git reset -q --hard HEAD; git clean -qfdx
wc -l "$HERE/mesa-futex-ulock.patch"
