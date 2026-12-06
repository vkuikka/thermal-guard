#ifndef SMC_H
#define SMC_H

#include <stdint.h>
#include <stdbool.h>
#include <notify.h>  // re-exported for thermal pressure level
#include "hid_sensors.h"

// Access to the Apple System Management Controller on Intel Macs and Macs with Apple silicon.
// Reading works as a normal user. Writing needs root.

typedef struct {
    uint32_t size;
    char type[5];   // four-char type code, e.g. "sp78", "flt ", "fpe2", "ui8 "
    uint8_t bytes[32];
} SMCValue;

int smc_open(void);    // returns 0 on success
void smc_close(void);
int smc_read(const char *key, SMCValue *out);         // returns 0 on success
int smc_write(const char *key, const uint8_t *bytes, uint32_t size);
uint32_t smc_key_count(void);
int smc_key_at(uint32_t index, char out[5]);

// Decodes common numeric types. Returns false for unknown types.
bool smc_value_to_double(const SMCValue *v, double *out);

#endif
