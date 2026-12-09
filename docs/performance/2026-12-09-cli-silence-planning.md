# CLI silence planning for repeating songs (#517)

Measured 2026-12-09 on Linux x86_64 (WSL2), with Moon 0.1.20261126 and moonc v1.0.0-rc1+3c0520448, release Wasm GC. Baseline: [`c2d046dc`](https://github.com/dowdiness/moondsp/commit/c2d046dcf46627c4542db7c87e5a5729877f89f8).

| Render bound | Song repetitions | Eager baseline, mean ± σ | Lazy iteration, mean ± σ |
|---|---:|---:|---:|
| 8 cycles | 128 | 33.22 ± 0.61 µs | 0.900 ± 0.019 µs |
| 128 cycles | 2,048 | 547.93 ± 43.96 µs | 0.902 ± 0.014 µs |

The eager planner built a candidate for each part in each repetition, including parts that did not reference the requested layer. The lazy planner selects the referenced placements once and computes later repetitions only as the caller advances the iterator. Increasing the render bound did not increase time to the first check in this fixture.

## Method

Use the same admitted Mini score on both revisions:

```mini
let quiet = s("~");
song(bpm(480),
  section("a", 1/32, quiet), section("b", 1/32, s("hh")),
  part("quiet", "a"), part("other", "b")
).repeat()
```

The white-box benchmark in `cli/render/internal/plan` admits the score once with `QueryWindow::from_span(Rational(2L, 375L))`, the 128-frame window at 48 kHz and 480 BPM. Each timed iteration constructs `RenderSpec` with `layers=true`, zero tail, and the indicated cycle limit, then retains the first `PartRun` using `b.keep`. The baseline calls `spec.probes_for(spec.solos[0]).next()`; the lazy implementation calls `spec.silence_checks_for(spec.solos[0]).next()`. Before timing, both assert the first run is part `quiet`, repetition 1, frames `[0, 750)`.

Both snapshots ran `NEW_MOON_MOD=0 moon bench --release --target wasm-gc` with the same temporary white-box benchmark fixture and a test-only `moonbitlang/core/bench` import. The fixture was removed after measurement and is not part of the repository.

The table reports 10 samples per case from one sequential comparison. It does not measure parsing, playback, scanning the entire iterator, emitting warnings, or total CLI render time.
