#ifndef CPU_SPEED_H
#define CPU_SPEED_H

// Measures the clock speed that one CPU core reaches right now, in GHz.
// It runs a short loop of dependent adds (about 8 ms). Each add takes one clock cycle.
// When the Mac is hot, the CPU cannot reach its top speed and the result is lower.
double cpu_measure_ghz(void);

// Speed limit that macOS sets on the CPU, in percent (100 means no limit). Returns -1 if unknown.
int cpu_macos_speed_limit(void);

#endif
