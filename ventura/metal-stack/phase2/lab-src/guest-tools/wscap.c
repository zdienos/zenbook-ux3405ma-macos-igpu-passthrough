// wscap: does the panel get a frame before the GPU has finished drawing it?
// Uses XeGfxAccel's own probe (debug.nvaccel_iop_cap_arm=4): right after a frame is copied to the panel the kernel keeps
// a 384x384 crop of the PANEL, waits cap_delay_us, then keeps the same crop of the SOURCE surface. If the two differ, the
// surface still changed after it was shown: the copy was early. Tiles cycle over the whole screen.
//   clang -O2 -o wscap wscap.c && sudo ./wscap [seconds] [delay_us] [outdir]
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <sys/sysctl.h>
#include <time.h>
#define CAP 384
#define BYTES (CAP * CAP * 4)
static uint64_t now_us(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000; }
static int geti(const char *n) { int v = -1; size_t l = sizeof v; if (sysctlbyname(n, &v, &l, NULL, 0)) return -1; return v; }
static int seti(const char *n, int v) { return sysctlbyname(n, NULL, NULL, &v, sizeof v); }
static int getbuf(const char *n, uint32_t *b) { size_t l = BYTES; return sysctlbyname(n, b, &l, NULL, 0) || l != BYTES; }
static void save(const char *dir, int rank, const char *what, const uint32_t *b) {
  char p[512]; snprintf(p, sizeof p, "%s/wscap-%d-%s.bgra", dir, rank, what);
  FILE *f = fopen(p, "wb"); if (f) { fwrite(b, 1, BYTES, f); fclose(f); }
}
int main(int argc, char **argv) {
  int secs = argc > 1 ? atoi(argv[1]) : 20, delay = argc > 2 ? atoi(argv[2]) : 3000;
  const char *dir = argc > 3 ? argv[3] : NULL;
  if (secs < 1) secs = 20;
  if (geti("debug.nvaccel_iop_cap_seq") < 0) { puts("no debug.nvaccel_iop_cap_seq: the Intel desktop is not running"); return 1; }
  if (seti("debug.nvaccel_iop_cap_delay_us", delay)) { puts("cannot write the probe sysctls (run with sudo)"); return 1; }
  static uint32_t a[CAP * CAP], b[CAP * CAP];
  const int W = 2880, H = 1800, NX = 8, NY = 5;
  unsigned caps = 0, missed = 0, differ = 0, big = 0, tile = 0, worst[3] = {0, 0, 0}; unsigned long long sumdiff = 0;
  unsigned tilehits[40] = {0};
  uint64_t end = now_us() + (uint64_t)secs * 1000000;
  while (now_us() < end) {
    const unsigned tx = tile % NX, ty = (tile / NX) % NY; const unsigned t = ty * NX + tx; tile += 7;   // 7 is coprime to 40
    seti("debug.nvaccel_iop_cap_x", (int)(tx * (W - CAP) / (NX - 1)));
    seti("debug.nvaccel_iop_cap_y", (int)(ty * (H - CAP) / (NY - 1)));
    const int s0 = geti("debug.nvaccel_iop_cap_seq");
    seti("debug.nvaccel_iop_cap_arm", 4);
    uint64_t t0 = now_us(); int got = 0;
    while (now_us() - t0 < 250000) { usleep(1000); if (geti("debug.nvaccel_iop_cap_seq") != s0) { got = 1; break; } }
    if (!got) { seti("debug.nvaccel_iop_cap_arm", 0); missed++; continue; }   // no frame in 250 ms: nothing moved
    if (getbuf("debug.nvaccel_iop_capbuf", a) || getbuf("debug.nvaccel_iop_capbuf2", b)) { missed++; continue; }
    caps++;
    unsigned d = 0;
    for (unsigned i = 0; i < CAP * CAP; i++) if ((a[i] ^ b[i]) & 0xffffffu) d++;
    if (d) { differ++; sumdiff += d; tilehits[t]++; }
    if (d > CAP * CAP / 100) big++;
    if (dir && d > worst[2]) {
      int r = d > worst[0] ? 0 : d > worst[1] ? 1 : 2;
      // keep the files ranked only loosely: overwrite the slot this capture earns
      worst[r] = d; save(dir, r, "panel", a); save(dir, r, "later", b);
      char p[512]; snprintf(p, sizeof p, "%s/wscap-%d.txt", dir, r);
      FILE *f = fopen(p, "w"); if (f) { fprintf(f, "tile %u,%u x %u y %u diff %u px delay %d us wsmark %d\n", tx, ty, tx * (W - CAP) / (NX - 1), ty * (H - CAP) / (NY - 1), d, delay, geti("debug.nvaccel_surface_gpu_on")); fclose(f); }
    }
    usleep(20000);
  }
  seti("debug.nvaccel_iop_cap_arm", 0);
  printf("wscap wsmark=%d delay=%d us: %u captures (%u without a frame); surface changed after the panel copy in %u (%.1f %%), "
         "%u of them over 1 %% of the tile; avg %llu px\n", geti("debug.nvaccel_surface_gpu_on"), delay, caps, missed, differ,
         caps ? 100.0 * differ / caps : 0.0, big, differ ? sumdiff / differ : 0ull);
  printf("  tiles hit (8x5, top-left first):");
  for (int i = 0; i < 40; i++) printf("%s%u", i % 8 ? " " : "  | ", tilehits[i]);
  printf("\n");
  return 0;
}
