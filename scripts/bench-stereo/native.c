#include <malloc.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

void moonbit_init(void);
void prepare(int, double);
double render(int);
void clear_pool(void);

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
  if (argc != 6) return 1;
  int voices = atoi(argv[1]), runs = atoi(argv[3]);
  int warm = atoi(argv[4]), blocks = atoi(argv[5]);
  double speed = atof(argv[2]);
  moonbit_init();
  for (int n = 0; n < runs; n++) {
    long before = live;
    calls = 0;
    double start = us();
    prepare(voices, speed);
    double init = us() - start;
    long setup = calls, bytes = live - before;
    render(warm);
    calls = 0;
    start = us();
    double sum = render(blocks);
    double elapsed = us() - start;
    printf("%f %f %ld %ld %ld %.17g\n", init, elapsed / blocks, setup, calls, bytes, sum);
    clear_pool();
  }
}
