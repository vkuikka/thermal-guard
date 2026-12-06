#ifndef CPU_SPEED_H
#define CPU_SPEED_H

#include <stdint.h>

// Measures the clock speed that one CPU core reaches right now, in GHz.
// It runs a short loop of dependent adds (about 8 ms). Each add takes one clock cycle.
// When the Mac is hot, the CPU cannot reach its top speed and the result is lower.
double cpu_measure_ghz(void);

// Speed limit that macOS sets on the CPU, in percent (100 means no limit). Returns -1 if unknown.
int cpu_macos_speed_limit(void);

// Apple silicon only. macOS counts how long the cores spend at each speed step (IOReport, group "CPU Stats").
// These read the counts of the fastest cores. The caller must not call them from two threads at once.

// Starts the counting. Returns the number of speed steps of the fastest cores, or 0 if macOS has no counts.
int core_states_open(void);

// The number of speed steps of the efficiency cores, or 0 if the chip has none. Call it after core_states_open.
int core_states_efficiency_steps(void);

// Fills `fast` with the time that the fastest cores together spent at each speed step since the last call, slowest
// step first, and `eff` with the same for the efficiency cores. Time when the cores are idle or off is not counted.
// Returns 0 on success.
int core_states_read(int64_t *fast, int fast_count, int64_t *eff, int eff_count);

#endif
