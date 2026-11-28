// dispmode: daftar / pilih mode layar utama, termasuk mode HiDPI ("Retina").
//   dispmode list            semua mode (titik = ukuran UI, piksel = ukuran sebenarnya)
//   dispmode set 1440x900    pilih mode dengan ukuran UI itu (mengutamakan HiDPI), disimpan permanen
#include <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
#include <string.h>
int main(int argc, char **argv) {
    CGDirectDisplayID d = CGMainDisplayID();
    const void *k[] = { kCGDisplayShowDuplicateLowResolutionModes }, *v[] = { kCFBooleanTrue };
    CFDictionaryRef opt = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(d, opt);
    CGDisplayModeRef cur = CGDisplayCopyDisplayMode(d);
    int set = argc >= 3 && !strcmp(argv[1], "set"), ww = 0, wh = 0;
    if (set && sscanf(argv[2], "%dx%d", &ww, &wh) != 2) { fprintf(stderr, "pakai: dispmode set LEBARxTINGGI\n"); return 2; }
    if (!modes) { fprintf(stderr, "tidak bisa membaca mode layar (tidak ada sesi grafis?)\n"); return 1; }
    CGDisplayModeRef pick = NULL; int pickHi = 0;
    printf("layar %u, %ld mode\n", d, (long)CFArrayGetCount(modes));
    for (CFIndex i = 0; i < CFArrayGetCount(modes); i++) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
        size_t w = CGDisplayModeGetWidth(m), h = CGDisplayModeGetHeight(m), pw = CGDisplayModeGetPixelWidth(m), ph = CGDisplayModeGetPixelHeight(m);
        int hi = pw > w, isCur = cur && CGDisplayModeGetIODisplayModeID(m) == CGDisplayModeGetIODisplayModeID(cur) && w == CGDisplayModeGetWidth(cur) && pw == CGDisplayModeGetPixelWidth(cur);
        if (!set) printf("  %s %4zux%-4zu titik  %4zux%-4zu piksel  %5.1f Hz %s\n", isCur ? "*" : " ", w, h, pw, ph, CGDisplayModeGetRefreshRate(m), hi ? "HiDPI" : "");
        if (set && (int)w == ww && (int)h == wh && (!pick || (hi && !pickHi))) { pick = m; pickHi = hi; }
    }
    if (!set) return 0;
    if (!pick) { fprintf(stderr, "mode %dx%d tidak ada; lihat `dispmode list`\n", ww, wh); return 1; }
    CGDisplayConfigRef c; CGBeginDisplayConfiguration(&c);
    CGConfigureDisplayWithDisplayMode(c, d, pick, NULL);
    CGError e = CGCompleteDisplayConfiguration(c, kCGConfigurePermanently);
    printf("%s: %dx%d %s (kode %d)\n", e ? "GAGAL" : "dipasang", ww, wh, pickHi ? "HiDPI" : "bukan HiDPI", (int)e);
    return e ? 1 : 0;
}
