#ifndef CPROC_H
#define CPROC_H

#include <sys/types.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ec_bsdinfo {
    pid_t pid;
    pid_t ppid;
    pid_t pgid;
    uid_t uid;
    char comm[32];
} ec_bsdinfo_t;

/// Enumerate all PIDs. Returns the number of PIDs written.
int ec_list_pids(pid_t *buffer, int max_count);

/// Fetch BSD info (uid, ppid, pgid, comm). Returns 0 on success.
int ec_bsdinfo(pid_t pid, ec_bsdinfo_t *out);

/// Parent pid and start time (microseconds since the epoch; set at fork, unchanged by exec).
/// Unlike `ec_bsdinfo` this also works for other users' processes. Returns 0 on success.
int ec_proc_origin(pid_t pid, pid_t *ppid, uint64_t *start_us);

/// Fetch the executable path. Returns length, or 0 on failure.
int ec_pidpath(pid_t pid, char *buffer, uint32_t size);

/// Total CPU time (user + system) in nanoseconds. Returns 0 on success.
int ec_task_cpu_time(pid_t pid, uint64_t *total_ns);

/// PID of the process responsible for `pid` (private libproc API, falls back to pid).
pid_t ec_responsible_pid(pid_t pid);

/// 1 if the process exists, 0 otherwise.
int ec_is_alive(pid_t pid);

/// Read a four-character AppleSMC key as a 32-bit float (e.g. "PSTR" = whole-Mac power in W).
/// Returns 0 on success. Works without root on Apple Silicon and Intel Macs.
int ec_smc_read_float(const char *key, double *value);

/// Current task priority (the value printed by `ps -o pri`: 31 normal, 4 at PRIO_DARWIN_BG).
/// Returns 0 on success.
int ec_pid_priority(pid_t pid, int32_t *priority);

#ifdef __cplusplus
}
#endif

#endif