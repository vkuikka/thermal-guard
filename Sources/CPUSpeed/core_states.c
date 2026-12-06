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
static int steps;

// True for a channel of the fastest cores. macOS names them PCPU on all Apple silicon chips so far: "PCPU000" on
// an M2 Pro and "PACC0_PCPU0" on an M6.
static bool fastest(CFDictionaryRef ch) {
    CFStringRef name = IOReportChannelGetChannelName(ch);
    return name && CFStringFind(name, CFSTR("PCPU"), 0).location != kCFNotFound;
}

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
    if (sub) return steps;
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
        if (fastest(c)) { steps = IOReportStateGetCount(c) - first_step(c); break; }
    }
    return steps;
}

int core_states_read(int64_t *ticks, int count) {
    if (!sub || !last) return -1;
    CFDictionaryRef now = IOReportCreateSamples(sub, subbed, NULL);
    if (!now) return -1;
    CFDictionaryRef delta = IOReportCreateSamplesDelta(last, now, NULL);
    CFRelease(last);
    last = now;
    if (!delta) return -1;
    memset(ticks, 0, sizeof(int64_t) * count);
    CFArrayRef a = channels(delta);
    for (CFIndex i = 0; a && i < CFArrayGetCount(a); i++) {
        CFDictionaryRef c = CFArrayGetValueAtIndex(a, i);
        if (!fastest(c)) continue;
        int first = first_step(c), n = IOReportStateGetCount(c);
        for (int j = first; j < n && j - first < count; j++) ticks[j - first] += IOReportStateGetResidency(c, j);
    }
    CFRelease(delta);
    return 0;
}
