// proto-check.m -- VENTURA item 2, userland half, static: what THIS macOS's Metal.framework expects of a driver plugin
// versus what the rebuilt NVMTLDriver provides.
//  A. every class of the plugin x every protocol it adopts (as defined by this macOS's runtime: MTLDevice, MTLDeviceSPI,
//     MTLCommandQueue, MTLBuffer, ... ), required and optional instance methods: which does the class not respond to
//  B. reference driver: this macOS's own Intel Metal driver bundle is loaded (no GPU needed to load its classes) and for
//     every class of it that derives from a Metal.framework class, the selectors it overrides are compared with the
//     NVMTL class deriving from the same Metal base class (what Apple's 13 driver implements and ours does not)
//   proto-check <NVMTLDriver> [<apple driver bundle executable>]
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>

static void collect(Protocol *p, NSMutableOrderedSet *seen) {
    if ([seen containsObject:@(protocol_getName(p))]) return;
    [seen addObject:@(protocol_getName(p))];
    unsigned n = 0; Protocol * __unsafe_unretained *sub = protocol_copyProtocolList(p, &n);
    for (unsigned i = 0; i < n; i++) collect(sub[i], seen);
    free(sub);
}
static Class metalBase(Class c) {
    for (Class s = class_getSuperclass(c); s; s = class_getSuperclass(s)) {
        const char *img = class_getImageName(s);
        if (img && strstr(img, "Metal.framework")) return s;
    }
    return Nil;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2 || !dlopen(argv[1], RTLD_NOW | RTLD_LOCAL)) { printf("dlopen: %s\n", dlerror()); return 3; }
        unsigned n = 0; const char **names = objc_copyClassNamesForImage(argv[1], &n);
        printf("===== A. protocol methods the plugin's classes do not respond to (protocol definitions of this macOS)\n");
        unsigned totReq = 0, totOpt = 0, totMissReq = 0, totMissOpt = 0;
        for (unsigned i = 0; i < n; i++) {
            Class c = objc_getClass(names[i]); NSMutableOrderedSet *protos = [NSMutableOrderedSet new];
            for (Class k = c; k && class_getImageName(k) && !strcmp(class_getImageName(k), argv[1]); k = class_getSuperclass(k)) {
                unsigned pn = 0; Protocol * __unsafe_unretained *pl = class_copyProtocolList(k, &pn);
                for (unsigned j = 0; j < pn; j++) collect(pl[j], protos);
                free(pl);
            }
            NSMutableArray *missReq = [NSMutableArray new], *missOpt = [NSMutableArray new]; unsigned req = 0, opt = 0;
            for (NSString *pn in protos) {
                if (![pn hasPrefix:@"MTL"]) continue;
                Protocol *p = objc_getProtocol(pn.UTF8String);
                for (int r = 1; r >= 0; r--) {
                    unsigned mn = 0; struct objc_method_description *md = protocol_copyMethodDescriptionList(p, r, YES, &mn);
                    for (unsigned m = 0; m < mn; m++) {
                        if (r) req++; else opt++;
                        if (![c instancesRespondToSelector:md[m].name])
                            [(r ? missReq : missOpt) addObject:[NSString stringWithFormat:@"%@.%s", pn, sel_getName(md[m].name)]];
                    }
                    free(md);
                }
            }
            if (!req && !opt) continue;
            totReq += req; totOpt += opt; totMissReq += missReq.count; totMissOpt += missOpt.count;
            if (missReq.count || missOpt.count) {
                printf("%-34s required %4u (missing %3lu)  optional %4u (missing %3lu)\n", names[i], req, (unsigned long)missReq.count, opt, (unsigned long)missOpt.count);
                for (NSString *s in missReq) printf("      REQUIRED %s\n", s.UTF8String);
                unsigned shown = 0; for (NSString *s in missOpt) { if (shown++ < 12) printf("      optional %s\n", s.UTF8String); }
                if (missOpt.count > 12) printf("      ... %lu more optional\n", (unsigned long)missOpt.count - 12);
            }
        }
        printf("A total: required %u, missing %u; optional %u, missing %u\n", totReq, totMissReq, totOpt, totMissOpt);
        if (argc < 3) return 0;
        printf("===== B. reference: %s\n", argv[2]);
        if (!dlopen(argv[2], RTLD_NOW | RTLD_LOCAL)) { printf("dlopen reference driver: %s\n", dlerror()); return 0; }
        // our classes by Metal base
        NSMutableDictionary *ours = [NSMutableDictionary new];
        for (unsigned i = 0; i < n; i++) { Class c = objc_getClass(names[i]); Class b = metalBase(c); if (b) ours[@(class_getName(b))] = c; }
        unsigned rn = 0; const char **rnames = objc_copyClassNamesForImage(argv[2], &rn);
        printf("reference classes: %u; plugin classes on Metal bases: %s\n", rn, [[ours.allKeys componentsJoinedByString:@" "] UTF8String]);
        for (unsigned i = 0; i < rn; i++) {
            Class r = objc_getClass(rnames[i]); Class b = metalBase(r); if (!b) continue;
            // walk up to the first Metal.framework base our plugin also derives from
            Class o = Nil; for (Class k = b; k && !o; k = class_getSuperclass(k)) o = ours[@(class_getName(k))];
            if (!o) continue;
            unsigned mn = 0, miss = 0; NSMutableArray *list = [NSMutableArray new];
            for (Class k = r; k && k != b; k = class_getSuperclass(k)) {
                Method *ml = class_copyMethodList(k, &mn);
                for (unsigned m = 0; m < mn; m++) {
                    SEL s = method_getName(ml[m]); const char *sn = sel_getName(s);
                    if (sn[0] == '.' || !strcmp(sn, "dealloc") || !strncmp(sn, "init", 4)) continue;
                    // only selectors the Metal base class itself declares or responds to are part of Metal's contract
                    if (![b instancesRespondToSelector:s]) continue;
                    if (class_getMethodImplementation(o, s) == class_getMethodImplementation(b, s)) { miss++; [list addObject:@(sn)]; }
                }
                free(ml);
            }
            printf("%-30s (base %s) vs %-22s: overrides of the Metal base that ours leaves to the base: %u\n", rnames[i], class_getName(b), class_getName(o), miss);
            unsigned shown = 0; for (NSString *s in [list sortedArrayUsingSelector:@selector(compare:)]) if (shown++ < 60) printf("      %s\n", s.UTF8String);
        }
    }
    return 0;
}
