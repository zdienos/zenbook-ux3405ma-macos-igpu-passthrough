#elif defined(__APPLE__)

/* Futex primitives on macOS (wait while the 32-bit value at addr equals value; wake one or all waiters on addr).
 * The timeout, as on Linux and OpenBSD here, is an absolute CLOCK_MONOTONIC time; the waits take a relative one.
 *
 * Deployment target >= 14.4: the public os_sync_wait_on_address API (macOS 14.4+).
 * Deployment target <  14.4 (VENTURA fallback): os_sync_* does not exist before 14.4 (and its header is not in the
 * macOS 13 SDK), so use the syscalls it is built on, __ulock_wait/__ulock_wake with UL_COMPARE_AND_WAIT. They are
 * private but exported by libSystem since 10.12 and are what libc++ and libdispatch use; still present on 15. */
#include <AvailabilityMacros.h>
#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <time.h>

#if MAC_OS_X_VERSION_MIN_REQUIRED >= 140400

#include <os/os_sync_wait_on_address.h>

int futex_wake(uint32_t *addr, int32_t count)
{
   int r = count == 1 ? os_sync_wake_by_address_any(addr, sizeof(*addr), OS_SYNC_WAKE_BY_ADDRESS_NONE)
                      : os_sync_wake_by_address_all(addr, sizeof(*addr), OS_SYNC_WAKE_BY_ADDRESS_NONE);
   /* ENOENT = nobody was waiting, which is not an error for a futex wake */
   return (r < 0 && errno == ENOENT) ? 0 : r;
}

int futex_wait(uint32_t *addr, int32_t value, const struct timespec *timeout)
{
   if (timeout == NULL)
      return os_sync_wait_on_address(addr, (uint32_t)value, sizeof(*addr), OS_SYNC_WAIT_ON_ADDRESS_NONE);

   struct timespec now;
   clock_gettime(CLOCK_MONOTONIC, &now);
   int64_t ns = (int64_t)(timeout->tv_sec - now.tv_sec) * 1000000000ll + (timeout->tv_nsec - now.tv_nsec);
   if (ns <= 0) { errno = ETIMEDOUT; return -1; }
   return os_sync_wait_on_address_with_timeout(addr, (uint32_t)value, sizeof(*addr), OS_SYNC_WAIT_ON_ADDRESS_NONE,
                                                OS_CLOCK_MACH_ABSOLUTE_TIME, (uint64_t)ns);
}

#else /* below macOS 14.4: __ulock */

extern int __ulock_wait(uint32_t operation, void *addr, uint64_t value, uint32_t timeout_us); /* 0 = no timeout */
extern int __ulock_wake(uint32_t operation, void *addr, uint64_t wake_value);
#define MESA_UL_COMPARE_AND_WAIT 1          /* 32-bit compare, not shared between processes */
#define MESA_ULF_WAKE_ALL        0x00000100

int futex_wake(uint32_t *addr, int32_t count)
{
   int r = __ulock_wake(MESA_UL_COMPARE_AND_WAIT | (count == 1 ? 0 : MESA_ULF_WAKE_ALL), addr, 0);
   /* ENOENT = nobody was waiting, which is not an error for a futex wake */
   return (r < 0 && errno != ENOENT) ? -1 : 0;
}

int futex_wait(uint32_t *addr, int32_t value, const struct timespec *timeout)
{
   if (timeout == NULL) {
      /* returns the number of remaining waiters (>= 0) when woken or when *addr != value; -1 + errno otherwise */
      int r = __ulock_wait(MESA_UL_COMPARE_AND_WAIT, addr, (uint32_t)value, 0);
      return r < 0 ? -1 : 0;
   }

   for (;;) {
      struct timespec now;
      clock_gettime(CLOCK_MONOTONIC, &now);
      int64_t ns = (int64_t)(timeout->tv_sec - now.tv_sec) * 1000000000ll + (timeout->tv_nsec - now.tv_nsec);
      if (ns <= 0) { errno = ETIMEDOUT; return -1; }
      /* the timeout is 32-bit microseconds (71 minutes at most): longer waits go in slices */
      uint64_t us = ((uint64_t)ns + 999) / 1000;
      bool sliced = us > UINT32_MAX;
      int r = __ulock_wait(MESA_UL_COMPARE_AND_WAIT, addr, (uint32_t)value, sliced ? UINT32_MAX : (uint32_t)us);
      if (r >= 0) return 0;
      if (errno == ETIMEDOUT && sliced) continue;
      return -1;
   }
}

#endif

