#!/bin/bash
# sdk-check.sh -- gets the macOS 15 SDK component of Command Line Tools 16.4 from Apple's public software-update CDN,
# expands it into ~/sdk15 (NOT installed, the CLT stays 14.3) and checks every value that patches/nvmtl_sdk_compat.h
# declares from memory against the real Metal headers, by compiling a file of static asserts against that SDK.
set -u
P=/opt/local/bin/python3.14; H="$(cd "$(dirname "$0")" && pwd)"; D=$HOME/sdk15; mkdir -p "$D"
U=https://swcdn.apple.com/content/downloads/52/01/082-41241-A_0747ZN8FHV/dectd075r63pppkkzsb75qk61s0lfee22j/CLTools_macOSNMOS_SDK.pkg
if ! ls -d "$D"/exp/Payload/Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk >/dev/null 2>&1; then
  $P "$H/sdk-fetch.py" get "$U" "$D/sdk.pkg" && pkgutil --check-signature "$D/sdk.pkg" | head -4
  rm -rf "$D/exp"; pkgutil --expand-full "$D/sdk.pkg" "$D/exp" && rm -f "$D/sdk.pkg"
fi
SDK=$(ls -d "$D"/exp/Payload/Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk | sort | tail -1)
echo "SDK: $SDK"; M="$SDK/System/Library/Frameworks/Metal.framework/Headers"
grep -h -n "MTLBindingAccessReadOnly\b.*=\|MTLBindingAccessReadWrite\b.*=\|MTLBindingAccessWriteOnly\b.*=\|MTLDataTypeBFloat[234]\?\b.*=\|MTLAttributeStrideStatic\|MTLBufferLayoutStrideDynamic\|InstanceDescriptorTypeIndirect\(Motion\)\?\b.*=\|MTLShaderValidation\(Default\|Enabled\|Disabled\)\b.*=" "$M"/*.h | cut -c1-200
cat > "$D/check.m" <<'EOF'
#import <Metal/Metal.h>
_Static_assert(MTLBindingAccessReadOnly == 0 && MTLBindingAccessReadWrite == 1 && MTLBindingAccessWriteOnly == 2, "MTLBindingAccess");
_Static_assert((NSUInteger)MTLArgumentAccessReadOnly == MTLBindingAccessReadOnly && (NSUInteger)MTLArgumentAccessReadWrite == MTLBindingAccessReadWrite && (NSUInteger)MTLArgumentAccessWriteOnly == MTLBindingAccessWriteOnly, "argument = binding access");
_Static_assert(sizeof(MTLBindingAccess) == sizeof(MTLArgumentAccess), "access size");
_Static_assert(MTLDataTypeBFloat == 121 && MTLDataTypeBFloat2 == 122 && MTLDataTypeBFloat3 == 123 && MTLDataTypeBFloat4 == 124, "BFloat");
_Static_assert(MTLAccelerationStructureInstanceDescriptorTypeIndirect == 3 && MTLAccelerationStructureInstanceDescriptorTypeIndirectMotion == 4, "indirect");
_Static_assert(MTLShaderValidationDefault == 0 && MTLShaderValidationEnabled == 1 && MTLShaderValidationDisabled == 2, "shader validation");
_Static_assert(sizeof(MTLShaderValidation) == sizeof(NSInteger), "shader validation size");
int main(void) {
    if (MTLAttributeStrideStatic != NSUIntegerMax || MTLBufferLayoutStrideDynamic != NSUIntegerMax) return 1;
    // declarations the compat header gives for classes/protocols: selectors must exist in the real SDK
    (void)@selector(maxCommandBufferCount); (void)@protocol(MTLResidencySet); (void)@protocol(MTLAllocation);
    MTLCommandQueueDescriptor *q = nil; (void)q.maxCommandBufferCount; (void)q.logState;
    MTLResidencySetDescriptor *r = nil; (void)r.label; (void)r.initialCapacity;
    MTLMeshRenderPipelineDescriptor *m = nil; (void)m.fragmentLinkedFunctions; (void)m.supportIndirectCommandBuffers;
    id<MTLResidencySet> s = nil; (void)s.allocatedSize; (void)s.allocationCount; [s commit]; [s requestResidency]; [s endResidency]; [s removeAllAllocations];
    return 0;
}
EOF
/usr/bin/clang -fsyntax-only -fobjc-arc -isysroot "$SDK" -mmacosx-version-min=15.0 "$D/check.m" && echo "COMPAT VALUES: all static asserts hold against $(basename "$SDK")"
# and the plugin itself against the 15 SDK with deployment target 13.0: anything that would have been an availability error
W=$HOME/src/WTLIntelGfx/plugin
( cd "$W" && /usr/bin/clang -arch x86_64 -fsyntax-only -fobjc-arc -O1 -Wno-protocol -Wno-incomplete-implementation -Wunguarded-availability-new \
    -isysroot "$SDK" -mmacosx-version-min=13.0 -I"$HOME/src/deps/Vulkan-Headers/include" NVMTLDevice.m 2> "$D/plugin-sdk15.err"; echo "plugin vs 15 SDK, target 13.0: rc=$? errors $(grep -c ': error:' "$D/plugin-sdk15.err") availability warnings $(grep -c 'only available on macOS' "$D/plugin-sdk15.err")" )
grep 'only available on macOS' "$D/plugin-sdk15.err" | sed -E 's/^[^ ]+ warning: //' | sort | uniq -c | sort -rn | head -40
