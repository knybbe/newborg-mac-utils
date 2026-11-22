// Newborg Mac Utils — MIT licensed.
// Fatal-signal recorder. Everything reachable from nmu_signal_handler is async-signal-safe:
// write(2), getpid(2), time(3), sigaction(2), signal(3), raise(3) and plain stack buffers.
// No malloc, no stdio, no locks, no Objective-C or Swift.

#include "NewborgCrashC.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static const int kSignals[] = { SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE };
#define NMU_SIGNAL_COUNT ((int)(sizeof(kSignals) / sizeof(kSignals[0])))

static struct sigaction gPrevious[NMU_SIGNAL_COUNT];
static int gFd = -1;
static int gInstallResult = -1;
static volatile sig_atomic_t gInstalled = 0;
static volatile sig_atomic_t gHandling = 0;

static const char *nmu_signal_name(int sig) {
    switch (sig) {
    case SIGABRT: return "SIGABRT";
    case SIGSEGV: return "SIGSEGV";
    case SIGBUS: return "SIGBUS";
    case SIGILL: return "SIGILL";
    case SIGTRAP: return "SIGTRAP";
    case SIGFPE: return "SIGFPE";
    default: return "SIG?";
    }
}

static int nmu_index_of(int sig) {
    for (int i = 0; i < NMU_SIGNAL_COUNT; i++) {
        if (kSignals[i] == sig) return i;
    }
    return -1;
}

static void nmu_append(char *buf, size_t cap, size_t *len, const char *s) {
    while (*s != '\0' && *len < cap) buf[(*len)++] = *s++;
}

static void nmu_append_uint(char *buf, size_t cap, size_t *len, uint64_t v, unsigned base) {
    static const char digits[] = "0123456789abcdef";
    char tmp[24];
    size_t n = 0;
    do {
        tmp[n++] = digits[v % base];
        v /= base;
    } while (v != 0 && n < sizeof(tmp));
    while (n > 0 && *len < cap) buf[(*len)++] = tmp[--n];
}

static void nmu_signal_handler(int sig, siginfo_t *info, void *context) {
    int idx = nmu_index_of(sig);
    if (!gHandling) {
        gHandling = 1;
        if (gFd >= 0) {
            char line[192];
            size_t len = 0;
            const size_t cap = sizeof(line) - 1;
            nmu_append(line, cap, &len, "NewborgMacUtils fatal signal ");
            nmu_append_uint(line, cap, &len, (uint64_t)sig, 10);
            nmu_append(line, cap, &len, " (");
            nmu_append(line, cap, &len, nmu_signal_name(sig));
            nmu_append(line, cap, &len, ") pid ");
            nmu_append_uint(line, cap, &len, (uint64_t)getpid(), 10);
            nmu_append(line, cap, &len, " unix ");
            time_t now = time(NULL);
            nmu_append_uint(line, cap, &len, now > 0 ? (uint64_t)now : 0, 10);
            if (info != NULL) {
                nmu_append(line, cap, &len, " code ");
                nmu_append_uint(line, cap, &len, (uint64_t)(uint32_t)info->si_code, 10);
                nmu_append(line, cap, &len, " addr 0x");
                nmu_append_uint(line, cap, &len, (uint64_t)(uintptr_t)info->si_addr, 16);
            }
            line[len++] = '\n';
            ssize_t ignored = write(gFd, line, len);
            (void)ignored;
        }
        // Chain: give a previous function handler (e.g. a debugger helper) its turn.
        if (idx >= 0) {
            struct sigaction prev = gPrevious[idx];
            if ((prev.sa_flags & SA_SIGINFO) != 0) {
                if (prev.sa_sigaction != NULL) {
                    sigaction(sig, &prev, NULL);
                    prev.sa_sigaction(sig, info, context);
                }
            } else if (prev.sa_handler != SIG_DFL && prev.sa_handler != SIG_IGN && prev.sa_handler != NULL) {
                sigaction(sig, &prev, NULL);
                prev.sa_handler(sig);
            }
        }
    }
    // Die with the original signal so the system crash reporter records it. The signal is blocked
    // while this handler runs, so the re-raise is delivered (with SIG_DFL) as soon as it returns;
    // a hardware fault also simply recurs on return.
    signal(sig, SIG_DFL);
    raise(sig);
}

int nmu_crash_is_installed(void) { return gInstalled ? 1 : 0; }

int nmu_crash_install(const char *path) {
    if (gInstalled) return gInstallResult;

    if (path != NULL) {
        int flags = O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC;
        struct stat st;
        if (stat(path, &st) == 0 && st.st_size > 256 * 1024) flags |= O_TRUNC;
        gFd = open(path, flags, 0644);
    }
    gInstallResult = gFd >= 0 ? 0 : -1;

    // An alternate stack so a stack overflow (SIGSEGV on the guard page) can still be recorded
    // on the installing (main) thread. Allocated once, never freed.
    size_t stackSize = (size_t)SIGSTKSZ * 2;
    void *stack = malloc(stackSize);
    int onStack = 0;
    if (stack != NULL) {
        stack_t ss;
        memset(&ss, 0, sizeof(ss));
        ss.ss_sp = stack;
        ss.ss_size = stackSize;
        ss.ss_flags = 0;
        if (sigaltstack(&ss, NULL) == 0) onStack = 1; else free(stack);
    }

    for (int i = 0; i < NMU_SIGNAL_COUNT; i++) {
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_sigaction = nmu_signal_handler;
        sa.sa_flags = SA_SIGINFO | (onStack ? SA_ONSTACK : 0);
        sigemptyset(&sa.sa_mask);
        memset(&gPrevious[i], 0, sizeof(gPrevious[i]));
        sigaction(kSignals[i], &sa, &gPrevious[i]);
    }
    gInstalled = 1;
    return gInstallResult;
}
