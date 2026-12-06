#ifndef HID_SENSORS_H
#define HID_SENSORS_H

#include <stdint.h>
#include <stdbool.h>

// A temperature sensor that macOS lists with a name of its own, for example "PMU tdie1" or "NAND CH0 temp".
// On Apple silicon the SMC publishes these sensors as HID services. They are not SMC keys.
typedef struct {
    char name[64];
    uint32_t location;    // "LocationID": four characters, for example "TP1b"
    uint64_t registryID;
    double celsius;
    bool hasValue;
} HIDTemperature;

// Reads up to `max` sensors into `out` and returns how many there are. Not thread-safe: call it from one queue.
int hid_temperatures(HIDTemperature *out, int max);

#endif
