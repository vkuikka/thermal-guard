#include "cpu_speed.h"
#include "ioreport.h"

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

int energy_open(void) {
    if (sub) return 1;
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
