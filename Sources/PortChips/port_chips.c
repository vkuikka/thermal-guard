#include "port_chips.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include "AppleHPMLib.h"

// Each "AppleHPM" service (AppleHPMIECS on Intel) has two chips, at addresses 0 and 1. The register numbers and the
// commands are from the TI TPS65982 host interface manual. ThunderboltPatcher (github.com/osy/ThunderboltPatcher) uses
// the same plugin.

enum { kMaxChips = 8, kRegData1 = 0x09, kRegStatus = 0x1A, kRegRxSourceCaps = 0x30, kRegRxSinkCaps = 0x31, kRegContract = 0x35, kRegPowerStatus = 0x3F };

static AppleHPMLib **buses[kMaxChips / 2];
static uint64_t chipAddress[kMaxChips];
static int chipBus[kMaxChips];
static int count = -1;

int port_chips_count(void) {
    if (count >= 0) return count;
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleHPM"), &it) != KERN_SUCCESS) return -1;
    int n = 0, bus = 0;
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        IOCFPlugInInterface **plug = NULL;
        SInt32 score;
        AppleHPMLib **lib = NULL;
        if (bus < kMaxChips / 2
            && IOCreatePlugInInterfaceForService(s, kAppleHPMLibType, kIOCFPlugInInterfaceID, &plug, &score) == kIOReturnSuccess
            && (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kAppleHPMLibInterface), (LPVOID)&lib) == S_OK) {
            buses[bus] = lib;
            for (uint64_t a = 0; a < 2; a++) {
                chipBus[n] = bus;
                chipAddress[n] = a;
                n++;
            }
            bus++;
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    if (n == 0) return -2;  // no chips, or not root
    count = n;
    return count;
}

static int readRegister(int i, uint8_t reg, uint8_t *buffer, uint64_t size) {
    AppleHPMLib **d = buses[chipBus[i]];
    uint64_t length = 0;
    return (*d)->Read(d, chipAddress[i], reg, buffer, size, 0, &length) == kIOReturnSuccess && length > 0 ? 0 : -1;
}

// Reads a list of power options. Byte 0 has the count in bits 0 to 2, then 4 bytes for each option, low byte first.
// Returns the count.
static uint8_t readCaps(int index, uint8_t reg, uint32_t pdos[7]) {
    uint8_t caps[64] = {0};
    if (readRegister(index, reg, caps, sizeof caps)) return 0;
    int n = caps[0] & 7;
    if (n > 7) n = 7;
    for (int i = 0; i < n; i++) {
        const uint8_t *b = caps + 1 + 4 * i;
        pdos[i] = b[0] | b[1] << 8 | b[2] << 16 | (uint32_t)b[3] << 24;
    }
    return (uint8_t)n;
}

int port_chip_status(int index, PortStatus *out) {
    if (index < 0 || index >= port_chips_count()) return -1;
    uint8_t status[64] = {0}, power[64] = {0};
    if (readRegister(index, kRegStatus, status, sizeof status) || readRegister(index, kRegPowerStatus, power, sizeof power)) return -1;
    out->plugPresent = status[0] & 1;
    out->connection = (status[0] >> 1) & 7;
    out->macIsSource = (status[0] >> 5) & 1;
    out->macIsHost = (status[0] >> 6) & 1;
    out->powerConnected = power[0] & 1;
    out->typeCCurrent = (power[0] >> 2) & 3;
    out->sourcePdoCount = readCaps(index, kRegRxSourceCaps, out->sourcePdos);
    out->sinkPdoCount = readCaps(index, kRegRxSinkCaps, out->sinkPdos);
    // 4 bytes of the request, then 4 bytes of the chosen option, low byte first. On an i5-1038NG7 with a 20 W power
    // bank the request was 0x37829CA7, which the I/O Registry also shows as "PortControllerActiveContractRdo".
    uint8_t contract[64] = {0};
    out->contractRdo = out->contractPdo = 0;
    if (readRegister(index, kRegContract, contract, sizeof contract) == 0) {
        out->contractRdo = contract[0] | contract[1] << 8 | contract[2] << 16 | (uint32_t)contract[3] << 24;
        out->contractPdo = contract[4] | contract[5] << 8 | contract[6] << 16 | (uint32_t)contract[7] << 24;
    }
    return 0;
}

int port_chip_swap_power(int index, bool toSource) {
    if (index < 0 || index >= port_chips_count()) return -1;
    AppleHPMLib **d = buses[chipBus[index]];
    uint64_t a = chipAddress[index];
    uint8_t data[64] = {0};
    if ((*d)->Write(d, a, kRegData1, data, 16, 0) != kIOReturnSuccess) return -1;
    uint32_t command = toSource ? 'SWSr' : 'SWSk';
    if ((*d)->Command(d, a, command, 0) != kIOReturnSuccess) return -1;
    if (readRegister(index, kRegData1, data, sizeof data)) return -1;
    return data[0] & 0x0F;
}
