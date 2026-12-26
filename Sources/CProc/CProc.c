#include "CProc.h"

#include <dlfcn.h>
#include <math.h>
#include <IOKit/IOKitLib.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <signal.h>
#include <string.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/sysctl.h>

int ec_list_pids(pid_t *buffer, int max_count) {
    if (buffer == NULL || max_count <= 0) return 0;
    // proc_listallpids returns the number of PIDs written, not the byte count.
    int count = proc_listallpids(buffer, max_count * (int)sizeof(pid_t));
    if (count <= 0) return 0;
    return count > max_count ? max_count : count;
}

int ec_bsdinfo(pid_t pid, ec_bsdinfo_t *out) {
    if (out == NULL) return -1;
    struct proc_bsdinfo info;
    memset(&info, 0, sizeof(info));
    int n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info));
    if (n != (int)sizeof(info)) return -1;
    out->pid = info.pbi_pid;
    out->ppid = info.pbi_ppid;
    out->pgid = info.pbi_pgid;
    out->uid = info.pbi_uid;
    memcpy(out->comm, info.pbi_comm, sizeof(out->comm) < sizeof(info.pbi_comm) ? sizeof(out->comm) : sizeof(info.pbi_comm));
    out->comm[sizeof(out->comm) - 1] = '\0';
    return 0;
}

int ec_proc_origin(pid_t pid, pid_t *ppid, uint64_t *start_us) {
    if (pid <= 0 || ppid == NULL || start_us == NULL) return -1;
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    struct kinfo_proc info;
    size_t size = sizeof(info);
    memset(&info, 0, sizeof(info));
    if (sysctl(mib, 4, &info, &size, NULL, 0) != 0 || size != sizeof(info)) return -1;
    *ppid = info.kp_eproc.e_ppid;
    struct timeval start = info.kp_proc.p_starttime;
    *start_us = (uint64_t)start.tv_sec * 1000000ull + (uint64_t)start.tv_usec;
    return 0;
}

int ec_pidpath(pid_t pid, char *buffer, uint32_t size) {
    if (buffer == NULL || size == 0) return 0;
    int n = proc_pidpath(pid, buffer, size);
    if (n <= 0) return 0;
    buffer[size - 1] = '\0';
    return n;
}

int ec_task_cpu_time(pid_t pid, uint64_t *total_ns) {
    if (total_ns == NULL) return -1;
    struct proc_taskinfo info;
    memset(&info, 0, sizeof(info));
    int n = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, sizeof(info));
    if (n != (int)sizeof(info)) return -1;
    // pti_total_user / pti_total_system are in Mach absolute time units, which on Apple
    // Silicon (24 MHz timebase) are 41.67x smaller than nanoseconds. Convert to nanoseconds
    // so CPU accounting is correct on every architecture (timebase is 1:1 on Intel).
    static mach_timebase_info_data_t timebase;
    if (timebase.denom == 0) {
        mach_timebase_info(&timebase);
    }
    uint64_t raw = info.pti_total_user + info.pti_total_system;
    *total_ns = (uint64_t)(((__uint128_t)raw * timebase.numer) / timebase.denom);
    return 0;
}

pid_t ec_responsible_pid(pid_t pid) {
    static pid_t (*fn)(pid_t) = NULL;
    static int resolved = 0;
    if (!resolved) {
        resolved = 1;
        fn = (pid_t (*)(pid_t))dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid");
    }
    if (fn == NULL) return pid;
    pid_t r = fn(pid);
    return r > 0 ? r : pid;
}

int ec_is_alive(pid_t pid) {
    if (pid <= 0) return 0;
    return kill(pid, 0) == 0 ? 1 : 0;
}
int ec_pid_priority(pid_t pid, int32_t *priority) {
    if (priority == NULL) return -1;
    struct proc_taskinfo info;
    memset(&info, 0, sizeof(info));
    int n = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, sizeof(info));
    if (n != (int)sizeof(info)) return -1;
    *priority = info.pti_priority;
    // A child forked (without exec) by a background process keeps a stale pti_priority of 31
    // while its threads already run at 4, so trust the inherited policy flags as well.
    // Values from xnu bsd/sys/proc_info.h; not exposed in the public SDK.
    const uint32_t flag_darwinbg = 0x8000, flag_ext_darwinbg = 0x10000;
    struct proc_bsdinfo bsd;
    memset(&bsd, 0, sizeof(bsd));
    if (*priority > 4 &&
        proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) == (int)sizeof(bsd) &&
        (bsd.pbi_flags & (flag_darwinbg | flag_ext_darwinbg))) {
        *priority = 4;
    }
    return 0;
}


typedef struct { uint8_t major, minor, build, reserved; uint16_t release; } ec_smc_vers_t;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } ec_smc_plimit_t;
typedef struct { uint32_t dataSize, dataType; uint8_t dataAttributes; } ec_smc_keyinfo_t;
typedef struct {
    uint32_t key;
    ec_smc_vers_t vers;
    ec_smc_plimit_t pLimitData;
    ec_smc_keyinfo_t keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} ec_smc_keydata_t;

int ec_smc_read_float(const char *key, double *value) {
    if (key == NULL || strlen(key) != 4 || value == NULL) return -1;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == 0) return -1;
    io_connect_t conn = 0;
    if (IOServiceOpen(service, mach_task_self(), 0, &conn) != KERN_SUCCESS) {
        IOObjectRelease(service);
        return -1;
    }

    ec_smc_keydata_t in;
    ec_smc_keydata_t out;
    size_t outSize = sizeof(out);
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.key = ((uint32_t)(uint8_t)key[0] << 24) | ((uint32_t)(uint8_t)key[1] << 16) |
             ((uint32_t)(uint8_t)key[2] << 8) | (uint8_t)key[3];
    in.data8 = 9; // kSMCGetKeyInfo
    kern_return_t kr = IOConnectCallStructMethod(conn, 2, &in, sizeof(in), &out, &outSize);
    if (kr != KERN_SUCCESS || out.result != 0 || out.keyInfo.dataSize != 4 || out.keyInfo.dataType != 0x666c7420u) {
        IOServiceClose(conn);
        IOObjectRelease(service);
        return -1;
    }

    uint32_t dataSize = out.keyInfo.dataSize;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    outSize = sizeof(out);
    in.key = ((uint32_t)(uint8_t)key[0] << 24) | ((uint32_t)(uint8_t)key[1] << 16) |
             ((uint32_t)(uint8_t)key[2] << 8) | (uint8_t)key[3];
    in.keyInfo.dataSize = dataSize;
    in.data8 = 5; // kSMCReadKey
    kr = IOConnectCallStructMethod(conn, 2, &in, sizeof(in), &out, &outSize);
    IOServiceClose(conn);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS || out.result != 0 || out.status != 0) return -1;

    float watts = 0;
    memcpy(&watts, out.bytes, sizeof(watts));
    if (!isfinite(watts) || watts <= 0.05f || watts > 1000.0f) return -1;
    *value = (double)watts;
    return 0;
}
