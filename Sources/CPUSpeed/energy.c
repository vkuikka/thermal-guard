#include "cpu_speed.h"
#include "ioreport.h"
#include <stdbool.h>
#include <string.h>

static IOReportSubscriptionRef sub;
static CFMutableDictionaryRef subbed;
static CFDictionaryRef last;

// The part that a channel counts, or -1. An M2 Pro names them "CPU Energy", "GPU Energy", "DRAM0" and "ANE0", and
// macmon reads the same names on the other chips.
static int part(CFDictionaryRef ch) {
    CFStringRef name = IOReportChannelGetChannelName(ch);
    if (!name) return -1;
    if (CFStringCompare(name, CFSTR("CPU Energy"), 0) == kCFCompareEqualTo) return ENERGY_CPU;
    if (CFStringCompare(name, CFSTR("GPU Energy"), 0) == kCFCompareEqualTo) return ENERGY_GPU;
    if (CFStringHasPrefix(name, CFSTR("DRAM"))) return ENERGY_MEMORY;
    if (CFStringHasPrefix(name, CFSTR("ANE"))) return ENERGY_NEURAL;
    return -1;
}

// Each channel has its own unit: "CPU Energy" counts millijoules and "GPU Energy" nanojoules.
static double joules_per_count(CFDictionaryRef ch) {
    CFStringRef u = IOReportChannelGetUnitLabel(ch);
    if (!u) return 0;
    if (CFStringCompare(u, CFSTR("mJ"), 0) == kCFCompareEqualTo) return 1e-3;
    if (CFStringCompare(u, CFSTR("uJ"), 0) == kCFCompareEqualTo) return 1e-6;
    if (CFStringCompare(u, CFSTR("nJ"), 0) == kCFCompareEqualTo) return 1e-9;
    return 0;
}

static int apple_open(void);

// On Intel the chip has energy counters of its own (RAPL), and macOS publishes them in IOReport, group
// "pmtelemetry_cpu", subgroup "msr". The values are the raw 32-bit counters, so the code takes the difference itself.
// MSR_IA32_PKG_POWER_SKU_UNIT has the unit in bits 8 to 12: one count is 1/2^n joules (n = 14 on an i5-1038NG7).
// The PP1 counter is the graphics. The DDR counter reads 0 on an i5-1038NG7.
enum { INTEL_PACKAGE, INTEL_GRAPHICS, INTEL_UNIT, INTEL_COUNTERS };
static const CFStringRef intelNames[INTEL_COUNTERS] = {
    CFSTR("MSR_IA32_PKG_ENERGY_STATUS"), CFSTR("MSR_IA32_PP1_ENERGY_STATUS"), CFSTR("MSR_IA32_PKG_POWER_SKU_UNIT"),
};
static bool intel;
static int64_t intelLast[INTEL_COUNTERS];

static int intel_counter(CFDictionaryRef ch) {
    CFStringRef name = IOReportChannelGetChannelName(ch);
    for (int i = 0; name && i < INTEL_COUNTERS; i++) {
        if (CFStringCompare(name, intelNames[i], 0) == kCFCompareEqualTo) return i;
    }
    return -1;
}

// Reads the raw counters. Returns 0 when all were found.
static int intel_sample(int64_t values[INTEL_COUNTERS]) {
    CFDictionaryRef now = IOReportCreateSamples(sub, subbed, NULL);
    if (!now) return -1;
    int found = 0;
    CFArrayRef a = CFDictionaryGetValue(now, CFSTR("IOReportChannels"));
    for (CFIndex i = 0; a && i < CFArrayGetCount(a); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(a, i);
        int k = intel_counter(c);
        if (k < 0) continue;
        values[k] = IOReportSimpleGetIntegerValue(c, 0);
        found |= 1 << k;
    }
    CFRelease(now);
    return found == (1 << INTEL_COUNTERS) - 1 ? 0 : -1;
}

