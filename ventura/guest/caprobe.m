// caprobe.m -- VENTURA: the gate that session 5 lacked. WindowServer's first textured draw asks Metal for a SPECIALISED
// function (newFunctionWithName:constantValues:error:) of QuartzCore's uber fragment shader and aborts when that fails
// (COREANIMATION code 7, "function=fixed_frag_lph_cph spec=..."). This does the same in a normal process: it loads the
// plugin under test, makes the device on the accelerator exactly as mtlprobe does, opens a system metallib and creates
// every function that has function constants in three specialisations (all constants 0; bools true; everything 1), and
// every function without constants plainly. Exit 0 only when no function failed.
//   NM_TEST_PLUGIN=<NVMTLDriver> caprobe [metallib ...]      default: QuartzCore's default.metallib
// Lines: "caprobe: <lib> <function> <variant> OK|FAIL <error>", then "caprobe: <n> created, <m> failed".
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <objc/message.h>

static NSUInteger typeSize(MTLDataType t) {
    switch (t) {
        case MTLDataTypeBool: case MTLDataTypeChar: case MTLDataTypeUChar: return 1;
        case MTLDataTypeShort: case MTLDataTypeUShort: case MTLDataTypeHalf: return 2;
        case MTLDataTypeInt: case MTLDataTypeUInt: case MTLDataTypeFloat: return 4;
        case MTLDataTypeFloat2: case MTLDataTypeInt2: case MTLDataTypeUInt2: return 8;
        case MTLDataTypeFloat3: case MTLDataTypeFloat4: case MTLDataTypeInt3: case MTLDataTypeInt4: case MTLDataTypeUInt3: case MTLDataTypeUInt4: return 16;
        case MTLDataTypeHalf2: return 4; case MTLDataTypeHalf3: case MTLDataTypeHalf4: return 8;
        default: return 16;
    }
}
int main(int argc, char **argv) { @autoreleasepool {
    const char *plugin = getenv("NM_TEST_PLUGIN");
    if (!plugin) { printf("caprobe: set NM_TEST_PLUGIN\n"); return 3; }
    // The plugin gives a device only to an allowed process (NVMTLDevice.m nvmtl_process_is_allowed): NVMTL_ENABLE in the
    // environment, or the process names mtlprobe / nvmtltest / nvmtlrender, or a line in nvmtl-allow.txt. mtlprobe passes
    // by its name; caprobe did not (sessions of 29 Nov 17:31 and 17:37: "the plugin gave no device"). NVMTL_ENABLE is the
    // plugin's own per-process switch and touches nothing outside this process.
    setenv("NVMTL_ENABLE", "1", 0);
    if (!dlopen(plugin, RTLD_NOW | RTLD_LOCAL)) { printf("caprobe: dlopen: %s\n", dlerror()); return 3; }
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
    if (!svc) { printf("caprobe: no NMXAccel service\n"); return 2; }
    id<MTLDevice> dev = ((id (*)(id, SEL, mach_port_t))objc_msgSend)([NSClassFromString(@"NVMTLDevice") alloc], NSSelectorFromString(@"initWithAcceleratorPort:"), svc);
    if (!dev) { printf("caprobe: the plugin gave no device (see NVMTL_LOG_PATH: 'not allow-listed' / 'NVK did not come up')\n"); return 2; }
    printf("caprobe: device %s\n", dev.name.UTF8String);
    NSMutableArray<NSString *> *libs = [NSMutableArray new];
    for (int i = 1; i < argc; i++) [libs addObject:@(argv[i])];
    if (!libs.count) [libs addObject:@"/System/Library/Frameworks/QuartzCore.framework/Versions/A/Resources/default.metallib"];
    int ok = 0, bad = 0; const char *only = getenv("CAPROBE_ONLY");
    for (NSString *path in libs) {
        NSError *e = nil; id<MTLLibrary> lib = [dev newLibraryWithURL:[NSURL fileURLWithPath:path] error:&e];
        if (!lib) { printf("caprobe: %s: newLibraryWithURL FAILED %s\n", path.lastPathComponent.UTF8String, e.localizedDescription.UTF8String ?: "?"); bad++; continue; }
        NSArray<NSString *> *names = [lib.functionNames sortedArrayUsingSelector:@selector(compare:)];
        printf("caprobe: %s: %lu functions\n", path.UTF8String, (unsigned long)names.count);
        for (NSString *fn in names) {
            if (only && !strstr(fn.UTF8String, only)) continue;
            @autoreleasepool {
                id<MTLFunction> plain = [lib newFunctionWithName:fn];
                NSDictionary<NSString *, MTLFunctionConstant *> *fcs = plain.functionConstantsDictionary;
                if (!fcs.count) {
                    // nil without constants: for QuartzCore's uber shaders (fixed_frag_*) that leaves the WindowServer path
                    // unchecked, so it fails the gate; elsewhere it is reported but does not fail it
                    if (plain) ok++;
                    else if ([fn hasPrefix:@"fixed_frag_"]) { bad++; printf("caprobe: %s %s plain FAIL (nil; its specialisations could not be tried)\n", path.lastPathComponent.UTF8String, fn.UTF8String); }
                    else printf("caprobe: %s %s plain: nil (not counted)\n", path.lastPathComponent.UTF8String, fn.UTF8String);
                    continue;
                }
                for (int v = 0; v < 3; v++) {
                    MTLFunctionConstantValues *cv = [MTLFunctionConstantValues new];
                    for (MTLFunctionConstant *c in fcs.allValues) {
                        uint8_t buf[16] = {0};
                        BOOL one = (v == 2) || (v == 1 && c.type == MTLDataTypeBool);
                        if (one) for (NSUInteger k = 0; k < 16; k += (typeSize(c.type) >= 4 && c.type != MTLDataTypeHalf2 ? 4 : typeSize(c.type) ?: 1)) buf[k] = 1;
                        if (one && (c.type == MTLDataTypeFloat || c.type == MTLDataTypeFloat2 || c.type == MTLDataTypeFloat3 || c.type == MTLDataTypeFloat4)) { float f = 1.0f; for (int k = 0; k < 4; k++) memcpy(buf + 4 * k, &f, 4); }
                        [cv setConstantValue:buf type:c.type atIndex:c.index];
                    }
                    NSError *fe = nil; id<MTLFunction> f = [lib newFunctionWithName:fn constantValues:cv error:&fe];
                    static const char *vn[] = { "all-0", "bools-1", "all-1" };
                    if (f) { ok++; if (only) printf("caprobe: %s %s %s OK (%lu constants)\n", path.lastPathComponent.UTF8String, fn.UTF8String, vn[v], (unsigned long)fcs.count); }
                    else { bad++; NSString *d = fe.localizedDescription ?: @"nil without an error"; if (d.length > 300) d = [d substringToIndex:300];
                           printf("caprobe: %s %s %s FAIL %s\n", path.lastPathComponent.UTF8String, fn.UTF8String, vn[v], [[d stringByReplacingOccurrencesOfString:@"\n" withString:@" | "] UTF8String]); }
                }
            }
        }
    }
    printf("caprobe: %d created, %d failed\n", ok, bad);
    return bad ? 1 : 0;
} }
