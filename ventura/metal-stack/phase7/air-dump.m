// air-dump.m -- writes the AIR text the plugin hands to the translator for the functions of a metallib whose name
// contains one of the given substrings (or all with "*"):  air-dump <NVMTLDriver> <metallib> <outdir> <substr>...
#import <Foundation/Foundation.h>
#include <dlfcn.h>
typedef NSDictionary *(*xl_metallib_fn)(NSData *, NSDictionary **, NSDictionary **);
int main(int argc, char **argv) { @autoreleasepool {
    if (argc < 5) return 2;
    void *p = dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL); if (!p) { printf("dlopen: %s\n", dlerror()); return 3; }
    xl_metallib_fn index = (xl_metallib_fn)dlsym(p, "nvmtl_translate_metallib");
    NSData *d = [NSData dataWithContentsOfFile:@(argv[2])]; NSDictionary *stages = nil, *airs = nil; index(d, &stages, &airs);
    [[NSFileManager defaultManager] createDirectoryAtPath:@(argv[3]) withIntermediateDirectories:YES attributes:nil error:nil];
    int n = 0;
    for (NSString *name in stages) {
        BOOL want = NO; for (int i = 4; i < argc; i++) if (!strcmp(argv[i], "*") || [name containsString:@(argv[i])]) want = YES;
        if (!want) continue;
        NSString *ll = nil; @try { ll = airs[name]; } @catch (id e) {}
        if (![ll isKindOfClass:NSString.class]) continue;
        NSString *safe = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/: "]] componentsJoinedByString:@"_"];
        if (safe.length > 120) safe = [safe substringToIndex:120];
        [ll writeToFile:[NSString stringWithFormat:@"%s/%@.%@.ll", argv[3], safe, [stages[name] description]] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        n++;
    }
    printf("%d of %lu functions written to %s\n", n, (unsigned long)stages.count, argv[3]);
} return 0; }
