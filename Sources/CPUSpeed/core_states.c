#include "cpu_speed.h"
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>

// IOReport is a private macOS library. Activity Monitor, powermetrics and tools like macmon read it.
typedef struct IOReportSubscription *IOReportSubscriptionRef;
CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
IOReportSubscriptionRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
int32_t IOReportStateGetCount(CFDictionaryRef);
CFStringRef IOReportStateGetNameForIndex(CFDictionaryRef, int32_t);
int64_t IOReportStateGetResidency(CFDictionaryRef, int32_t);

static IOReportSubscriptionRef sub;
static CFMutableDictionaryRef subbed;
static CFDictionaryRef last;
static int fast_steps, efficiency_steps;

static bool named(CFDictionaryRef ch, CFStringRef part) {
    CFStringRef name = IOReportChannelGetChannelName(ch);
    return name && CFStringFind(name, part, 0).location != kCFNotFound;
}

// macOS names the channels of the fastest cores PCPU and of the efficiency cores ECPU on all Apple silicon chips so
// far: "PCPU000" on an M2 Pro and "PACC0_PCPU0" on an M6.
static bool fastest(CFDictionaryRef ch) { return named(ch, CFSTR("PCPU")); }
static bool efficiency(CFDictionaryRef ch) { return named(ch, CFSTR("ECPU")); }

// Index of the first speed step. The states before it are DOWN, IDLE or OFF.
static int first_step(CFDictionaryRef ch) {
    int n = IOReportStateGetCount(ch);
    for (int i = 0; i < n; i++) {
        CFStringRef s = IOReportStateGetNameForIndex(ch, i);
        if (!s) continue;
        if (CFStringCompare(s, CFSTR("DOWN"), 0) && CFStringCompare(s, CFSTR("IDLE"), 0) && CFStringCompare(s, CFSTR("OFF"), 0)) return i;
    }
    return n;
}

static CFArrayRef channels(CFDictionaryRef sample) {
    return sample ? CFDictionaryGetValue(sample, CFSTR("IOReportChannels")) : NULL;
}

int core_states_open(void) {
    if (sub) return fast_steps;
    CFDictionaryRef ch = IOReportCopyChannelsInGroup(CFSTR("CPU Stats"), CFSTR("CPU Core Performance States"), 0, 0, 0);
    if (!ch) return 0;
    CFMutableDictionaryRef want = CFDictionaryCreateMutableCopy(NULL, 0, ch);
    CFRelease(ch);
    sub = IOReportCreateSubscription(NULL, want, &subbed, 0, NULL);
    CFRelease(want);
    if (!sub || !subbed) { sub = NULL; return 0; }
    last = IOReportCreateSamples(sub, subbed, NULL);
    CFArrayRef a = channels(last);
    for (CFIndex i = 0; a && i < CFArrayGetCount(a); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(a, i);
        int steps = IOReportStateGetCount(c) - first_step(c);
        if (fastest(c) && !fast_steps) fast_steps = steps;
        if (efficiency(c) && !efficiency_steps) efficiency_steps = steps;
    }
    return fast_steps;
}

int core_states_efficiency_steps(void) { return efficiency_steps; }

// Adds the time per step of the channels that `match` picks to `ticks`.
static void add(CFArrayRef a, bool (*match)(CFDictionaryRef), int64_t *ticks, int count) {
    memset(ticks, 0, sizeof(int64_t) * count);
    for (CFIndex i = 0; a && i < CFArrayGetCount(a); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(a, i);
        if (!match(c)) continue;
        int first = first_step(c), n = IOReportStateGetCount(c);
        for (int j = first; j < n && j - first < count; j++) ticks[j - first] += IOReportStateGetResidency(c, j);
    }
}

int core_states_read(int64_t *fast, int fast_count, int64_t *eff, int eff_count) {
    if (!sub || !last) return -1;
    CFDictionaryRef now = IOReportCreateSamples(sub, subbed, NULL);
    if (!now) return -1;
    CFDictionaryRef delta = IOReportCreateSamplesDelta(last, now, NULL);
    CFRelease(last);
    last = now;
    if (!delta) return -1;
    add(channels(delta), fastest, fast, fast_count);
    add(channels(delta), efficiency, eff, eff_count);
    CFRelease(delta);
    return 0;
}
