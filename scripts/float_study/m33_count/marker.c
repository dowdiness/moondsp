#include <stdint.h>

// The host's marker does nothing; on Cortex-M33 voice-m33-count.py links its
// own, at whose address the emulator counts.
void fv_marker(int32_t block) { (void)block; }
