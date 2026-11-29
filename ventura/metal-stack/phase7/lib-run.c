// lib-run.c -- VENTURA census, stage-less part. A library / visible function (CoreImage kernels, stdlib pieces) has no
// stage and cannot be translated on its own: the plugin links it into a caller (nvmtl_link_visible) when an app builds
// a pipeline with linked functions. What CAN be exercised offline is everything up to that point: the Ventura sampler
// canonicalisation and the translator's own module parse, through nvmtl_visible_refs (the call the plugin makes first on
// such a module). One child per file with a time limit.
//   lib-run <libnvmtl_translate.dylib> <seconds> <file.ll>...
// Output: "LIBOK|LIBFAIL|LIBTIMEOUT|LIBCRASH <file> <bytes of reference list | first line of the error>"
#include <dlfcn.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
typedef int (*refs_fn)(const char *ll, uint8_t **out, size_t *out_len, char *err, size_t err_len);
static char *slurp(const char *p) { FILE *f = fopen(p, "rb"); if (!f) return NULL; fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    char *b = malloc((size_t)n + 1); if (fread(b, 1, (size_t)n, f) != (size_t)n) { fclose(f); free(b); return NULL; } b[n] = 0; fclose(f); return b; }
int main(int argc, char **argv) {
    if (argc < 4) return 2;
    void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL); if (!h) { printf("dlopen: %s\n", dlerror()); return 3; }
    refs_fn refs = (refs_fn)dlsym(h, "nvmtl_visible_refs"); if (!refs) { printf("missing nvmtl_visible_refs\n"); return 4; }
    int limit = atoi(argv[2]); setvbuf(stdout, NULL, _IOLBF, 0);
    for (int a = 3; a < argc; a++) {
        const char *path = argv[a]; const char *base = strrchr(path, '/'); base = base ? base + 1 : path;
        char *ll = slurp(path); if (!ll) { printf("LIBFAIL %s unreadable\n", base); continue; }
        int pfd[2]; if (pipe(pfd)) return 5;
        pid_t pid = fork();
        if (pid == 0) {
            close(pfd[0]); alarm((unsigned)limit);
            uint8_t *out = NULL; size_t len = 0; char err[2048] = "";
            int rc = refs(ll, &out, &len, err, sizeof err);
            char line[420]; char *nl = strchr(err, '\n'); if (nl) *nl = 0;
            if (rc == 0) snprintf(line, sizeof line, "0 %lu", (unsigned long)len); else snprintf(line, sizeof line, "1 %.390s", err);
            (void)!write(pfd[1], line, strlen(line)); _exit(0);
        }
        close(pfd[1]); char line[420] = ""; ssize_t r = read(pfd[0], line, sizeof line - 1); if (r > 0) line[r] = 0; close(pfd[0]);
        int st = 0; waitpid(pid, &st, 0);
        if (WIFSIGNALED(st) && WTERMSIG(st) == SIGALRM) printf("LIBTIMEOUT %s\n", base);
        else if (WIFSIGNALED(st)) printf("LIBCRASH %s signal %d\n", base, WTERMSIG(st));
        else printf("%s %s %s\n", line[0] == '0' ? "LIBOK" : "LIBFAIL", base, line + 2);
        free(ll);
    }
    return 0;
}
