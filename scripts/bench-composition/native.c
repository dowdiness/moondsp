// Reuse the bench-stereo glibc counters and monotonic clock.
#include "bench.h"
#include <stdint.h>
#include <string.h>

#ifndef OUTPUT_CHANNELS
#define OUTPUT_CHANNELS 1
#endif

int32_t construct(void);
int32_t restart(void);
int32_t play(int, int, int);
uint32_t fingerprint(void);
uint32_t sample_bits(int);

enum { frames = BENCH_FRAMES };

int main(int argc, char **argv) {
  if (argc == 2 && strcmp(argv[1], "--construct") == 0) {
    moonbit_init();
    double start = us();
    construct();
    printf("%.6f\n", us() - start);
    return 0;
  }
  if (argc != 5) return 1;
  const int size = atoi(argv[1]);
  if (size != 1 && size != 64 && size != 128 && size != 256) return 1;
  moonbit_init();
#ifdef COUNT
  long base = live;
  calls = 0;
  construct();
  long setup = calls, bytes = live - base;
  calls = 0;
  play(0, frames, size);
  long cold = calls;
  uint32_t hash = fingerprint();
  calls = 0;
  restart();
  long reset = calls;
  calls = 0;
  play(0, frames, size);
  long warm = calls;
  if (fingerprint() != hash) return 2;
  printf("%ld %ld %ld %ld %ld %u\n", setup, bytes, cold, reset, warm, hash);
#else
  const int warm = atoi(argv[2]), runs = atoi(argv[3]);
  const int blocks = frames / size;
  // Keep the diagnostic single-frame trace small. Still check every sample.
  const int observed = size == 1 ? 16384 : blocks;
  double sweeps[runs], times[observed];
  construct();
  uint32_t hash = 0;
  for (int i = -warm; i < runs; i++) {
    restart();
    double start = us();
    play(0, frames, size);
    double elapsed = us() - start;
    if (i >= 0) sweeps[i] = elapsed / blocks;
    uint32_t h = fingerprint();
    if (i > -warm && h != hash) return 2;
    hash = h;
  }
  // Match the two extra single-call warmups in the Wasm host.
  for (int pass = 0; pass < 3; pass++) {
    restart();
    for (int i = 0; i < observed; i++) {
      double start = us();
      play(i * size, (i + 1) * size, size);
      times[i] = us() - start;
    }
    if (observed < blocks) play(observed * size, frames, size);
    if (fingerprint() != hash) return 2;
  }
  FILE *out = fopen(argv[4], "wb");
  if (!out) return 3;
  for (int i = 0; i < frames * OUTPUT_CHANNELS; i++) {
    uint32_t bits = sample_bits(i);
    if (fwrite(&bits, sizeof(bits), 1, out) != 1) return 3;
  }
  if (fclose(out)) return 3;
  printf("%u", hash);
  for (int i = 0; i < runs; i++) printf(" %.9f", sweeps[i]);
  for (int i = 0; i < observed; i++) printf(" %.6f", times[i]);
  putchar('\n');
#endif
}
