// xl-run.c -- VENTURA offline translation census. Loads ONLY libnvmtl_translate.dylib and translates AIR text files
// written by air-dump (<name>.<stage>.ll). One child process per translation with a time limit, so a hang or a crash
// in one shader costs one line. For a function without function constants: nvmtl_translate. For one WITH function
// constants (!air.function_constants): nvmtl_translate_fc in three variants -- every constant 0, every constant 1,
// and bools 1 / others 0 -- because that is the path WindowServer uses (specialised function creation); the plain
// path is not meaningful for those. Stage-less files (library / visible functions) cannot be translated on their
// own; they are counted and only checked for readability.
//   xl-run <libnvmtl_translate.dylib> <seconds per translation> <file.ll>...
// Output: one line per file  "OK|FAIL|TIMEOUT|CRASH|LIB  <file>  [variant results]  <first line of the error>"
#include <dlfcn.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
typedef int (*xl_fn)(const char *ll, const char *stage, uint8_t **out, size_t *out_len, char *err, size_t err_len);
typedef int (*fc_fn)(const char *ll, const char *stage, const uint32_t *idx, const uint32_t *sizes, const uint8_t *const *payloads, size_t n,
                     uint8_t **out, size_t *out_len, char *err, size_t err_len);
static char *slurp(const char *p) { FILE *f = fopen(p, "rb"); if (!f) return NULL; fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    char *b = malloc((size_t)n + 1); if (fread(b, 1, (size_t)n, f) != (size_t)n) { fclose(f); free(b); return NULL; } b[n] = 0; fclose(f); return b; }
static unsigned tsize(const char *t) {
    if (!strcmp(t, "bool") || !strcmp(t, "char") || !strcmp(t, "uchar")) return 1;
    if (!strcmp(t, "short") || !strcmp(t, "ushort") || !strcmp(t, "half")) return 2;
    if (!strcmp(t, "int") || !strcmp(t, "uint") || !strcmp(t, "float")) return 4;
    if (!strcmp(t, "long") || !strcmp(t, "ulong") || !strcmp(t, "double")) return 8;
    // vectors: float2, half4, uchar3 ...
    size_t l = strlen(t); if (l > 1 && t[l - 1] >= '2' && t[l - 1] <= '4') { char b[32]; snprintf(b, sizeof b, "%.*s", (int)(l - 1), t); unsigned e = tsize(b); return e ? e * (unsigned)(t[l - 1] - '0') : 0; }   // packed: the translator wants exactly N elements
    return 0;
}
#define MAXFC 256
static int parse_fc(const char *ll, uint32_t *idx, uint32_t *sz, int *isbool, char unknown[128]) {
    // !97 = !{ptr addrspace(2) @_Z10fc_generic.MTL_FC_INIT_0_b, !"bool", !"fc_generic", i32 0, i1 true}
    int n = 0; const char *p = ll; unknown[0] = 0;
    const char *list = strstr(ll, "\n!air.function_constants = "); if (!list) return 0;
    while ((p = strstr(p, ".MTL_FC_INIT_")) != NULL) {
        const char *line = p; while (line > ll && line[-1] != '\n') line--;
        const char *eol = strchr(p, '\n'); if (!eol) eol = p + strlen(p);
        if (line[0] == '!' && n < MAXFC) {
            const char *q = strstr(p, ", !\""); char ty[32] = "";
            if (q && q < eol) { q += 4; const char *e = strchr(q, '"'); if (e && e - q < 31) { memcpy(ty, q, (size_t)(e - q)); ty[e - q] = 0; } }
            const char *i32 = NULL; for (const char *s = p; s < eol; s++) if (!strncmp(s, ", i32 ", 6)) i32 = s + 6;
            unsigned s = tsize(ty);
            if (i32 && s) { idx[n] = (uint32_t)strtoul(i32, NULL, 10); sz[n] = s; isbool[n] = !strcmp(ty, "bool"); n++; }
            else if (!s && strlen(unknown) + strlen(ty) + 2 < 128) { strcat(unknown, ty); strcat(unknown, " "); }
        }
        p = eol;
    }
    return n;
}
int main(int argc, char **argv) {
    if (argc < 4) return 2;
    void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL); if (!h) { printf("dlopen: %s\n", dlerror()); return 3; }
    xl_fn xl = (xl_fn)dlsym(h, "nvmtl_translate"); fc_fn fc = (fc_fn)dlsym(h, "nvmtl_translate_fc");
    void (*setcaps)(uint32_t) = (void (*)(uint32_t))dlsym(h, "nvmtl_translate_set_caps"); if (setcaps) setcaps(3u);
    int limit = atoi(argv[2]); if (!xl || !fc) { printf("missing symbols\n"); return 4; }
    setvbuf(stdout, NULL, _IOLBF, 0);
    for (int a = 3; a < argc; a++) {
        const char *path = argv[a]; char stage[32] = "";
        size_t L = strlen(path); if (L < 4) continue;
        const char *dot2 = path + L - 3; const char *dot1 = dot2 - 1; while (dot1 > path && *dot1 != '.') dot1--;
        snprintf(stage, sizeof stage, "%.*s", (int)(dot2 - dot1 - 1), dot1 + 1);
        const char *base = strrchr(path, '/'); base = base ? base + 1 : path;
        char *ll = slurp(path); if (!ll) { printf("FAIL %s unreadable\n", base); continue; }
        if (strcmp(stage, "vertex") && strcmp(stage, "fragment") && strcmp(stage, "kernel")) { printf("LIB %s stage=%s (%lu bytes of AIR text)\n", base, stage, (unsigned long)strlen(ll)); free(ll); continue; }
        static uint32_t idx[MAXFC], sz[MAXFC]; static int isb[MAXFC]; char unk[128];
        int nfc = parse_fc(ll, idx, sz, isb, unk);
        int nvar = nfc ? 3 : 1; char res[8] = ""; char firsterr[400] = ""; int allok = 1, timeouts = 0, crashes = 0;
        for (int v = 0; v < nvar; v++) {
            int pfd[2]; if (pipe(pfd)) return 5;
            pid_t pid = fork();
            if (pid == 0) {
                close(pfd[0]); alarm((unsigned)limit);
                uint8_t *out = NULL; size_t len = 0; char err[2048] = ""; int rc;
                if (!nfc) rc = xl(ll, stage, &out, &len, err, sizeof err);
                else {
                    static uint8_t zero[64], one[64]; memset(one, 0, sizeof one); for (int k = 0; k < 64; k++) one[k] = (k % 4 == 0) ? 1 : 0;   // integer 1 in every 1/2/4/8-byte slot start
                    const uint8_t *pl[MAXFC];
                    for (int k = 0; k < nfc; k++) pl[k] = v == 0 ? zero : (v == 1 ? one : (isb[k] ? one : zero));
                    rc = fc(ll, stage, idx, sz, pl, (size_t)nfc, &out, &len, err, sizeof err);
                }
                char line[420]; char *nl = strchr(err, '\n'); if (nl) *nl = 0;
                snprintf(line, sizeof line, "%d %.390s", (rc == 0 && out && len) ? 0 : 1, err);
                (void)!write(pfd[1], line, strlen(line)); _exit(0);
            }
            close(pfd[1]); char line[420] = ""; ssize_t r = read(pfd[0], line, sizeof line - 1); if (r > 0) line[r] = 0; close(pfd[0]);
            int st = 0; waitpid(pid, &st, 0);
            char c;
            if (WIFSIGNALED(st) && WTERMSIG(st) == SIGALRM) { c = 'T'; timeouts++; allok = 0; }
            else if (WIFSIGNALED(st)) { c = 'C'; crashes++; allok = 0; }
            else if (line[0] == '0') c = '+';
            else { c = '-'; allok = 0; if (!firsterr[0]) snprintf(firsterr, sizeof firsterr, "%s", line + 2); }
            res[v] = c; res[v + 1] = 0;
        }
        printf("%s %s %s%s%s %s%s%s\n", allok ? "OK" : (timeouts ? "TIMEOUT" : (crashes ? "CRASH" : "FAIL")), base, nfc ? "fc[" : "plain[", res, "]",
               firsterr, unk[0] ? " | unknown fc types: " : "", unk);
        free(ll);
    }
    return 0;
}
