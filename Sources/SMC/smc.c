#include "smc.h"
#include <IOKit/IOKitLib.h>
#include <string.h>

#define KERNEL_INDEX_SMC 2
#define CMD_READ_BYTES 5
#define CMD_WRITE_BYTES 6
#define CMD_READ_INDEX 8
#define CMD_READ_KEYINFO 9

typedef struct {
    char major, minor, build, reserved;
    uint16_t release;
} SMCVers;

typedef struct {
    uint16_t version, length;
    uint32_t cpuPLimit, gpuPLimit, memPLimit;
} SMCPLimit;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} SMCKeyInfo;

typedef struct {
    uint32_t key;
    SMCVers vers;
    SMCPLimit pLimitData;
    SMCKeyInfo keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData;

static io_connect_t conn = 0;

static uint32_t str_to_key(const char *s) {
    return ((uint32_t)(uint8_t)s[0] << 24) | ((uint32_t)(uint8_t)s[1] << 16) |
           ((uint32_t)(uint8_t)s[2] << 8) | (uint32_t)(uint8_t)s[3];
}

static void key_to_str(uint32_t k, char out[5]) {
    out[0] = (char)(k >> 24); out[1] = (char)(k >> 16);
    out[2] = (char)(k >> 8);  out[3] = (char)k; out[4] = 0;
}

static int call(SMCKeyData *in, SMCKeyData *out) {
    size_t outSize = sizeof(SMCKeyData);
    kern_return_t r = IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, in, sizeof(SMCKeyData), out, &outSize);
    if (r != kIOReturnSuccess) return -1;
    if (out->result != 0) return -2;
    return 0;
}

int smc_open(void) {
    if (conn) return 0;
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) return -1;
    kern_return_t r = IOServiceOpen(svc, mach_task_self(), 0, &conn);
    IOObjectRelease(svc);
    return r == kIOReturnSuccess ? 0 : -1;
}

void smc_close(void) {
    if (conn) { IOServiceClose(conn); conn = 0; }
}

// Key info (size and type) does not change. The code reads it once per key.
// On Apple silicon the app reads about 100 keys.
#define INFO_CACHE_SIZE 256
static uint32_t cached_keys[INFO_CACHE_SIZE];
static SMCKeyInfo cached_info[INFO_CACHE_SIZE];
static int cached_count = 0;

static int key_info(uint32_t key, SMCKeyInfo *info) {
    for (int i = 0; i < cached_count; i++) {
        if (cached_keys[i] == key) { *info = cached_info[i]; return 0; }
    }
    SMCKeyData in = {0}, out = {0};
    in.key = key;
    in.data8 = CMD_READ_KEYINFO;
    if (call(&in, &out) != 0) return -1;
    *info = out.keyInfo;
    if (cached_count < INFO_CACHE_SIZE) {
        cached_keys[cached_count] = key;
        cached_info[cached_count] = out.keyInfo;
        cached_count++;
    }
    return 0;
}

int smc_read(const char *key, SMCValue *v) {
    if (smc_open() != 0) return -1;
    memset(v, 0, sizeof(*v));
    uint32_t k = str_to_key(key);
    SMCKeyInfo info;
    if (key_info(k, &info) != 0) return -1;
    SMCKeyData in = {0}, out = {0};
    in.key = k;
    in.keyInfo.dataSize = info.dataSize;
    in.data8 = CMD_READ_BYTES;
    if (call(&in, &out) != 0) return -1;
    v->size = info.dataSize > 32 ? 32 : info.dataSize;
    key_to_str(info.dataType, v->type);
    memcpy(v->bytes, out.bytes, v->size);
    return 0;
}

int smc_write(const char *key, const uint8_t *bytes, uint32_t size) {
    if (smc_open() != 0) return -1;
    uint32_t k = str_to_key(key);
    SMCKeyInfo info;
    if (key_info(k, &info) != 0) return -1;
    if (info.dataSize != size || size > 32) return -3;
    SMCKeyData in = {0}, out = {0};
    in.key = k;
    in.data8 = CMD_WRITE_BYTES;
    in.keyInfo.dataSize = size;
    memcpy(in.bytes, bytes, size);
    return call(&in, &out);
}

uint32_t smc_key_count(void) {
    SMCValue v;
    if (smc_read("#KEY", &v) != 0 || v.size < 4) return 0;
    return ((uint32_t)v.bytes[0] << 24) | ((uint32_t)v.bytes[1] << 16) | ((uint32_t)v.bytes[2] << 8) | v.bytes[3];
}

int smc_key_at(uint32_t index, char out[5]) {
    if (smc_open() != 0) return -1;
    SMCKeyData in = {0}, o = {0};
    in.data8 = CMD_READ_INDEX;
    in.data32 = index;
    if (call(&in, &o) != 0) return -1;
    key_to_str(o.key, out);
    return 0;
}

bool smc_value_to_double(const SMCValue *v, double *out) {
    const uint8_t *b = v->bytes;
    if (strcmp(v->type, "sp78") == 0 && v->size == 2) {
        *out = (int16_t)((b[0] << 8) | b[1]) / 256.0; return true;
    }
    if (strcmp(v->type, "fpe2") == 0 && v->size == 2) {
        *out = ((b[0] << 8) | b[1]) / 4.0; return true;
    }
    if (strcmp(v->type, "flt ") == 0 && v->size == 4) {
        float f; memcpy(&f, b, 4); *out = f; return true;  // little-endian on Intel and Apple silicon
    }
    if (strcmp(v->type, "ui8 ") == 0 && v->size == 1) { *out = b[0]; return true; }
    if (strcmp(v->type, "ui16") == 0 && v->size == 2) { *out = (b[0] << 8) | b[1]; return true; }
    if (strcmp(v->type, "ui32") == 0 && v->size == 4) {
        *out = ((uint32_t)b[0] << 24) | ((uint32_t)b[1] << 16) | ((uint32_t)b[2] << 8) | b[3]; return true;
    }
    return false;
}
