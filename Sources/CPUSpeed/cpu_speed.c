#include "cpu_speed.h"
#include <stdint.h>
#include <mach/mach_time.h>
#include <IOKit/pwr_mgt/IOPM.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <CoreFoundation/CoreFoundation.h>

// One add of 1 to a register. Intel and Apple silicon cores do one such add per clock cycle.
#if defined(__x86_64__)
#define ADD "add $1, %0\n\t"
#elif defined(__aarch64__)
#define ADD "add %0, %0, #1\n\t"
#else
#error "Unsupported CPU"
#endif
#define ADD5 ADD ADD ADD ADD ADD

double cpu_measure_ghz(void) {
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    double best = 0;
    // An idle core needs a few milliseconds to reach full speed. The code uses the best of many short runs.
    // 64 runs take about 8 ms.
    for (int run = 0; run < 64; run++) {
        uint64_t x = 0, n = 20000;
        uint64_t t0 = mach_absolute_time();
        for (uint64_t i = 0; i < n; i++) {
            __asm__ volatile(ADD5 ADD5 ADD5 ADD5 : "+r"(x));
        }
        double ns = (double)(mach_absolute_time() - t0) * tb.numer / tb.denom;
        double ghz = (double)(n * 20) / ns;
        if (ghz > best) best = ghz;
    }
    return best;
}

int cpu_macos_speed_limit(void) {
    CFDictionaryRef d = NULL;
    if (IOPMCopyCPUPowerStatus(&d) != kIOReturnSuccess || !d) return -1;
    int limit = -1;
    CFNumberRef n = CFDictionaryGetValue(d, CFSTR(kIOPMCPUPowerLimitProcessorSpeedKey));
    if (n) CFNumberGetValue(n, kCFNumberIntType, &limit);
    CFRelease(d);
    return limit;
}