static int intel_open(void) {
    CFDictionaryRef group = IOReportCopyChannelsInGroup(CFSTR("pmtelemetry_cpu"), CFSTR("msr"), 0, 0, 0);
    if (!group) return 0;
    CFArrayRef all = CFDictionaryGetValue(group, CFSTR("IOReportChannels"));
    CFMutableArrayRef some = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; all && i < CFArrayGetCount(all); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(all, i);
        if (intel_counter(c) >= 0) CFArrayAppendValue(some, c);
    }
    CFMutableDictionaryRef want = CFDictionaryCreateMutableCopy(NULL, 0, group);
    CFRelease(group);
    CFDictionarySetValue(want, CFSTR("IOReportChannels"), some);
    CFIndex count = CFArrayGetCount(some);
    CFRelease(some);
    if (count != INTEL_COUNTERS) { CFRelease(want); return 0; }
    sub = IOReportCreateSubscription(NULL, want, &subbed, 0, NULL);
    CFRelease(want);
    if (!sub || !subbed || intel_sample(intelLast) != 0) { sub = NULL; return 0; }
    intel = true;
    return 1;
}

static int intel_read(double *joules) {
    int64_t now[INTEL_COUNTERS];
    if (intel_sample(now) != 0) return -1;
    double unit = 1.0 / (double)(1ull << ((now[INTEL_UNIT] >> 8) & 0x1F));
    double used[2];
    for (int k = INTEL_PACKAGE; k <= INTEL_GRAPHICS; k++) {
        // The counters are 32 bits. At 14 W they go around about every 5 hours.
        int64_t d = (now[k] - intelLast[k]) & 0xFFFFFFFF;
        used[k] = (double)d * unit;
    }
    memcpy(intelLast, now, sizeof intelLast);
    for (int i = 0; i < ENERGY_PARTS; i++) joules[i] = -1;
    // The package counts the cores, the graphics and the rest of the chip. The CPU is the package without the graphics.
    joules[ENERGY_GPU] = used[INTEL_GRAPHICS];
    joules[ENERGY_CPU] = used[INTEL_PACKAGE] > used[INTEL_GRAPHICS] ? used[INTEL_PACKAGE] - used[INTEL_GRAPHICS] : 0;
    return 0;
}

int energy_open(void) {
    if (sub) return 1;
    // An Intel Mac has the group "Energy Model" too, without the channels of the parts.
    return apple_open() || intel_open();
}

static int apple_open(void) {
    CFDictionaryRef group = IOReportCopyChannelsInGroup(CFSTR("Energy Model"), NULL, 0, 0, 0);
    if (!group) return 0;
    // The group has about 200 channels. The app subscribes only to the few it shows, so a sample costs less.
    CFArrayRef all = CFDictionaryGetValue(group, CFSTR("IOReportChannels"));
    CFMutableArrayRef some = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; all && i < CFArrayGetCount(all); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(all, i);
        if (part(c) >= 0) CFArrayAppendValue(some, c);
    }
    CFMutableDictionaryRef want = CFDictionaryCreateMutableCopy(NULL, 0, group);
    CFRelease(group);
    CFDictionarySetValue(want, CFSTR("IOReportChannels"), some);
    CFIndex count = CFArrayGetCount(some);
    CFRelease(some);
    if (count == 0) { CFRelease(want); return 0; }
    sub = IOReportCreateSubscription(NULL, want, &subbed, 0, NULL);
    CFRelease(want);
    if (!sub || !subbed) { sub = NULL; return 0; }
    last = IOReportCreateSamples(sub, subbed, NULL);
    return last != NULL;
}

int energy_read(double *joules) {
    if (intel) return intel_read(joules);
    if (!sub || !last) return -1;
    CFDictionaryRef now = IOReportCreateSamples(sub, subbed, NULL);
    if (!now) return -1;
    CFDictionaryRef delta = IOReportCreateSamplesDelta(last, now, NULL);
    CFRelease(last);
    last = now;
    if (!delta) return -1;
    for (int i = 0; i < ENERGY_PARTS; i++) joules[i] = -1;
    CFArrayRef a = CFDictionaryGetValue(delta, CFSTR("IOReportChannels"));
    for (CFIndex i = 0; a && i < CFArrayGetCount(a); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(a, i);
        int p = part(c);
        if (p < 0) continue;
        if (joules[p] < 0) joules[p] = 0;
        joules[p] += (double)IOReportSimpleGetIntegerValue(c, 0) * joules_per_count(c);
    }
    CFRelease(delta);
    return 0;
}
