#ifndef PORT_CHIPS_H
#define PORT_CHIPS_H

#include <stdbool.h>
#include <stdint.h>

// Access to the chips of the USB-C ports on Intel Macs with Thunderbolt 3 (Apple CD3217, based on the TI TPS6598x),
// through AppleHPMLib, a private plugin of macOS. Both reading and commands need root.

typedef struct {
    bool plugPresent;
    uint8_t connection;     // 0: none, 6: connected, 7: connected with a powered cable. See the TPS6598x manual.
    bool powerConnected;
    bool macIsSource;       // true while the Mac gives power on this port
    bool macIsHost;         // true while the Mac is the USB host (data role)
    uint8_t typeCCurrent;   // 0: USB default, 1: 1.5 A, 2: 3 A, 3: a USB Power Delivery contract
    uint8_t sourcePdoCount; // the power options that the other device offers, as USB Power Delivery objects
    uint32_t sourcePdos[7];
    uint8_t sinkPdoCount;   // the power options that the other device takes, when it takes power from the Mac
    uint32_t sinkPdos[7];
    uint32_t contractRdo;   // the request that the sink sent, and the power option that it chose. 0 without a contract.
    uint32_t contractPdo;
} PortStatus;

// The number of port chips, or a negative error. Opens them the first time.
int port_chips_count(void);
// Returns 0 on success.
int port_chip_status(int index, PortStatus *out);
// Asks the chip to swap the power role: to source (the Mac gives power) or to sink (the Mac takes power).
// Returns the result that the chip gives: 0 on success, a positive number when the chip or the other device refused,
// and a negative number when the call failed.
int port_chip_swap_power(int index, bool toSource);

#endif
