// air-test.m -- VENTURA, offline (no GPU): can the rebuilt plugin + translator read this macOS's precompiled metallibs?
//   air-test <NVMTLDriver> <libnvmtl_translate.dylib> <a.metallib> [...]
// For each metallib: the plugin's own nvmtl_translate_metallib() (container parse + AIR bitcode -> text through
// air-runtime/libLLVM.dylib or /Library/GPUBundles/nvmtl/air-opt), then every function's AIR text is handed to the
// translator's nvmtl_translate(ll, stage, ...) the way the plugin's plain (no function-constant) path does.
// A function that needs function constants or linked visible functions can fail here and still work in the plugin;
// the error text says which.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
typedef NSDictionary *(*xl_metallib_fn)(NSData *, NSDictionary **, NSDictionary **);
typedef int (*xl_fn)(const char *ll, const char *stage, uint8_t **out, size_t *out_len, char *err, size_t err_len);
typedef void (*xl_free_fn)(uint8_t *, size_t);
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 4) return 2;
        void *p = dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL); if (!p) { printf("dlopen plugin: %s\n", dlerror()); return 3; }
        void *t = dlopen(argv[2], RTLD_NOW | RTLD_LOCAL); if (!t) { printf("dlopen translator: %s\n", dlerror()); return 3; }
        xl_metallib_fn index = (xl_metallib_fn)dlsym(p, "nvmtl_translate_metallib");
        xl_fn xl = (xl_fn)dlsym(t, "nvmtl_translate"); xl_free_fn xfree = (xl_free_fn)dlsym(t, "nvmtl_translate_free");
        void (*setcaps)(uint32_t) = (void (*)(uint32_t))dlsym(t, "nvmtl_translate_set_caps"); if (setcaps) setcaps(3u);
        if (!index || !xl) { printf("missing symbols: index %p translate %p\n", index, xl); return 4; }
        int totalFn = 0, totalOk = 0, totalNoAir = 0, libsBad = 0;
        for (int i = 3; i < argc; i++) {
            NSData *d = [NSData dataWithContentsOfFile:@(argv[i])];
            if (!d) { printf("%s: unreadable\n", argv[i]); continue; }
            NSDictionary *stages = nil, *airs = nil;
            NSDictionary *fns = index(d, &stages, &airs);
            int ok = 0, bad = 0, noair = 0; NSMutableDictionary *why = [NSMutableDictionary new];
            for (NSString *name in stages) {
                id stage = stages[name]; NSString *ll = nil;
                @try { ll = airs[name]; } @catch (id e) { ll = nil; }
                if (![ll isKindOfClass:NSString.class] || !ll.length) { noair++; continue; }
                NSString *st = [stage isKindOfClass:NSString.class] ? stage : [stage description];
                uint8_t *out = NULL; size_t len = 0; char err[1024] = {0};
                int rc = xl(ll.UTF8String, st.UTF8String, &out, &len, err, sizeof err);
                if (rc == 0 && out && len) { ok++; if (xfree) xfree(out, len); }
                else { bad++; NSString *e = [[@(err) componentsSeparatedByString:@"\n"].firstObject copy]; if (e.length > 110) e = [e substringToIndex:110];
                       why[e ?: @"?"] = @([why[e ?: @"?"] intValue] + 1); }
            }
            printf("%-90s %7lu bytes  index: %s fns %lu stages %lu airs %lu | AIR text %lu of %lu | plain translate ok %d, refused %d\n",
                   argv[i] + (strlen(argv[i]) > 90 ? strlen(argv[i]) - 90 : 0), (unsigned long)d.length, fns ? "ok" : "NIL",
                   (unsigned long)fns.count, (unsigned long)stages.count, (unsigned long)airs.count,
                   (unsigned long)(stages.count - noair), (unsigned long)stages.count, ok, bad);
            for (NSString *e in why) printf("      %3d x %s\n", [why[e] intValue], e.UTF8String);
            totalFn += (int)stages.count; totalOk += ok; totalNoAir += noair; if (!fns || !stages.count) libsBad++;
        }
        printf("TOTAL: %d metallibs, %d not indexed, %d functions, %d without AIR text, %d translated by the plain path\n", argc - 3, libsBad, totalFn, totalNoAir, totalOk);
    }
    return 0;
}
