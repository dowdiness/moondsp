#include <malloc.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifndef OUTPUT_CHANNELS
#define OUTPUT_CHANNELS 1
#endif

void moonbit_init(void);
int32_t construct(void);
int32_t restart(void);
int32_t play(int, int, int);
uint32_t fingerprint(void);
uint32_t sample_bits(int);

enum { frames = BENCH_FRAMES };

// GNU ld wraps references in the generated code and statically linked runtime.
// Live bytes are glibc usable sizes, not requested sizes or process RSS.
static long calls, live;
#ifdef COUNT
void *__real_malloc(size_t);
void *__real_calloc(size_t, size_t);
void *__real_realloc(void *, size_t);
void __real_free(void *);

static void *record(void *p) {
  ++calls;
  live += malloc_usable_size(p);
  return p;
}
void *__wrap_malloc(size_t n) { return record(__real_malloc(n)); }
void *__wrap_calloc(size_t n, size_t s) { return record(__real_calloc(n, s)); }
void *__wrap_realloc(void *p, size_t n) {
  live -= malloc_usable_size(p);
  return record(__real_realloc(p, n));
}
void __wrap_free(void *p) {
  live -= malloc_usable_size(p);
  __real_free(p);
}
#endif

static double us(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e6 + t.tv_nsec / 1e3;
}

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
