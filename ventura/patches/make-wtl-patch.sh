#!/bin/bash
# make-wtl-patch.sh -- (re)generates patches/wtl-ventura.patch in the guest from the pinned WTLIntelGfx checkout:
#   1. build/build_plugin.sh: -mmacosx-version-min=15.0 becomes ${XEGFX_MINOS:-15.0}
#   2. plugin/nvmtl_sdk_compat.h (new): declarations of the macOS 14/15 Metal names the macOS 13 SDK lacks
#   3. plugin/NVMTLDevice.m: imports it right after <Metal/Metal.h>
#   4. plugin/NVMTLLibraryLoad.m: two MTLMeshRenderPipelineDescriptor properties that only exist from macOS 14 are read
#      only when the descriptor has them (unrecognized selector on 13 otherwise)
# Leaves the checkout at the pinned commit.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; W=$HOME/src/WTLIntelGfx
cd "$W"; git reset -q --hard HEAD; git clean -qfdx
perl -pi -e 's/-mmacosx-version-min=15\.0/-mmacosx-version-min=\${XEGFX_MINOS:-15.0}/' build/build_plugin.sh
cp "$HERE/nvmtl_sdk_compat.h" plugin/nvmtl_sdk_compat.h
perl -pi -e 's{^#import <Metal/Metal.h>\n}{#import <Metal/Metal.h>\n#import "nvmtl_sdk_compat.h"   // VENTURA: macOS 14/15 Metal names for older SDKs\n}' plugin/NVMTLDevice.m
perl -pi -e 's{^    d\.fragmentLinkedFunctions = md\.fragmentLinkedFunctions;\n}{    // VENTURA: both properties exist on MTLMeshRenderPipelineDescriptor only from macOS 14\n    if ([md respondsToSelector:\@selector(fragmentLinkedFunctions)]) d.fragmentLinkedFunctions = md.fragmentLinkedFunctions;\n}; s{^    d\.supportIndirectCommandBuffers = md\.supportIndirectCommandBuffers;\n}{    if ([md respondsToSelector:\@selector(supportIndirectCommandBuffers)]) d.supportIndirectCommandBuffers = md.supportIndirectCommandBuffers;\n}' plugin/NVMTLLibraryLoad.m
git add -N plugin/nvmtl_sdk_compat.h
[ "$(git diff --stat | grep -c '|')" = 4 ] || { echo "expected 4 changed files"; git diff --stat; exit 1; }
{ echo "VENTURA: WTLIntelGfx v0.0.48 changes to build the Metal plugin for macOS 13 with the macOS 13 SDK:"
  echo "build_plugin.sh takes the deployment target from XEGFX_MINOS (default 15.0 as before); nvmtl_sdk_compat.h"
  echo "declares the macOS 14/15 Metal names the 13 SDK lacks (declarations only); two mesh-descriptor properties"
  echo "that exist only from macOS 14 are read only when present. Apply with git apply in the WTLIntelGfx checkout."
  git diff; } > "$HERE/wtl-ventura.patch"
git reset -q --hard HEAD; git clean -qfdx
wc -l "$HERE/wtl-ventura.patch"
