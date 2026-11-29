// nvmtl_sdk_compat.h -- VENTURA: lets the plugin compile against a macOS 13 SDK (CLT 14.3, MacOSX13.3.sdk).
// The plugin implements Metal API that Apple added in macOS 14 and 15; an older SDK's <Metal/Metal.h> does not declare
// those names. Everything here is a DECLARATION only (enum values, protocols, forward-declared descriptor classes):
// no class symbol of a newer Metal is referenced, so the binary still links and loads on macOS 13, where callers
// simply never use the newer entry points. With a macOS 14/15 SDK the matching block compiles to nothing.
// Values are the ones in Apple's Metal headers (macOS 14.0 / 15.0 SDK).
#import <Metal/Metal.h>
#import <AvailabilityMacros.h>

#if MAC_OS_X_VERSION_MAX_ALLOWED < 140000   // ---- added in the macOS 14 SDK ----
// MTLBindingAccess replaced MTLArgumentAccess (same values 0/1/2)
typedef MTLArgumentAccess MTLBindingAccess;
#define MTLBindingAccessReadOnly  MTLArgumentAccessReadOnly
#define MTLBindingAccessReadWrite MTLArgumentAccessReadWrite
#define MTLBindingAccessWriteOnly MTLArgumentAccessWriteOnly
static const NSUInteger MTLAttributeStrideStatic = NSUIntegerMax;
static const NSUInteger MTLBufferLayoutStrideDynamic = NSUIntegerMax;
#define MTLDataTypeBFloat  ((MTLDataType)121)
#define MTLDataTypeBFloat2 ((MTLDataType)122)
#define MTLDataTypeBFloat3 ((MTLDataType)123)
#define MTLDataTypeBFloat4 ((MTLDataType)124)
#define MTLAccelerationStructureInstanceDescriptorTypeIndirect       ((MTLAccelerationStructureInstanceDescriptorType)3)
#define MTLAccelerationStructureInstanceDescriptorTypeIndirectMotion ((MTLAccelerationStructureInstanceDescriptorType)4)
@class MTLArchitecture;                    // the plugin looks the class up at run time (objc_getClass) and answers nil without it
@interface MTLMeshRenderPipelineDescriptor (NVMTLSDK14)
@property (readwrite, copy, nonatomic) MTLLinkedFunctions *fragmentLinkedFunctions;
@property (readwrite, nonatomic) BOOL supportIndirectCommandBuffers;
@end
#endif

#if MAC_OS_X_VERSION_MAX_ALLOWED < 150000   // ---- added in the macOS 15 SDK ----
typedef NS_ENUM(NSInteger, MTLShaderValidation) {
    MTLShaderValidationDefault = 0,
    MTLShaderValidationEnabled = 1,
    MTLShaderValidationDisabled = 2,
};
@protocol MTLAllocation <NSObject>
@property (readonly) NSUInteger allocatedSize;
@end
@protocol MTLResidencySet <NSObject>
@property (readonly) id<MTLDevice> device;
@property (readonly) NSString *label;
@property (readonly) uint64_t allocatedSize;
- (void)requestResidency;
- (void)endResidency;
- (void)addAllocation:(id<MTLAllocation>)allocation;
- (void)addAllocations:(const id<MTLAllocation> __unsafe_unretained [])allocations count:(NSUInteger)count;
- (void)removeAllocation:(id<MTLAllocation>)allocation;
- (void)removeAllocations:(const id<MTLAllocation> __unsafe_unretained [])allocations count:(NSUInteger)count;
- (void)removeAllAllocations;
- (BOOL)containsAllocation:(id<MTLAllocation>)anAllocation;
@property (readonly, copy) NSArray<id<MTLAllocation>> *allAllocations;
@property (readonly) NSUInteger allocationCount;
- (void)commit;
@end
// descriptor classes of Metal 15: only ever received from callers, never instantiated by the plugin
@interface MTLResidencySetDescriptor : NSObject <NSCopying>
@property (copy, nonatomic) NSString *label;
@property (nonatomic) NSUInteger initialCapacity;
@end
@interface MTLCommandQueueDescriptor : NSObject <NSCopying>
@property (readwrite, nonatomic) NSUInteger maxCommandBufferCount;
@property (readwrite, retain) id logState;
@end
#endif
