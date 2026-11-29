// futex-test-main.c -- VENTURA: appended to patches/futex-apple-block.c (see 8-extra-tests.sh) to exercise the
// __ulock fallback of mesa-futex-ulock.patch on macOS 13: wake of a blocked waiter, timeout, value mismatch,
// wake without waiters, wake-all of several waiters.
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static uint32_t word;
static _Atomic int woke;
static void *waiter(void *arg) {
   while (__atomic_load_n(&word, __ATOMIC_SEQ_CST) == 0) futex_wait(&word, 0, NULL);
   woke++;
   return NULL;
}
static double now_s(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }

int main(void) {
   int bad = 0;
   printf("deployment target macro: %d\n", MAC_OS_X_VERSION_MIN_REQUIRED);
   // 1. one waiter, woken
   pthread_t t; pthread_create(&t, NULL, waiter, NULL);
   usleep(200000);
   printf("1 waiter blocked before wake: %s\n", woke == 0 ? "yes" : "NO"); bad |= woke != 0;
   __atomic_store_n(&word, 1, __ATOMIC_SEQ_CST);
   int r = futex_wake(&word, 1);
   pthread_join(t, NULL);
   printf("1 wake returned %d, waiter finished: %s\n", r, woke == 1 ? "yes" : "NO"); bad |= woke != 1 || r != 0;
   // 2. timeout: absolute CLOCK_MONOTONIC, 300 ms from now, value unchanged
   struct timespec abs; clock_gettime(CLOCK_MONOTONIC, &abs);
   abs.tv_nsec += 300000000; if (abs.tv_nsec >= 1000000000) { abs.tv_nsec -= 1000000000; abs.tv_sec++; }
   double t0 = now_s(); errno = 0; r = futex_wait(&word, 1, &abs); int e = errno; double dt = now_s() - t0;
   printf("2 timed wait returned %d errno %d (%s) after %.3f s: %s\n", r, e, strerror(e), dt,
          (r == -1 && e == ETIMEDOUT && dt > 0.25 && dt < 0.6) ? "ok" : "BAD");
   bad |= !(r == -1 && e == ETIMEDOUT && dt > 0.25 && dt < 0.6);
   // 3. value mismatch returns at once
   t0 = now_s(); r = futex_wait(&word, 7, NULL); dt = now_s() - t0;
   printf("3 wait on a different value returned %d after %.3f s: %s\n", r, dt, dt < 0.05 ? "ok" : "BAD"); bad |= dt >= 0.05;
   // 4. wake without waiters is not an error
   r = futex_wake(&word, 1); printf("4 wake without waiters returned %d: %s\n", r, r == 0 ? "ok" : "BAD"); bad |= r != 0;
   r = futex_wake(&word, INT_MAX); printf("4 wake-all without waiters returned %d: %s\n", r, r == 0 ? "ok" : "BAD"); bad |= r != 0;
   // 5. wake all of four waiters
   __atomic_store_n(&word, 0, __ATOMIC_SEQ_CST); woke = 0;
   pthread_t ts[4]; for (int i = 0; i < 4; i++) pthread_create(&ts[i], NULL, waiter, NULL);
   usleep(200000);
   __atomic_store_n(&word, 1, __ATOMIC_SEQ_CST);
   futex_wake(&word, INT_MAX);
   for (int i = 0; i < 4; i++) pthread_join(ts[i], NULL);
   printf("5 wake-all finished %d of 4 waiters: %s\n", (int)woke, woke == 4 ? "ok" : "BAD"); bad |= woke != 4;
   printf(bad ? "FUTEX TEST FAILED\n" : "futex test passed\n");
   return bad;
}
