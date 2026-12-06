#include "hid_sensors.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hidsystem/IOHIDEventSystemClient.h>
#include <IOKit/hidsystem/IOHIDServiceClient.h>
#include <string.h>

// Private IOKit functions. Apple does not document them. Other sensor tools use them to read the same sensors.
typedef struct __IOHIDEvent *IOHIDEventRef;
IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef service, int64_t type, int32_t options, int64_t timestamp);
double IOHIDEventGetFloatValue(IOHIDEventRef event, int32_t field);

enum {
    kAppleVendorPage = 0xff00,
    kTemperatureUsage = 5,
    kTemperatureEvent = 15,
};

static IOHIDEventSystemClientRef client;

static CFNumberRef number(int value) { return CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &value); }

int hid_temperatures(HIDTemperature *out, int max) {
    if (!client) {
        client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
        if (!client) return 0;
        CFNumberRef page = number(kAppleVendorPage), usage = number(kTemperatureUsage);
        const void *keys[] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
        const void *values[] = {page, usage};
        CFDictionaryRef match = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
                                                   &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        IOHIDEventSystemClientSetMatching(client, match);
        CFRelease(match);
        CFRelease(page);
        CFRelease(usage);
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    if (!services) return 0;
    int count = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(services) && count < max; i++) {
        IOHIDServiceClientRef s = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        HIDTemperature *t = &out[count];
        memset(t, 0, sizeof *t);
        CFTypeRef name = IOHIDServiceClientCopyProperty(s, CFSTR("Product"));
        if (name && CFGetTypeID(name) == CFStringGetTypeID()) {
            CFStringGetCString(name, t->name, sizeof t->name, kCFStringEncodingUTF8);
        }
        if (name) CFRelease(name);
        CFTypeRef location = IOHIDServiceClientCopyProperty(s, CFSTR("LocationID"));
        if (location && CFGetTypeID(location) == CFNumberGetTypeID()) {
            int64_t l = 0;
            CFNumberGetValue(location, kCFNumberSInt64Type, &l);
            t->location = (uint32_t)l;
        }
        if (location) CFRelease(location);
        CFTypeRef id = IOHIDServiceClientGetRegistryID(s);
        if (id && CFGetTypeID(id) == CFNumberGetTypeID()) CFNumberGetValue(id, kCFNumberSInt64Type, &t->registryID);
        IOHIDEventRef event = IOHIDServiceClientCopyEvent(s, kTemperatureEvent, 0, 0);
        if (event) {
            t->celsius = IOHIDEventGetFloatValue(event, kTemperatureEvent << 16);
            t->hasValue = true;
            CFRelease(event);
        }
        count++;
    }
    CFRelease(services);
    return count;
}
