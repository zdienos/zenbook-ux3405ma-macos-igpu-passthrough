// plugin-classes.m -- VENTURA: beyond dlopen. Loads the installed plugin and makes the Objective-C runtime realize every
// class the image defines (a class whose superclass or a protocol it needs is missing on this macOS fails here, not at
// dlopen), then reports the superclass chain of the classes that derive from Metal's own classes.
//   plugin-classes /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return 2;
        if (!dlopen(argv[1], RTLD_NOW | RTLD_LOCAL)) { printf("dlopen: %s\n", dlerror()); return 3; }
        unsigned n = 0, bad = 0, metalBased = 0;
        const char **names = objc_copyClassNamesForImage(argv[1], &n);
        printf("classes defined by the image: %u\n", n);
        for (unsigned i = 0; i < n; i++) {
            Class c = objc_getClass(names[i]);                   // realizes the class
            if (!c) { printf("NOT REALIZED: %s\n", names[i]); bad++; continue; }
            (void)class_getInstanceSize(c);
            if (!class_isMetaClass(object_getClass(c))) { printf("no metaclass: %s\n", names[i]); bad++; }
            for (Class s = class_getSuperclass(c); s; s = class_getSuperclass(s)) {
                const char *img = class_getImageName(s);
                if (img && strstr(img, "Metal.framework")) {
                    metalBased++;
                    printf("%s : %s (Metal.framework), instance size %zu\n", names[i], class_getName(s), class_getInstanceSize(c));
                    break;
                }
            }
        }
        Class dev = objc_getClass("NVMTLDevice");
        printf("NVMTLDevice: %s, conforms to MTLDevice: %d, responds to newCommandQueue: %d, initWithAcceleratorPort: %d\n",
               dev ? "present" : "MISSING", dev ? class_conformsToProtocol(dev, @protocol(MTLDevice)) : 0,
               dev ? [dev instancesRespondToSelector:@selector(newCommandQueue)] : 0,
               dev ? [dev instancesRespondToSelector:NSSelectorFromString(@"initWithAcceleratorPort:")] : 0);
        for (NSString *k in @[@"MTLIOAccelDevice", @"MTLIOAccelResourcePool", @"MTLIOAccelPooledResource", @"MTLPointerType",
                              @"MTLArchitecture", @"MTLTargetDeviceArchitecture", @"MTLFunctionConstantInternal", @"MTLCompiler",
                              @"MTLResidencySetDescriptor", @"MTLCommandQueueDescriptor", @"MTLLogStateDescriptor"])
            printf("  system class %-30s %s\n", k.UTF8String, NSClassFromString(k) ? "exists on this macOS" : "ABSENT on this macOS");
        printf("%u class(es) on Metal superclasses, %u problem(s)\n", metalBased, bad);
        return bad ? 1 : 0;
    }
}
