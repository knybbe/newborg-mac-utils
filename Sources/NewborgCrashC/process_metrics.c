// Newborg Mac Utils — MIT licensed.
// Process memory figures for the hidden --perf-probe flag. In C because Swift 6 rejects
// references to the mutable C global `mach_task_self_`.

#include "NewborgCrashC.h"

#include <stddef.h>

#if defined(__APPLE__)
#include <mach/mach.h>

int nmu_task_memory(uint64_t *resident, uint64_t *footprint) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    if (kr != KERN_SUCCESS) return -1;
    if (resident != NULL) *resident = info.resident_size;
    if (footprint != NULL) *footprint = info.phys_footprint;
    return 0;
}
#else
int nmu_task_memory(uint64_t *resident, uint64_t *footprint) {
    if (resident != NULL) *resident = 0;
    if (footprint != NULL) *footprint = 0;
    return -1;
}
#endif
