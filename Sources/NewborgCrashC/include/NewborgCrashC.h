// Newborg Mac Utils — MIT licensed.
#ifndef NEWBORG_CRASH_C_H
#define NEWBORG_CRASH_C_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Installs handlers for SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP and SIGFPE that append one
/// fixed-format line to `path` using only async-signal-safe calls, then chain to the previous
/// handler (if it was a function), restore SIG_DFL and re-raise, so the process still dies with
/// the original signal and ReportCrash / MetricKit see a normal crash.
///
/// The file is opened here (O_WRONLY | O_CREAT | O_APPEND); a file larger than 256 KB is
/// truncated first. Idempotent: later calls return the first result.
/// Returns 0 on success, -1 if the file could not be opened (handlers are installed anyway and
/// then only chain and re-raise).
int nmu_crash_install(const char *path);

/// 1 once `nmu_crash_install` has run.
int nmu_crash_is_installed(void);

/// Resident size and physical footprint of this process in bytes (TASK_VM_INFO).
/// Returns 0 on success, -1 on failure (outputs untouched or zero).
int nmu_task_memory(uint64_t *resident, uint64_t *footprint);

#ifdef __cplusplus
}
#endif

#endif
