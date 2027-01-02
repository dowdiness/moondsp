#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

void moonbit_init(void);
void prepare_silent_pattern(void);
void prepare_ended_song(void);
void prepare_signal_tail(void);
void prepare_empty(void);
void prepare_paused(void);
void prepare_active_pattern(int32_t observe);
void prepare_active_song(int32_t observe);
void prepare_active_signal_pattern(int32_t observe);
void prepare_active_effects(int32_t observe);
void prepare_active_holds(int32_t observe);
void reset_observed(void);
int32_t observed_count(void);
int32_t observed_voice_count(void);
double render_player(int32_t blocks);

static volatile int counting = 0;
static volatile int in_wrap = 0;
static unsigned long long alloc_calls = 0;
static unsigned long long alloc_bytes = 0;

static void reset_counters(void) {
  alloc_calls = 0;
  alloc_bytes = 0;
}

static inline void record_alloc(size_t bytes) {
  if (counting && !in_wrap) {
    ++alloc_calls;
    alloc_bytes += (unsigned long long)bytes;
  }
}

#define WRAP_ALLOC_1(name)          \
  void *__real_##name(size_t);      \
  void *__wrap_##name(size_t n) {   \
    int was = in_wrap;              \
    record_alloc(n);                \
    in_wrap = 1;                    \
    void *p = __real_##name(n);     \
    in_wrap = was;                  \
    return p;                       \
  }

#define WRAP_CALLOC(name)                      \
  void *__real_##name(size_t, size_t);         \
  void *__wrap_##name(size_t n, size_t s) {    \
    int was = in_wrap;                         \
    record_alloc(n * s);                       \
    in_wrap = 1;                               \
    void *p = __real_##name(n, s);             \
    in_wrap = was;                             \
    return p;                                  \
  }

#define WRAP_REALLOC(name)                     \
  void *__real_##name(void *, size_t);         \
  void *__wrap_##name(void *p, size_t n) {     \
    int was = in_wrap;                         \
    record_alloc(n);                           \
    in_wrap = 1;                               \
    void *q = __real_##name(p, n);             \
    in_wrap = was;                             \
    return q;                                  \
  }

WRAP_ALLOC_1(malloc)
WRAP_CALLOC(calloc)
WRAP_REALLOC(realloc)
WRAP_ALLOC_1(mi_malloc)
WRAP_CALLOC(mi_calloc)
WRAP_REALLOC(mi_realloc)

static int run_simple(const char *name, void (*prep)(void), int32_t blocks, int expect_observed) {
  reset_counters();
  counting = 1;
  prep();
  counting = 0;
  unsigned long long setup_allocs = alloc_calls;
  unsigned long long setup_bytes = alloc_bytes;

  reset_observed();
  reset_counters();
  counting = 1;
  double result = render_player(blocks);
  counting = 0;
  unsigned long long steady_allocs = alloc_calls;
  unsigned long long steady_bytes = alloc_bytes;
  int32_t obs = observed_count();

  int ok = (setup_allocs > 0) && isfinite(result) && (steady_allocs == 0);
  if (expect_observed && obs <= 0) {
    ok = 0;
  }
  printf("%s %s: steady_allocs=%llu (%llu B) in %d blocks (setup=%llu allocs, %llu B, observed=%d)\n",
         ok ? "ok" : "FAIL", name, steady_allocs, steady_bytes, blocks,
         setup_allocs, setup_bytes, obs);
  return ok ? 0 : 1;
}

static int run_active(const char *name, void (*prep)(int32_t), int32_t blocks, int expect_observed) {
  reset_counters();
  counting = 1;
  prep(0);
  counting = 0;
  unsigned long long setup_off = alloc_calls;
  unsigned long long setup_off_bytes = alloc_bytes;

  reset_observed();
  reset_counters();
  counting = 1;
  double res_off = render_player(blocks);
  counting = 0;
  unsigned long long steady_off = alloc_calls;
  unsigned long long bytes_off = alloc_bytes;

  reset_counters();
  counting = 1;
  prep(1);
  counting = 0;
  unsigned long long setup_on = alloc_calls;
  unsigned long long setup_on_bytes = alloc_bytes;

  reset_observed();
  reset_counters();
  counting = 1;
  double res_on = render_player(blocks);
  counting = 0;
  unsigned long long steady_on = alloc_calls;
  unsigned long long bytes_on = alloc_bytes;
  int32_t obs = observed_count();
  int32_t voices = observed_voice_count();

  int ok = (setup_off > 0) && (setup_on > 0) && isfinite(res_off) &&
           (res_off == res_on) && (voices > 0) &&
           (steady_off == 0) && (steady_on == 0);
  if (expect_observed && obs <= 0) {
    ok = 0;
  }
  printf("%s %s: off=%llu (%llu B) on=%llu (%llu B) delta=%lld in %d blocks (setup_off=%llu/%lluB setup_on=%llu/%lluB voices=%d observed=%d)\n",
         ok ? "ok" : "FAIL", name, steady_off, bytes_off, steady_on, bytes_on,
         (long long)steady_on - (long long)steady_off, blocks,
         setup_off, setup_off_bytes, setup_on, setup_on_bytes, voices, obs);
  return ok ? 0 : 1;
}

int main(int argc, char **argv) {
  int32_t blocks = (argc > 1) ? (int32_t)atoi(argv[1]) : 1000;
  moonbit_init();
  int failed = 0;
  failed |= run_simple("prepare_silent_pattern", prepare_silent_pattern, blocks, 0);
  failed |= run_simple("prepare_ended_song", prepare_ended_song, blocks, 0);
  failed |= run_simple("prepare_signal_tail", prepare_signal_tail, blocks, 1);
  failed |= run_simple("prepare_empty", prepare_empty, blocks, 0);
  failed |= run_simple("prepare_paused", prepare_paused, blocks, 0);
  failed |= run_active("prepare_active_pattern", prepare_active_pattern, blocks, 0);
  failed |= run_active("prepare_active_song", prepare_active_song, blocks, 0);
  failed |= run_active("prepare_active_signal_pattern", prepare_active_signal_pattern, blocks, 1);
  failed |= run_active("prepare_active_effects", prepare_active_effects, blocks, 0);
  failed |= run_active("prepare_active_holds", prepare_active_holds, blocks, 0);
  return failed;
}
